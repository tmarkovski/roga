import GitCore
import SwiftUI

/// The row under the tabs, at the top of the middle column, which says where the
/// worktree's branch stands and acts on it (decision 95). It holds what the
/// title row held before the tabs took that row: the branch, over how far it is
/// from the main branch on the remote (decision 120), then at the right end
/// the counts, which pull and push (decisions 19 and 124), Fetch and New
/// Branch, a thin line, and the order of history. It's as tall as a panel's
/// header and lines up with the refs panel's. Who the commits go out as isn't
/// here, since it's the whole repository's, and the title row has it
/// (decision 105).
///
/// After the branch, it says what the worktree's agent is doing, in two lines
/// (decisions 100 and 119), except while Roga says what it's doing or just did
/// there, whose words come first. A push's or a pull's words are beside Fetch,
/// with its house, so the agent's line stays for those (decision 127).
///
/// The branch, a worktree stuck partway and the agent's line are as tall as the
/// row, with a line after each (decision 132). The buttons at the right end are
/// as big as a panel header's icon buttons (decision 126). When the row is short
/// of room, the agent's words get narrower first, and its first line gives way
/// to its name, which stays whole, then the line under the branch's name is cut
/// short, and then the name. The counts, Fetch and New Branch stay.
struct BranchBar: View {
    let model: RepositoryModel
    let worktree: Worktree
    let monitor: AgentMonitor
    let list: RepositoryList
    /// The repository's name, for the branch's popover.
    let repositoryName: String
    /// Goes to the refs panel's filter, or nil when the refs panel doesn't fit.
    let switchBranch: (() -> Void)?
    /// Takes the worktree's lock off, from the branch's popover.
    let unlock: () -> Void
    /// Shows one of the repository's worktrees in the window.
    let showWorktree: (String, ObjectID?) -> Void
    /// Whether the row shows what agents are doing. It follows the sidebar's
    /// marks, so that turning agents off hides it too.
    var marks = AgentMarksSetting()

    /// The space between the branch's buttons and the line after them, and
    /// after the line, so that it has about 14 points on each side between New
    /// Branch's icon and the order's.
    private static let lineGap = 6.0
    /// How tall the line after the branch's buttons is, about as tall as their
    /// icons.
    private static let lineHeight = 18.0
    /// How tall the branch, the agent's line and a worktree stuck partway are:
    /// as tall as the row, so that the gray under the pointer fills it from top
    /// to bottom (decision 132).
    static let sectionHeight = PanelSplitLayout.headerHeight
    /// How big both lines of the branch and of the agent's line are, as in a
    /// sidebar row with two lines, so that the same words look the same in
    /// both (decision 132).
    static let fontSize: CGFloat = 13
    /// How tall each of the two lines is, which is how tall the text is.
    static let textHeight: CGFloat = 16
    /// The space between the two lines, less than the sidebar's 4, since the
    /// row is shorter than a sidebar row with two lines.
    static let textSpacing: CGFloat = 2
    /// The space before the words of the first part, which lines them up with
    /// history's graph and the panels' titles.
    static let leadingPadding: CGFloat = 13
    /// The space between a part's words and the line before or after it.
    static let sectionPadding: CGFloat = 12
    /// How big the counts, Fetch, New Branch and the order are: as big as the
    /// icon buttons in a panel's header, since they're buttons of the same
    /// kind (decision 126).
    static let buttonSize = IconButtonStyle().size

    var body: some View {
        BranchActivity(branch: model.branch, switchBranch: switchBranch) { words, counts, speaks in
            row(words: words, counts: counts, rogaIsSpeaking: speaks)
        }
    }

    /// The row, with Roga's words after the branch and the counts before Fetch
    /// (decision 124), where a push's or a pull's words go with its house
    /// (decision 127). The agent's line gives way while Roga says something
    /// after the branch.
    private func row(words: BranchWords, counts: BranchCounts, rogaIsSpeaking: Bool) -> some View {
        let line = agentLine
        let showsLine = line != nil && !rogaIsSpeaking
        return HStack(spacing: 0) {
            if worktree.isBare {
                Text(worktree.title)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, Self.leadingPadding)
            } else {
                HStack(spacing: 0) {
                    BranchControl(branch: model.branch, worktree: worktree, repositoryName: repositoryName, switchBranch: switchBranch, unlock: unlock)
                        .layoutPriority(1)
                    BranchBarDivider()
                    // Roga's words stay whole, and the branch's name is cut
                    // short for them.
                    words
                        .fixedSize()
                        .layoutPriority(2)
                }
                .layoutPriority(1)
            }
            if showsLine, let line {
                HStack(spacing: 0) {
                    BranchAgentLine(line: line, monitor: monitor, model: model, repositoryName: repositoryName)
                    BranchBarDivider()
                }
                // Its words are the first to be cut short, and the space after
                // them takes what's left.
                .layoutPriority(-1)
                .transition(.opacity)
            }
            Spacer(minLength: 12)
                .layoutPriority(-2)
            HStack(spacing: Self.lineGap) {
                if model.phase.isReady {
                    CheckoutNote(model: model)
                        .padding(.trailing, 6)
                }
                if !worktree.isBare {
                    // The counts talk to the remote as Fetch does, so they sit
                    // with it, where they stay put whatever the branch is called.
                    HStack(spacing: 2) {
                        counts
                            .fixedSize()
                        BranchButtons(branch: model.branch, worktree: worktree, showWorktree: showWorktree)
                    }
                }
                // A line between them and history's commands, which they don't
                // act on, once history has loaded and they show.
                if model.phase.isReady {
                    if !worktree.isBare {
                        Rectangle()
                            .fill(Palette.separator)
                            .frame(width: 1, height: Self.lineHeight)
                            .padding(.horizontal, Self.lineGap)
                            .accessibilityHidden(true)
                    }
                    HistoryCommands(model: model, buttonSize: Self.buttonSize)
                }
            }
        }
        .lineLimit(1)
        .padding(.trailing, 6)
        .frame(height: PanelSplitLayout.headerHeight)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: showsLine)
        .background(Palette.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
        }
    }

    /// What the agents in this worktree are doing, or nil when none is
    /// working, waiting or finished, or agents are turned off.
    private var agentLine: AgentLine? {
        guard !worktree.isBare, let monitor = marks.monitor(monitor) else { return nil }
        return AgentLine(monitor.worktreeAgents(worktree.path, in: list))
    }
}

/// The line after a part of the branch's row that's as tall as the row, where
/// the gray that fills the part ends (decision 132).
struct BranchBarDivider: View {
    var body: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(width: 1, height: BranchBar.sectionHeight)
            .accessibilityHidden(true)
    }
}

/// The gray behind a part of the branch's row that opens a popover about it,
/// as the branch and the agent's line do. It fills the part from the row's top
/// to its bottom and from line to line, with square corners (decision 132). A
/// click there only shows more, so it takes a row's lighter gray under the
/// pointer rather than a button's, and a selected row's while its popover is
/// open, which says where the popover came from. It fades in and out, so that
/// moving the pointer along the row doesn't flash it, except for someone who
/// asked for less motion.
struct PopoverSectionFill: View {
    let isHovering: Bool
    let isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    static let fade = Animation.easeOut(duration: 0.12)

    var body: some View {
        Rectangle()
            .fill(isOpen ? Palette.selection : isHovering ? Palette.hover : .clear)
            .animation(reducesMotion ? nil : Self.fade, value: [isHovering, isOpen])
    }
}
