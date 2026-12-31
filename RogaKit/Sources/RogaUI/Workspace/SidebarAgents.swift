import AgentHooks
import GitCore
import IconUI
import SwiftUI

/// A worktree with agents, as a row of the sidebar's Agents section (decision
/// 210).
struct SidebarAgent: Identifiable, Equatable {
    /// The worktree's folder, as git lists it.
    var worktree: String
    /// Its repository's git directory.
    var repository: String
    /// What its agents are doing, as its mark has it.
    var state: AgentSummary.State
    /// Since when.
    var since: Date
    /// Whether someone has seen what its agents finished, in this window,
    /// which shows the worktree. Its row then has a check where its dot was.
    var isSeen = false
    /// Whether its agents have gone, or it would have left the section some
    /// other way, while the section holds its rows still. Its row then says
    /// what it said last, under a check.
    var isGone = false

    var id: String { worktree }

    var selection: WorktreeSelection {
        WorktreeSelection(repository: repository, worktree: worktree)
    }

    /// Where its state puts it in the section: what waits for someone first,
    /// then what finished, then what's still at work, which needs nobody yet.
    var rank: Int {
        switch state {
        case .waiting: 0
        case .finished: 1
        case .working: 2
        }
    }
}

/// Works out the rows of the sidebar's Agents section (decision 210).
enum SidebarAgents {
    /// The rows, from the top: the worktrees whose agents wait for someone,
    /// then those whose agents finished, then those still at work, and within
    /// each the one that has been that way longest first.
    ///
    /// A worktree whose agents all finished before someone looked has no mark
    /// in the list and no row here, except in the window that saw them
    /// finish, for as long as it still shows the worktree: there the row
    /// stays, with a check, so that it doesn't go from under the click that
    /// selected it.
    ///
    /// - Parameters:
    ///   - places: The worktrees with agents, as `AgentMonitor.agentPlaces(in:)`
    ///     gives them.
    ///   - repositories: The sidebar's repositories, whose worktrees are the
    ///     only ones with rows.
    ///   - selection: The folder of the worktree the window shows.
    ///   - seenHere: The folder of the worktree whose agents this window saw
    ///     finish.
    static func rows(_ places: [AgentPlace], in repositories: [ListedRepository], selection: String?, seenHere: String?) -> [SidebarAgent] {
        var owners: [String: String] = [:]
        for repository in repositories {
            for worktree in repository.worktrees where !worktree.isBare && !worktree.isPrunable {
                owners[worktree.path] = repository.path
            }
        }
        let rows: [SidebarAgent] = places.compactMap { place in
            guard let repository = owners[place.worktree] else { return nil }
            if let unseen = place.unseen {
                return SidebarAgent(worktree: place.worktree, repository: repository, state: unseen.state, since: unseen.since)
            }
            guard let seen = place.seen, place.worktree == seenHere, seenHere == selection else { return nil }
            return SidebarAgent(worktree: place.worktree, repository: repository, state: seen.state, since: seen.since, isSeen: true)
        }
        return rows.sorted { ($0.rank, $0.since, $0.worktree) < ($1.rank, $1.since, $1.worktree) }
    }

    /// The rows to show while the section holds still, which it does while
    /// the pointer is over the sidebar, so that nothing moves out from under
    /// a click: the rows it had as the pointer came, in the order they were
    /// in. Each says what its agents are doing now. One that would have left
    /// stays, as gone, and a new one waits until the pointer leaves.
    ///
    /// - Parameters:
    ///   - held: The rows as the pointer came, or nil while nothing holds
    ///     them.
    ///   - current: The rows as they'd be otherwise.
    static func shown(held: [SidebarAgent]?, current: [SidebarAgent]) -> [SidebarAgent] {
        guard let held else { return current }
        let now = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        return held.map { row in
            if let live = now[row.id] { return live }
            var gone = row
            gone.isGone = true
            return gone
        }
    }

    /// Whether the filter leaves a worktree's row in the section, which it
    /// does as it leaves the worktree in the list: when the worktree's own
    /// name has what's typed, or its repository's does, by the name the list
    /// gives the repository. That name has the owner in places, so someone
    /// can type an owner, and both lists then keep the same repositories.
    static func keeps(title: String, repositoryTitle: String, filter: SidebarFilter) -> Bool {
        filter.matches(title) || filter.matches(repositoryTitle)
    }
}

