import AgentHooks
import Foundation
import SwiftUI

/// A piece of the sidebar where agents are at work in three of a repository's
/// worktrees, one working, one waiting for you and one finished, each with a
/// line out from its row to what its mark means. Settings › Agents and
/// setup's Hooks screen show it to say what the sidebar's marks are
/// (decision 41).
///
/// The sidebar's own views draw it: the Agents section's label and rows, and
/// under them a group's label, a repository's row, the line from it down to
/// its worktrees, and the counts (decision 210). So it looks like the sidebar
/// whatever changes there. The list under the three agents fades out, and the
/// sidebar's panel fades with it, so that it reads as a glimpse of the window
/// rather than a list of its own.
///
/// It's a picture: nothing in it takes a click or shows a tooltip, and how
/// long each agent has been at it stands still, though the working windows
/// play as they do in the sidebar.
///
/// Setup's Hooks screen shows only the Agents section, without the lines out
/// to what the marks mean, beside the agents, so that the screen fits above
/// setup's lane (decision 69).
struct MarksPreview: View {
    enum Layout {
        /// The three agents one over another under Agents, with what each
        /// mark means beside it, and the start of the list under them, as in
        /// Settings › Agents.
        case column
        /// Just the Agents section, `width` wide, as on setup's Hooks screen.
        /// Each row's second line says what its agent is doing, which says
        /// what its mark means.
        case glimpse
    }

    var layout = Layout.column

    /// A worktree in the picture, its agent, and what its mark means.
    struct Sample {
        var branch: String
        var files: Int
        var summary: AgentSummary
        var isSelected = false
        var title: String
        var meaning: String
    }

    /// The moment the picture stands at. Any would do, since its times are
    /// counted from it.
    static let date = Date(timeIntervalSinceReferenceDate: 800_000_000)

    /// The repository the three worktrees belong to.
    static let repository = "api"

    /// A worktree for each of the marks.
    static let samples = [
        Sample(
            branch: "agent/fix-login",
            files: 3,
            summary: AgentSummary(state: .working, since: date - 150, hosts: [.claude], sessions: 1, activity: "Editing LoginView.swift"),
            isSelected: true,
            title: "Working",
            meaning: "Agent active in this worktree."
        ),
        Sample(
            branch: "agent/payments",
            files: 1,
            summary: AgentSummary(state: .waiting(.permission), since: date - 75, hosts: [.codex], sessions: 1, activity: "git push"),
            title: "Waiting",
            meaning: "Approval or response required."
        ),
        Sample(
            branch: "agent/search-index",
            files: 7,
            summary: AgentSummary(state: .finished, since: date - 240, hosts: [.claude], sessions: 1),
            title: "Finished",
            meaning: "Session finished, changes not yet reviewed."
        ),
    ]

    /// How wide the sidebar is, with the room on either side of its rows: a
    /// little narrower than it opens, so that what the marks mean fits
    /// beside it in setup's column.
    static let width: CGFloat = 280
    /// The room on either side of the sidebar's rows.
    static let inset = SidebarMetrics.inset
    /// The room over the Agents label, which the panel fades in across, so
    /// that the label reads whole.
    static let topPadding: CGFloat = 8
    /// How far the panel fades in at the top, and out at the bottom, which
    /// covers the list's last row and some of the one before it. The three
    /// agents stay whole.
    static let fadeTop: CGFloat = 16
    static let fadeBottom: CGFloat = 44
    /// How far back into the sidebar the line out to a meaning starts, which
    /// is just past where a row's time ends, 18 points in from the panel's
    /// edge.
    static let leaderOverlap: CGFloat = 14
    /// The sidebar's panel, a shade darker than the page it's on, as the
    /// window's sidebar is beside its panels.
    static let panelColor = Palette.gray(light: 0.937, dark: 0.137)
    /// How far the glimpse's panel fades in at the top and out at the
    /// bottom, which only touches the room around its rows.
    static let glimpseFade: CGFloat = 12

