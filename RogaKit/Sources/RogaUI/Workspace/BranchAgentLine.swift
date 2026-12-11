import AgentHooks
import AppKit
import IconUI
import SwiftUI

/// What the agent in the worktree on screen is doing, after the branch in the
/// branch row (decisions 100 and 124), on one line (decision 138): who, as the
/// agent's icon (decision 161), then what they're doing, as in `✻ Run the
/// test suite`. While an agent
/// works, a light in Roga's orange runs through its words, since the
/// worktree's tab plays the windows at work a few points above, and once it
/// finishes, the light stops and nothing else changes. Otherwise the line
/// starts with a mark, and its name is amber while an agent waits for you and
/// red when its turn ended with an error. The words fade out at their end
/// past `widestWords`, or sooner when the row is short of room, and then the
/// name gives way to a shorter one. How long is in the tooltip and the
/// popover.
///
/// It's a button, and a click opens a popover with a section for each
/// session. Under the pointer it takes the icon buttons' gray, as the branch
/// does. It redraws as an agent reaches another minute, for the tooltip, and
/// with each new line. When what it says changes, as when an agent finishes
/// or starts on something else, the old words and mark fade out and the new
/// ones fade in where they were, so the two never show at once. Lines that
/// come while it fades, as when an agent starts several tools together, give
/// way to the last of them, and new words stay a moment before the next ones
/// take their place. Someone who asked for less motion sees each line at
/// once. The tooltip and VoiceOver always have the latest.
struct BranchAgentLine: View {
    let line: AgentLine
    let monitor: AgentMonitor
    let model: RepositoryModel
    /// The repository's folder name, which picks the working mark's daily
    /// animation (decision 171).
    let repositoryName: String
    @State private var isHovering = false
    @State private var showsDetail = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// What the line draws, which is a step behind `line` while one line
    /// fades into the next.
    @State private var shown: Shown
    /// What `line` says now, which the fade goes on to once the old line is
    /// out.
    @State private var latest: Shown
    /// How much of what it draws shows, which goes to nothing and back as one
    /// line gives way to the next.
    @State private var opacity: Double = 1
    /// Whether one line is giving way to the next.
    @State private var isChanging = false

    init(line: AgentLine, monitor: AgentMonitor, model: RepositoryModel, repositoryName: String) {
        self.line = line
        self.monitor = monitor
        self.model = model
        self.repositoryName = repositoryName
        _shown = State(initialValue: Shown(line))
        _latest = State(initialValue: Shown(line))
    }

    /// The words' font, as AppKit has it, which the light draws the words in
    /// again to light them up.
    private static let wordsFont = NSFont.systemFont(ofSize: BranchBar.fontSize)
    /// The most room the words take, however wide the row is, so that long
    /// ones don't run on to the buttons at the row's right end. The popover
    /// has all of them.
    static let widestWords: CGFloat = 280
    /// The space between the name and the words, about a space's width.
    static let wordsGap: CGFloat = 4
    /// How long what the line says takes to fade out, and the next line to
    /// fade in where it was.
    static let fadeOut: TimeInterval = 0.12
    static let fadeIn: TimeInterval = 0.15
    /// How long new words stay before the next ones take their place, so that
    /// they can be read, and the line doesn't flicker while an agent starts
    /// one quick tool after another.
    static let stay: TimeInterval = 0.5

    /// Everything the line draws, which fades out and in as a whole whenever
    /// any of it changes.
    private struct Shown: Equatable {
        var mark: AgentLine.Mark?
        var row: AgentLine.Row
        var shimmers: Bool
        var isWaiting: Bool
        var hasFailed: Bool

        init(_ line: AgentLine) {
            mark = line.mark
            row = line.row()
            shimmers = line.shimmers
            isWaiting = line.isWaiting
            hasFailed = line.hasFailed
        }
    }

