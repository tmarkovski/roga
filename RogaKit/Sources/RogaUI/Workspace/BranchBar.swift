import GitCore
import SwiftUI

/// The row under the tabs, at the top of the middle column, which says where the
/// worktree's branch stands and acts on it (decision 95). It holds what the
/// title row held before the tabs took that row: the branch, and after its name
/// how far it is from its upstream (decision 133), then at the right end the
/// counts, which pull and push (decisions 19 and 124), Fetch and New Branch, or
/// in a jj workspace the Operation Log (decision 141), a thin line, and the
/// order of history. It's as tall as a panel's header and
/// lines up with the refs panel's. Who the commits go out as isn't here, since
/// it's the whole repository's, and the title row has it (decision 105).
///
/// Everything is on one line (decision 138). After the branch, a short line
/// like the one before the order, and then what the worktree's agent is doing,
/// as in `Claude Code: Run the test suite` (decisions 100 and 119), except
/// while Roga says what it's doing or just did there, whose words take the
/// agent's place. A push's or a pull's words are beside Fetch, with its house,
/// so the agent's words stay for those (decision 127).
///
/// The branch, a worktree stuck partway and the agent's words take the icon
/// buttons' gray under the pointer, in a rounded box as tall as those buttons
/// (decision 138). When the row is short of room, the agent's words get
/// narrower first, and then its name gives way to a shorter one, then the
/// upstream after the branch's name is cut short, and then the name. The
/// counts and the buttons stay.
struct BranchBar: View {
    let model: RepositoryModel
    let worktree: Worktree
    let monitor: AgentMonitor
    let list: RepositoryList
    /// The repository's name, for the branch's popover.
    let repositoryName: String
    /// The repository's folder name, which picks the daily animation of an
    /// agent's mark (decision 171).
    let folderName: String
    /// Goes to the refs panel's filter, or nil when the refs panel doesn't fit.
    let switchBranch: (() -> Void)?
    /// Takes the worktree's lock off, from the branch's popover.
    let unlock: () -> Void
    /// Shows one of the repository's worktrees in the window.
    let showWorktree: (String, ObjectID?) -> Void
    /// Whether the row shows what agents are doing. It follows the sidebar's
    /// marks, so that turning agents off hides it too.
    var marks = AgentMarksSetting()

    /// The space on each side of the short lines in the row: after the
    /// branch's buttons and before the order, and between the parts after the
    /// branch, so that there are about 14 points between the words or icons
    /// on either side of a line.
    static let lineGap = 6.0
    /// How tall the short lines in the row are, about as tall as the icons.
    static let lineHeight = 18.0
    /// How big the words in the row are, as in a sidebar row, so that the same
    /// words look the same in both (decision 132).
    static let fontSize: CGFloat = 13
    /// Where the words of the first part start, which lines them up with
    /// history's graph and the panels' titles.
    static let leadingPadding: CGFloat = 13
    /// The space between a part's words and the edges of the gray under the
    /// pointer, as on an outlined button (decision 138).
    static let partPadding: CGFloat = 8
    /// How big the counts, Fetch, New Branch and the order are: as big as the
    /// icon buttons in a panel's header, since they're buttons of the same
    /// kind (decision 126). The parts that open a popover or a menu are as
    /// tall (decision 138).
    static let buttonSize = IconButtonStyle().size

    var body: some View {
        BranchActivity(branch: model.branch, switchBranch: switchBranch) { words, counts, speaks in
            row(words: words, counts: counts, rogaIsSpeaking: speaks)
        }
    }

    /// The row, with Roga's words after the branch and the counts before Fetch
    /// (decision 124), where a push's or a pull's words go with its house
    /// (decision 127). The agent's words give way while Roga says something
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
                    BranchControl(branch: model.branch, worktree: worktree, repositoryName: repositoryName, switchBranch: switchBranch, unlock: unlock, jj: model.jjBranchLine)
                        .padding(.leading, Self.leadingPadding - Self.partPadding)
                        .layoutPriority(1)
                    // Roga's words stay whole, and the branch's name is cut
                    // short for them. They bring their own line before them.
                    words
                        .fixedSize()
                        .layoutPriority(2)
                }
                .layoutPriority(1)
            }
            if showsLine, let line {
                HStack(spacing: 0) {
                    BranchBarDivider()
                    BranchAgentLine(line: line, monitor: monitor, model: model, repositoryName: folderName)
                }
                // Its words are the first to be cut short.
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
                        BranchButtons(branch: model.branch, worktree: worktree, showWorktree: showWorktree, showOperationLog: model.showOperationLog)
                    }
                }
                // A line between them and history's commands, which they don't
                // act on, once history has loaded and they show.
                if model.phase.isReady {
                    if !worktree.isBare {
                        BranchBarDivider()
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

/// The short line between the parts of the branch's row, as tall as the icons
/// and with room on each side (decision 138): after the branch, before what
/// follows it, and before the order.
struct BranchBarDivider: View {
    /// How much of the row it takes, with the room on each side.
    static let width = 2 * BranchBar.lineGap + 1

    var body: some View {
        Rectangle()
            .fill(Palette.separator)
            .frame(width: 1, height: BranchBar.lineHeight)
            .padding(.horizontal, BranchBar.lineGap)
            .accessibilityHidden(true)
    }
}

/// The gray behind a part of the branch's row that opens a popover or a menu,
/// as the branch, a worktree stuck partway and the agent's words do. It's the
/// icon buttons' gray, in the same rounded box as tall as they are, so that
/// everything that can be clicked in the row lights up the same way
/// (decision 138). It stays the pressed gray while its popover is open, which
/// says where the popover came from, as a button that opened one does.
struct PartFill: View {
    let isHovering: Bool
    var isOpen = false

    var body: some View {
        RoundedRectangle(cornerRadius: IconButtonStyle.cornerRadius(size: BranchBar.buttonSize), style: .continuous)
            .fill(isOpen ? Palette.buttonPressed : isHovering ? Palette.buttonHover : .clear)
    }
}