/// The sidebar's Agents section: every worktree with an agent, whichever
/// repository it's in, so that what needs someone is in the sidebar's first
/// rows without a click or a scroll (decision 210). It's above the list, under
/// its own label, which folds it for every window. Folded, the label counts
/// the worktrees that wait for someone and those that finished.
///
/// It takes up to half the room between the title row and the foot, and its
/// rows then scroll under the label, so that many agents can't push the
/// repositories out. With no agent anywhere, it isn't there.
struct AgentsSection: View {
    let monitor: AgentMonitor
    let list: RepositoryList
    let selection: WorktreeSelection?
    /// The folder of the worktree whose agents this window saw finish.
    let seenHere: String?
    let filter: SidebarFilter
    /// What the list calls a repository, which is its name, and in places
    /// its owner too. The filter looks in that here as it does in the list,
    /// so that the two keep the same repositories.
    let repositoryTitle: (ListedRepository) -> String
    /// Whether the rows and their order stay as they are, which they do
    /// while the pointer is over the sidebar.
    let holds: Bool
    @Binding var isCollapsed: Bool
    let select: (WorktreeSelection) -> Void
    /// The rows as they were when the pointer came, while it's still there.
    @State private var held: [SidebarAgent]?
    /// Whether there are rows below the ones in view.
    @State private var hasMoreBelow = false
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    /// The room under the last row, over the line.
    private static let overLine: CGFloat = 8
    /// The room under the line, before the list's first label.
    private static let underLine: CGFloat = 4

    var body: some View {
        let current = SidebarAgents.rows(monitor.agentPlaces(in: list), in: list.repositories, selection: selection?.worktree, seenHere: seenHere)
        let places = places
        let rows = listed(SidebarAgents.shown(held: held, current: current), in: places)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: SidebarMetrics.rowSpacing) {
                if !rows.isEmpty {
                    // The folded label has no rows to keep still, so it counts
                    // what's there now.
                    label(listed(current, in: places).map(\.0))
                        .padding(.horizontal, SidebarMetrics.inset)
                    if !isCollapsed {
                        self.rows(rows)
                    }
                }
            }
            if !rows.isEmpty {
                // A line across the sidebar, as the foot has over Settings:
                // the section stays where it is while the list scrolls, and
                // the line is the edge the list scrolls under.
                Rectangle()
                    .fill(Palette.separator)
                    .frame(height: 1)
                    .padding(.top, Self.overLine)
                    .padding(.bottom, Self.underLine)
            }
        }
        .onChange(of: holds, initial: true) {
            held = holds ? current : nil
        }
        // Folded, the section had no rows under the pointer to keep still,
        // and what's typed in the filter moves the rows itself. Either way
        // it goes on from the rows there are now. A row kept from before
        // could be one whose agents have gone since, which would come back
        // with nothing to say.
        .onChange(of: isCollapsed) {
            if holds { held = current }
        }
        .onChange(of: filter) {
            if holds { held = current }
        }
    }

    /// What a row needs from the list: its worktree and the repository it
    /// belongs to.
    private struct Place {
        var repository: ListedRepository
        var worktree: Worktree

        /// The worktree's branch, or for a repository's own worktree, the
        /// repository's name, as the list calls each.
        var title: String {
            worktree.isMain ? repository.name : worktree.sidebarTitle
        }

        /// What follows the name in gray: the repository a linked worktree
        /// belongs to, or a repository's branch unless it's the usual one.
        var detail: String? {
            guard worktree.isMain else { return repository.name }
            if worktree.jjWorkspace != nil { return worktree.sidebarTitle }
            return ["main", "master"].contains(worktree.title) ? nil : worktree.title
        }
    }

    /// The rows the filter leaves, each with its place in the list.
    private func listed(_ rows: [SidebarAgent], in places: [String: Place]) -> [(SidebarAgent, Place)] {
        rows.compactMap { row in
            // A worktree that's gone from the list has nothing to select.
            guard let place = places[row.worktree], SidebarAgents.keeps(title: place.title, repositoryTitle: repositoryTitle(place.repository), filter: filter) else { return nil }
            return (row, place)
        }
    }

    private var places: [String: Place] {
        var places: [String: Place] = [:]
        for repository in list.repositories {
            for worktree in repository.worktrees {
                places[worktree.path] = Place(repository: repository, worktree: worktree)
            }
        }
        return places
    }

    private func label(_ rows: [SidebarAgent]) -> some View {
        let counts = Counts(rows)
        return SectionLabel(title: "Agents", isCollapsed: isCollapsed) {
            isCollapsed.toggle()
        } trailing: {
            if isCollapsed {
                FoldedCounts(counts: counts)
            }
        }
        .accessibilityValue([isCollapsed ? "Collapsed" : "Expanded", isCollapsed ? counts.spoken : nil].compactMap(\.self).joined(separator: ", "))
        .accessibilityAction(.default) { isCollapsed.toggle() }
    }

    private func rows(_ rows: [(SidebarAgent, Place)]) -> some View {
        let spacing = SidebarMetrics.rowSpacing
        let whole = CGFloat(rows.count) * AgentRow.height + CGFloat(rows.count - 1) * spacing
        return ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(rows, id: \.0.id) { row, place in
                    AgentRow(
                        agent: row,
                        title: place.title,
                        detail: place.detail,
                        folder: place.worktree.path,
                        repositoryName: place.repository.folderName,
                        monitor: monitor,
                        list: list,
                        isSelected: selection?.worktree == row.worktree
                    ) {
                        select(row.selection)
                    }
                }
            }
            // Rows slide to their places when the section catches up.
            .animation(SidebarMotion.movement(reducesMotion), value: rows.map(\.0.id))
            // Inside what scrolls, as the list's is, so that a scroll bar
            // that's always there is at the sidebar's edge in both.
            .padding(.horizontal, SidebarMetrics.inset)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 1
        } action: { _, hasMore in
            hasMoreBelow = hasMore
        }
        // As tall as its rows, or as what the sidebar has for it when that's
        // less, which is half its room after the label and the line
        // (`AgentsOverList`), and never less than a row.
        .frame(minHeight: AgentRow.height, idealHeight: whole, maxHeight: whole)
        // The rows fade into the sidebar where there are more below.
        .overlay(alignment: .bottom) {
            if hasMoreBelow {
                LinearGradient(colors: [Palette.sidebar.opacity(0), Palette.sidebar], startPoint: .top, endPoint: .bottom)
                    .frame(height: 34)
                    .allowsHitTesting(false)
            }
        }
    }

    /// How many of the section's worktrees are in each state.
    struct Counts: Equatable {
        var waiting = 0
        var finished = 0
        var working = 0

        init(_ rows: [SidebarAgent]) {
            for row in rows where !row.isSeen && !row.isGone {
                switch row.state {
                case .waiting: waiting += 1
                case .finished: finished += 1
                case .working: working += 1
                }
            }
        }

        /// What VoiceOver reads on the folded label.
        var spoken: String? {
            let parts = [waiting > 0 ? "\(waiting) waiting" : nil, finished > 0 ? "\(finished) finished" : nil].compactMap(\.self)
            if !parts.isEmpty { return parts.joined(separator: ", ") }
            return working > 0 ? "\(working) working" : nil
        }
    }
}