    var body: some View {
        TimelineView(WholeMinutes(of: [line.summary])) { context in
            let row = shown.row
            let help = line.help(now: context.date)
            let animation = HouseWindowAnimation.forRepository(repositoryName, on: context.date)
            Button {
                showsDetail.toggle()
            } label: {
                HStack(spacing: 0) {
                    if let mark = shown.mark {
                        AgentLineMark(mark: mark, size: 13, animation: animation)
                            .padding(.trailing, 6)
                    }
                    // The name stays whole while the words give way, and
                    // then gives way to a shorter one.
                    ViewThatFits(in: .horizontal) {
                        row.lead.text
                        row.short.text
                            .fixedSize()
                    }
                    .foregroundStyle(tone)
                    .layoutPriority(1)
                    if row.words != nil || row.doing != nil {
                        FadingText(Self.words(row))
                            .foregroundStyle(.secondary)
                            .overlay {
                                // Only what the agent said lights up, which
                                // comes first, so the light lines up with it.
                                if shown.shimmers, let words = row.words {
                                    TextShimmer(text: words, font: Self.wordsFont)
                                }
                            }
                            .modifier(WidthCap(width: Self.widestWords))
                            .padding(.leading, Self.wordsGap)
                    }
                }
                .font(.system(size: BranchBar.fontSize))
                .lineLimit(1)
                // Only what it says fades, so the gray under the pointer
                // stays.
                .opacity(opacity)
                .padding(.horizontal, BranchBar.partPadding)
                .frame(height: BranchBar.buttonSize)
                .background { PartFill(isHovering: isHovering, isOpen: showsDetail) }
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
            }
            .buttonStyle(.plain)
            .opensOnPress($showsDetail)
            .help(help)
            .accessibilityLabel(help)
            .accessibilityHint("Shows what each agent in this worktree is doing")
            // Roga's own card, as the branch's is (decision 139).
            .cardPopover(isPresented: $showsDetail) {
                AgentLinePopover(line: line, monitor: monitor, model: model, repositoryName: repositoryName) {
                    showsDetail = false
                }
            }
        }
        .onChange(of: Shown(line)) { _, next in
            latest = next
            guard !reducesMotion else {
                shown = next
                opacity = 1
                return
            }
            isChanging = true
        }
        .task(id: isChanging) {
            guard isChanging else { return }
            await fadeToLatest()
            isChanging = false
        }
    }

    /// Fades out what the line says, puts the latest line in its place while
    /// nothing shows, and fades that in, until it says the latest. A line that
    /// comes meanwhile only changes what it goes on to, so the old and the new
    /// never show together, and of a burst, only the last shows.
    private func fadeToLatest() async {
        while shown != latest {
            withAnimation(.easeOut(duration: Self.fadeOut)) { opacity = 0 }
            guard (try? await Task.sleep(for: .seconds(Self.fadeOut))) != nil else { return }
            // Without an animation, so that nothing slides to where the new
            // line puts it.
            withTransaction(Transaction(animation: nil)) { shown = latest }
            withAnimation(.easeOut(duration: Self.fadeIn)) { opacity = 1 }
            guard (try? await Task.sleep(for: .seconds(Self.fadeIn + Self.stay))) != nil else { return }
        }
        // A fade stopped while nothing showed, as when the window went away,
        // can come back to a line that says what it did before.
        if opacity < 1 {
            withAnimation(.easeOut(duration: Self.fadeIn)) { opacity = 1 }
        }
    }

    /// What the agent said, then what another session is doing after a dot,
    /// as in `git push · ✻ Working`.
    private static func words(_ row: AgentLine.Row) -> Text {
        guard let doing = row.doing else { return Text(row.words ?? "") }
        guard let words = row.words else { return Text("· \(doing.text)") }
        return Text("\(words) · \(doing.text)")
    }

