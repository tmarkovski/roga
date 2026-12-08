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
/// or starts on something else, the old words and mark fade into the new ones
/// rather than changing at once, except for someone who asked for less
/// motion.
struct BranchAgentLine: View {
    let line: AgentLine
    let monitor: AgentMonitor
    let model: RepositoryModel
    let repositoryName: String
    @State private var isHovering = false
    @State private var showsDetail = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// The words' font, as AppKit has it, which the light draws the words in
    /// again to light them up.
    private static let wordsFont = NSFont.systemFont(ofSize: BranchBar.fontSize)
    /// The most room the words take, however wide the row is, so that long
    /// ones don't run on to the buttons at the row's right end. The popover
    /// has all of them.
    static let widestWords: CGFloat = 280
    /// The space between the name and the words, about a space's width.
    static let wordsGap: CGFloat = 4
    /// How what the line says fades into what it says next.
    private static let fade = Animation.easeInOut(duration: 0.25)

    /// Everything the line shows, which fades as a whole whenever any of it
    /// changes.
    private struct Shown: Equatable {
        var mark: AgentLine.Mark?
        var row: AgentLine.Row
    }

    var body: some View {
        TimelineView(WholeMinutes(of: [line.summary])) { context in
            let row = line.row()
            let help = line.help(now: context.date)
            let animation = HouseWindowAnimation.forRepository(repositoryName, on: context.date)
            Button {
                showsDetail.toggle()
            } label: {
                HStack(spacing: 0) {
                    if let mark = line.mark {
                        AgentLineMark(mark: mark, size: 13, animation: animation)
                            .padding(.trailing, 6)
                            .transition(.opacity)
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
                                if line.shimmers, let words = row.words {
                                    TextShimmer(text: words, font: Self.wordsFont)
                                }
                            }
                            .modifier(WidthCap(width: Self.widestWords))
                            .padding(.leading, Self.wordsGap)
                    }
                }
                .font(.system(size: BranchBar.fontSize))
                .lineLimit(1)
                // A word that changes fades out where it was as the new one
                // fades in, rather than the two sliding past each other.
                .contentTransition(.opacity)
                .padding(.horizontal, BranchBar.partPadding)
                .frame(height: BranchBar.buttonSize)
                .background { PartFill(isHovering: isHovering, isOpen: showsDetail) }
                .contentShape(Rectangle())
                .onHover { isHovering = $0 }
                // Only a change in what it says fades this slowly.
                .animation(
                    reducesMotion ? nil : Self.fade,
                    value: Shown(mark: line.mark, row: row)
                )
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
        if line.isWaiting { return AnyShapeStyle(AgentColors.warn) }
        if line.hasFailed { return AnyShapeStyle(Palette.red) }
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