/// What the folded Agents label says at its right end: how many worktrees
/// wait for someone, in amber after the waiting mark, and how many finished,
/// after the blue dot. Those are the ones to act on, so only they're counted
/// (decision 84). With neither, the windows at work say that agents are still
/// running.
private struct FoldedCounts: View {
    let counts: AgentsSection.Counts

    var body: some View {
        HStack(spacing: 10) {
            if counts.waiting > 0 {
                count(counts.waiting, state: .waiting(.permission))
                    .foregroundStyle(AgentColors.warn)
            }
            if counts.finished > 0 {
                count(counts.finished, state: .finished)
            }
            if counts.waiting == 0, counts.finished == 0, counts.working > 0 {
                AgentMark(state: .working, animation: HouseWindowAnimation.forRepository("", on: .now))
            }
        }
        .font(.system(size: SidebarMetrics.detailSize))
        .monospacedDigit()
        .padding(.trailing, 9)
    }

    private func count(_ count: Int, state: AgentSummary.State) -> some View {
        HStack(spacing: 5) {
            AgentMark(state: state)
            Text(count, format: .number)
        }
    }
}

/// A worktree's row in the Agents section, which reads what its agents are
/// doing for itself, so that a new line from an agent redraws its row and
/// leaves the section alone.
private struct AgentRow: View {
    let agent: SidebarAgent
    let title: String
    let detail: String?
    /// The worktree's folder, for the tooltip.
    let folder: String
    /// The repository's folder name, which picks the working mark's daily
    /// animation.
    let repositoryName: String
    let monitor: AgentMonitor
    let list: RepositoryList
    let isSelected: Bool
    let select: () -> Void
    /// What its agents were doing when it last had any, which it goes on
    /// saying once they've gone, while the section holds its rows still.
    @State private var last: AgentSummary?

    static let height = AgentRowView.height