    /// The name's color: amber while an agent waits for you, red when a turn
    /// ended with an error, and the text's own otherwise.
    private var tone: AnyShapeStyle {
        if shown.isWaiting { return AnyShapeStyle(AgentColors.warn) }
        if shown.hasFailed { return AnyShapeStyle(Palette.red) }
        return AnyShapeStyle(.primary)
    }
}

/// The mark at the start of the agent's line and of each section of its
/// popover, in a 14-point box as in the sidebar.
struct AgentLineMark: View {
    let mark: AgentLine.Mark
    var size: CGFloat = 14
    var animation: HouseWindowAnimation? = nil

    var body: some View {
        switch mark {
        case .agent(let state):
            AgentMark(state: state, size: size, animation: animation)
        case .finished:
            symbol(.check)
                .foregroundStyle(.secondary)
        case .failed:
            symbol(.circleX)
                .foregroundStyle(Palette.red)
        }
    }

    /// An icon at the waiting circle's size. The bare check is a little
    /// narrower than a circle at that size, which keeps it from looking
    /// heavier than the marks around it.
    private func symbol(_ icon: Icon) -> some View {
        icon.image
            .font(AgentMark.circleFont(size: size))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// What a click on the agent's line opens: a section for each session in the
/// worktree, most urgent first, with its mark, its agent's icon, what it's
/// doing in a word or two and for how long, then its whole line and how many subagents
/// it has running. At its foot, **Review 3 Files** selects history's row for
/// uncommitted changes, while there are any.
struct AgentLinePopover: View {
    let line: AgentLine
    let monitor: AgentMonitor
    let model: RepositoryModel
    /// The repository's folder name, which picks the working mark's daily
    /// animation (decision 171).
    let repositoryName: String
    let close: () -> Void

    static let width: CGFloat = 340
    /// How far a section's lines stand in from its mark, to line up with its
    /// agent's icon.
    private static let indent: CGFloat = 21

    var body: some View {
        TimelineView(line.minutes) { context in
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(line.agents.enumerated()), id: \.element.id) { index, agent in
                    if index > 0 { CardDivider() }
                    section(agent, now: context.date)
                }
                if model.uncommittedFiles > 0 {
                    CardDivider()
                    Button(review) {
                        model.selectRow(0)
                        close()
                    }
                    .buttonStyle(OutlinedButtonStyle(height: 28, isOutlined: false))
                    .padding(6)
                }
            }
            .frame(width: Self.width, alignment: .leading)
        }
    }

    private var review: String {
        let files = model.uncommittedFiles
        return files == 1 ? "Review 1 File" : "Review \(files.formatted()) Files"
    }

    private func section(_ agent: WorktreeAgent, now: Date) -> some View {
        let isWaiting = agent.phase.isWaitingForYou
        let subagents = monitor.subagents(of: agent.id)
        let animation = HouseWindowAnimation.forRepository(repositoryName, on: now)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                AgentLineMark(mark: AgentLine.mark(of: agent.phase), animation: animation)
                // The agent's icon, which says which agent (decision 161).
                agent.host.icon.image
                    .fontWeight(.semibold)
                    .help(agent.host.name)
                    .accessibilityRepresentation { Text(agent.host.name) }
                Text(AgentLine.state(of: agent.phase))
                    .foregroundStyle(isWaiting ? AnyShapeStyle(AgentColors.warn) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                Spacer(minLength: 8)
                if let time = AgentLine.time(of: agent, now: now) {
                    Text(time)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .frame(height: 18)
            // The whole line, on as many lines as it takes. The helper keeps a
            // line to 120 characters, which is three or four lines here, so the
            // popover has room for all of it and needs nothing to expand it.
            if let detail = AgentLine.detail(of: agent) {
                Text(detail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Self.indent)
            }
            if subagents > 0 {
                Text(subagents == 1 ? "1 subagent running" : "\(subagents.formatted()) subagents running")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.leading, Self.indent)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}

private extension AgentPhase {
    var isWaitingForYou: Bool {
        if case .waiting = self { true } else { false }
    }
}
