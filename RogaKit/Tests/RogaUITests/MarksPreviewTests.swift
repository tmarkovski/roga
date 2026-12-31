import AppKit
import Foundation
import Testing
@testable import AgentHooks
@testable import RogaUI

/// The piece of the sidebar that Settings › Agents and setup's Hooks screen
/// show to say what the marks mean.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct MarksPreviewTests {
    @Test func thePictureHasEachMarkOnce() {
        let states = MarksPreview.samples.map(\.summary.state)
        #expect(states == [.working, .waiting(.permission), .finished])
        #expect(MarksPreview.samples.map(\.title) == ["Working", "Waiting", "Finished"])
        // One row is selected, as one always is in the sidebar.
        #expect(MarksPreview.samples.count { $0.isSelected } == 1)
    }

    /// The rows count how long from the picture's own moment, so they say the
    /// same thing however long Settings stays open.
    @Test func theSecondLinesStandStill() {
        let parts = MarksPreview.samples.map { $0.summary.rowParts(now: MarksPreview.date) }
        #expect(parts.map(\.words.shown) == ["[claude] Editing LoginView.swift", "[codex] Approval required: git push", "[claude] Finished"])
        #expect(parts.map(\.time) == ["2 min", "1 min", nil])
    }

    /// In the sidebar's width, as both Settings and setup's Hooks screen
    /// draw it, each agent's row has room for its whole name, its repository
    /// and how long, and for its whole second line, which is what says what
    /// its mark means where there are no lines out to the meanings.
    @Test func everyAgentsRowFitsWhole() {
        // The panel's inset and the row's own padding either side, then the
        // mark and the room after it, as AgentRowView lays them out.
        let room = MarksPreview.width - 2 * MarksPreview.inset - 2 * AgentRowView.padding - AgentRowView.markWidth - AgentRowView.markGap
        func width(_ words: String, size: CGFloat) -> CGFloat {
            (words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
        }
        let small = SidebarMetrics.detailSize
        for sample in MarksPreview.samples {
            let parts = sample.summary.rowParts(now: MarksPreview.date)
            let line = parts.words.width(size: small, weight: .regular)
            #expect(line <= room, "\(parts.words.shown) needs \(line) of \(room)")
            let name = width(sample.branch, size: 13) + AgentRowView.detailGap + width(MarksPreview.repository, size: small)
            let needed = name + (parts.time.map { AgentRowView.timeGap + width($0, size: small) } ?? 0)
            #expect(needed <= room, "\(sample.branch) needs \(needed) of \(room)")
        }
    }
}