    var body: some View {
        Group {
            switch layout {
            case .column: column
            case .glimpse: glimpse
            }
        }
        .environment(\.sidebarPictureDate, Self.date)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        // One picture to VoiceOver, since what's in it is made up.
        .accessibilityLabel("Worktree status indicators. Orange windows: working. Amber circle: waiting for approval or a response. Blue dot: finished, unread.")
        .accessibilityAddTraits(.isImage)
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: SidebarMetrics.rowSpacing) {
            line {
                SectionLabel(title: "Agents", isCollapsed: false)
            }
            ForEach(Self.samples, id: \.branch) { sample in
                line {
                    agentRow(sample)
                } callout: {
                    callout(sample)
                }
            }
            // The list starts under the section, with the same worktrees and
            // their marks.
            line {
                GroupLabel(title: "acme", isCollapsed: false, agents: nil) {}
            }
            .padding(.top, SidebarMetrics.sectionGap)
            line {
                repositoryRow(Self.repository, files: 2, isExpanded: true)
            }
            ForEach(Self.samples.prefix(2), id: \.branch) { sample in
                line {
                    worktreeRow(sample)
                }
            }
        }
        .padding(.top, Self.topPadding)
        .background(alignment: .leading) {
            panel(width: Self.width)
        }
        .mask {
            fade(top: Self.fadeTop, bottom: Self.fadeBottom)
        }
    }

    /// The Agents section on the sidebar's panel, which fades in just above
    /// its label and out just under its last row.
    private var glimpse: some View {
        VStack(alignment: .leading, spacing: SidebarMetrics.rowSpacing) {
            SectionLabel(title: "Agents", isCollapsed: false)
            ForEach(Self.samples, id: \.branch) { sample in
                agentRow(sample)
            }
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .frame(width: Self.width)
        .background { panel(width: Self.width) }
        .mask { fade(top: Self.glimpseFade, bottom: Self.glimpseFade) }
    }

    /// A row of the sidebar, as wide as the sidebar's rows are, with what its
    /// mark means beside it.
    private func line<Row: View, Callout: View>(@ViewBuilder _ row: () -> Row, @ViewBuilder callout: () -> Callout) -> some View {
        HStack(alignment: .top, spacing: 0) {
            row()
                .padding(.horizontal, Self.inset)
                .frame(width: Self.width)
            callout()
                .padding(.leading, -Self.leaderOverlap)
        }
    }

    private func line<Row: View>(@ViewBuilder _ row: () -> Row) -> some View {
        line(row) { EmptyView() }
    }

    /// A worktree's row in the Agents section, as the sidebar draws one.
    private func agentRow(_ sample: Sample) -> some View {
        AgentRowView(title: sample.branch, detail: Self.repository, summary: sample.summary, repositoryName: Self.repository, isSelected: sample.isSelected)
    }

    /// A repository's row, as the sidebar draws one: its name, the chevron
    /// when it has linked worktrees, and how many files are uncommitted.
    private func repositoryRow(_ name: String, files: Int = 0, isExpanded: Bool? = nil) -> some View {
        SidebarRow(agent: nil, action: {}) {
            HStack(spacing: 6) {
                FadingText(name)
                    .font(.system(size: 13, weight: .medium))
                    .layoutPriority(1)
                if let isExpanded {
                    // The sidebar's chevron is a button this size.
                    Chevron(pointsDown: isExpanded, style: .tertiary)
                        .frame(width: 16, height: 16)
                }
            }
        } trailing: {
            if files > 0 {
                UncommittedCount(count: files, hasConflicts: false)
            }
        } commands: {
            EmptyView()
        }
    }

    /// A linked worktree's row, under its repository with a line to it.
    private func worktreeRow(_ sample: Sample) -> some View {
        let indent = WorktreeConnector.textIndent
        return SidebarRow(isSelected: sample.isSelected, agent: sample.summary, repositoryName: Self.repository, lineIndent: indent, action: {}) {
            FadingText(SidebarName(sample.branch).text)
                .font(.system(size: 13))
                .padding(.leading, indent)
        } trailing: {
            UncommittedCount(count: sample.files, hasConflicts: false)
        } commands: {
            EmptyView()
        }
        .overlay {
            WorktreeConnector(isLast: false)
        }
    }

    /// A line from the row, level with the middle of its first line, 14
    /// points down, out to what its mark means.
    private func callout(_ sample: Sample) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(SettingsColors.note.opacity(0.45))
                .frame(width: 30, height: 1)
                .padding(.top, 13)
            VStack(alignment: .leading, spacing: 0) {
                Text(sample.title)
                    .fontWeight(.semibold)
                    .frame(height: 20)
                Text(sample.meaning)
                    .font(.system(size: 12.5))
                    .foregroundStyle(SettingsColors.note)
            }
            .padding(.top, 4)
        }
        .font(.system(size: 13))
        .fixedSize()
    }

    /// The sidebar's panel behind the rows, with a hairline down each side,
    /// where the sidebar meets the page around it.
    private func panel(width: CGFloat) -> some View {
        Rectangle()
            .fill(Self.panelColor)
            .overlay {
                Rectangle()
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }
            .frame(width: width)
    }

    /// Clear at the top and bottom and solid between, so that the rows and
    /// the panel fade out together. The edges of the panel's hairline at the
    /// top and bottom are where it's clear, so they never show.
    private func fade(top: CGFloat, bottom: CGFloat) -> some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: top)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: bottom)
        }
    }
}

#Preview("Marks") {
    MarksPreview()
        .padding(30)
        .frame(width: 640)
        .background(SettingsColors.surface)
}

#Preview("Marks glimpse") {
    MarksPreview(layout: .glimpse)
        .padding(30)
        .background(SettingsColors.surface)
}