    var body: some View {
        let live = live
        AgentRowView(
            title: title,
            detail: detail,
            summary: live ?? last,
            isChecked: agent.isSeen || agent.isGone || live == nil,
            folder: folder,
            repositoryName: repositoryName,
            isSelected: isSelected,
            select: select
        )
        .onChange(of: live, initial: true) { _, live in
            if let live { last = live }
        }
    }

    /// What its agents are doing now, with the line each row reads for
    /// itself, or nil once they've gone.
    private var live: AgentSummary? {
        if agent.isGone { return nil }
        return agent.isSeen ? monitor.seenSummary(forWorktree: agent.worktree, in: list) : monitor.summary(forWorktree: agent.worktree, in: list)
    }
}

/// A worktree's row in the Agents section, 46 points tall, with two lines
/// (decision 210). The first has its mark, its name, in gray the repository
/// it's in, or the branch for a repository's own worktree, and at the end how
/// long its agent has been at it, from a minute on. The second says what the
/// agent is doing, in the agent's own words after its icon, in amber while it
/// waits for someone. A name that doesn't fit fades, and the repository and
/// the time keep their room.
///
/// Its mark is the list's: the windows at work, the amber circle, the blue
/// dot. Once someone has seen what it finished, or its agents have gone while
/// the section holds still, a gray check takes the mark's place.
///
/// Clicking it selects the worktree as the mouse button goes down, as a row
/// in the list does. It has no menu, since the worktree's row in the list has
/// one. The marks' preview in Settings and setup draws these too.
struct AgentRowView: View {
    let title: String
    let detail: String?
    let summary: AgentSummary?
    /// Whether a check stands where its mark was.
    var isChecked = false
    /// The worktree's folder, for the tooltip.
    var folder: String?
    /// The repository's folder name, which picks the working mark's daily
    /// animation.
    var repositoryName = ""
    var isSelected = false
    var select: () -> Void = {}
    @State private var isHovering = false
    @Environment(\.sidebarPictureDate) private var pictureDate

    static let height = SidebarRowMetrics.twoLineHeight
    /// How wide the mark is, and how far the name stands from it. The second
    /// line starts where the name does.
    static let markWidth: CGFloat = 14
    static let markGap: CGFloat = 6
    /// The room on either side of what the row holds.
    static let padding: CGFloat = 10
    /// The room between the name and the repository, and before the time.
    static let detailGap: CGFloat = 12
    static let timeGap: CGFloat = 8

    var body: some View {
        TimelineView(WholeMinutes(of: [isChecked ? nil : summary])) { context in
            let now = pictureDate ?? context.date
            let parts = summary?.rowParts(now: now)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    mark
                        .frame(width: Self.markWidth, height: Self.markWidth)
                        .padding(.trailing, Self.markGap)
                    FadingText(SidebarName(title).text)
                        .font(.system(size: 13))
                        .layoutPriority(1)
                    if let detail {
                        Text(detail)
                            .font(.system(size: SidebarMetrics.detailSize))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.leading, Self.detailGap)
                            // The repository keeps its room, and so does the
                            // time, while the name fades.
                            .layoutPriority(2)
                    }
                    Spacer(minLength: Self.timeGap)
                    if let time = parts?.time, !isChecked {
                        Text(time)
                            .font(.system(size: SidebarMetrics.detailSize))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(height: SidebarRowMetrics.height)
                FadingText(parts?.words.text ?? Text(verbatim: ""))
                    .font(.system(size: SidebarMetrics.detailSize))
                    .foregroundStyle(isWaiting && !isChecked ? AnyShapeStyle(AgentColors.warn) : AnyShapeStyle(.secondary))
                    .frame(maxWidth: .infinity, maxHeight: SidebarRowMetrics.secondLineHeight, alignment: .leading)
                    .padding(.leading, Self.markWidth + Self.markGap)
                    .padding(.top, SidebarRowMetrics.secondLineTop - SidebarRowMetrics.height)
            }
            .padding(.horizontal, Self.padding)
            .frame(height: Self.height, alignment: .top)
            .modifier(SidebarRowSurface(isSelected: isSelected, selectsOnPress: true, isHovering: $isHovering, action: select))
            .help([summary.map { isChecked ? $0.description : $0.help(now: now) }, folder].compactMap(\.self).joined(separator: "\n"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue([detail, summary?.description].compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, select)
        }
    }

    @ViewBuilder private var mark: some View {
        if let summary, !isChecked {
            AgentMark(state: summary.state, animation: summary.state == .working ? HouseWindowAnimation.forRepository(repositoryName, on: pictureDate ?? .now) : nil)
        } else {
            Icon.check.image
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    private var isWaiting: Bool {
        if case .waiting = summary?.state { true } else { false }
    }
}
