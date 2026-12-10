import AppKit
import Foundation
import IconUI
import RepositoryEngine
import SwiftUI
import TestSupport
import Testing
@testable import AgentHooks
@testable import RogaUI

/// What the branch row says about the agents in the worktree on screen
/// (decision 100), on one line (decision 138): who, then what they're doing,
/// the mark or the light in the words, and the popover's sections in their
/// order.
struct AgentLineTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func agent(_ id: String, _ phase: AgentPhase, host: AgentHost = .claude, at seconds: Double = 0, _ activity: String? = nil) -> WorktreeAgent {
        WorktreeAgent(id: SessionKey(host: host, id: id), host: host, phase: phase, since: start.addingTimeInterval(seconds), activity: activity)
    }

    private func minutes(_ minutes: Double) -> Date {
        start.addingTimeInterval(minutes * 60 + 5)
    }

    @Test func nothingToSayLeavesTheRowAsItWas() {
        #expect(AgentLine([]) == nil)
        #expect(AgentLine([agent("a", .idle)]) == nil)
    }

    @Test func anAgentAtWorkSaysWhatItsDoing() throws {
        let line = try #require(AgentLine([agent("a", .working, "Run the test suite"), agent("b", .idle)]))
        #expect(line.row().shown == ("[claude]", "[claude]", "Run the test suite"))
        // The words shimmer rather than following a second ring under the
        // tab's.
        #expect(line.mark == nil)
        #expect(line.shimmers)
        #expect(!line.isWaiting)
        // How long is in the tooltip rather than on the line.
        #expect(line.help(now: minutes(6)) == "Claude Code is working: Run the test suite, for 6 minutes")
        // The idle session has nothing to show in the popover either.
        #expect(line.agents.map(\.id.id) == ["a"])
    }

    @Test func anAgentThatHasntSaidAnythingSaysItsState() throws {
        let line = try #require(AgentLine([agent("a", .working)]))
        #expect(line.row().shown == ("[claude] Working", "[claude]", nil))
        // VoiceOver hears the agent's name.
        #expect(line.row().lead.spoken == "Claude Code is working")
    }

    @Test func anAgentThatWaitsIsInAmber() throws {
        let line = try #require(AgentLine([agent("a", .waiting(.permission), host: .codex, "git push")]))
        // The icon alone wouldn't say that the words are something to allow.
        #expect(line.row().shown == ("[codex] Approval required:", "[codex]", "git push"))
        #expect(line.isWaiting)
        #expect(!line.shimmers)
        #expect(line.mark == .agent(.waiting(.permission)))
    }

    /// Two agents have both icons, and the one at work longest says what
    /// it's doing. More are counted.
    @Test func severalSessionsAtWorkAreNamedOrCounted() throws {
        let line = try #require(AgentLine([agent("a", .working, at: 60, "Edit a.swift"), agent("b", .working, host: .codex, "Read b.swift")]))
        #expect(line.row().shown == ("[claude] [codex] Working:", "[claude] [codex]", "Read b.swift"))
        let three = try #require(AgentLine([agent("a", .working), agent("b", .working), agent("c", .working, host: .codex)]))
        #expect(three.row().shown == ("3 agents are working", "3 agents", nil))
    }

    /// With another session doing something else, a bare "git push" wouldn't
    /// say which agent wants it.
    @Test func theOneThatWaitsIsNamedBesideOthers() throws {
        let line = try #require(AgentLine([
            agent("a", .working, "Run the test suite"),
            agent("b", .waiting(.permission), host: .codex, at: 120, "git push"),
            agent("c", .finished(failed: false), "Added the tooltip"),
        ]))
        // The words say what the most urgent of the others is doing.
        #expect(line.row().shown == ("[codex] Approval required:", "[codex]", "git push · [claude] Working"))
        #expect(line.isWaiting)
        // The line speaks for the one that waits, so its words don't shimmer
        // while Claude Code works.
        #expect(!line.shimmers)
        #expect(line.mark == .agent(.waiting(.permission)))
        #expect(line.agents.map(\.id.id) == ["b", "a", "c"])
    }

    /// An agent that hasn't said anything has its state after its icon, and
    /// what another session is doing follows after a dot rather than a colon,
    /// which would make it the first one's words.
    @Test func anAgentThatSaidNothingIsNamedBesideOthers() throws {
        let line = try #require(AgentLine([agent("a", .waiting(.question), host: .codex), agent("b", .working, "Run the test suite")]))
        #expect(line.row().shown == ("[codex] Waiting for you", "[codex]", "· [claude] Working"))
    }

    /// The light in the words stops, which says that it finished, so the
    /// line has no mark. Its section in the popover still has the check.
    @Test func aFinishedAgentShowsItsReplyWithoutAMark() throws {
        let line = try #require(AgentLine([agent("a", .finished(failed: false), "Added the line to the tooltip")]))
        #expect(line.row().shown == ("[claude]", "[claude]", "Added the line to the tooltip"))
        #expect(line.mark == nil)
        #expect(!line.shimmers)
        #expect(AgentLine.mark(of: .finished(failed: false)) == .finished)
    }

    @Test func aTurnThatFailedSaysSo() throws {
        let line = try #require(AgentLine([agent("a", .finished(failed: true))]))
        #expect(line.hasFailed)
        #expect(line.mark == .failed)
        // The red cross and the icon say it, so nothing follows them.
        #expect(line.row().shown == ("[claude] Stopped with an error", "[claude]", nil))
        #expect(line.help(now: minutes(5)) == "Claude Code stopped with an error")
        // One that failed among others that finished is counted with them.
        let both = try #require(AgentLine([agent("a", .finished(failed: true)), agent("b", .finished(failed: false), host: .codex, "Done")]))
        #expect(!both.hasFailed)
        #expect(both.mark == nil)
    }

    @Test func thePopoverListsTheMostUrgentFirstAndTheLongestAmongThem() throws {
        let line = try #require(AgentLine([
            agent("late", .working, at: 300),
            agent("done", .finished(failed: false)),
            agent("early", .working, at: 60),
            agent("asks", .waiting(.question), at: 400, "Wants a plan approved"),
        ]))
        #expect(line.agents.map(\.id.id) == ["asks", "early", "late", "done"])
    }

    @Test func eachSectionSaysWhatItsAgentIsDoing() {
        #expect(AgentLine.state(of: .working) == "Working")
        #expect(AgentLine.state(of: .waiting(.permission)) == "Approval required")
        #expect(AgentLine.state(of: .waiting(.question)) == "Waiting for you")
        #expect(AgentLine.state(of: .finished(failed: false)) == "Finished")
        #expect(AgentLine.state(of: .finished(failed: true)) == "Stopped with an error")
        #expect(AgentLine.mark(of: .finished(failed: true)) == .failed)
        #expect(AgentLine.mark(of: .waiting(.question)) == .agent(.waiting(.question)))

        let working = agent("a", .working, "Run the test suite")
        #expect(AgentLine.time(of: working, now: minutes(65)) == "1 hr 5 min")
        #expect(AgentLine.time(of: agent("b", .finished(failed: false)), now: minutes(65)) == nil)
        #expect(AgentLine.detail(of: working) == "Run the test suite")
        #expect(AgentLine.detail(of: agent("c", .finished(failed: true))) == "The agent's turn failed.")
    }

    /// The popover's times change as any agent working or waiting reaches
    /// another minute, and a finished one never moves them.
    @Test func thePopoverRedrawsForEveryAgentAtWork() throws {
        let line = try #require(AgentLine([agent("a", .working, at: 30), agent("b", .waiting(.question), at: 10), agent("c", .finished(failed: false))]))
        #expect(Set(line.minutes.since) == [start.addingTimeInterval(30), start.addingTimeInterval(10)])
    }

    /// A section shows its agent's whole line, on as many lines as it wraps
    /// to, rather than cutting it at two (decision 100). The helper keeps a
    /// line to 120 characters, so all of it fits.
    @MainActor @Test func thePopoverShowsTheWholeLine() async throws {
        let repository = try await Fixture.repository("basic")
        let session = try await RepositorySession.open(containing: repository, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: repository, keepsCommitGraphCurrent: { false })
        let monitor = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        func height(_ activity: String) throws -> CGFloat {
            let line = try #require(AgentLine([agent("a", .finished(failed: false), activity)]))
            let popover = AgentLinePopover(line: line, monitor: monitor, model: model, repositoryName: "basic", close: {})
            return NSHostingView(rootView: popover).fittingSize.height
        }
        let oneLine = try height("Done")
        let twoLines = try height("Moved the agent's line into the branch row and gave it a popover")
        // The longest line the helper sends, with paths that can't break.
        let longest = "I committed PRODUCT.md, DESIGN.md, .impeccable/config.json and .impeccable/design.json as b2f213b on a new branch, tm/i…"
        #expect(longest.count == 120)
        let threeOrMore = try height(longest)
        // Each line the words wrap to adds the same height, so the longest is
        // taller than two lines by at least one more.
        #expect(twoLines > oneLine)
        #expect(threeOrMore - twoLines >= twoLines - oneLine - 1)
    }

    /// The line is as wide as its words up to a limit, so that long ones fade
    /// out rather than running on to the buttons at the row's right end.
    @MainActor @Test func aLongLineStopsShortOfTheButtons() async throws {
        let repository = try await Fixture.repository("basic")
        let session = try await RepositorySession.open(containing: repository, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: repository, keepsCommitGraphCurrent: { false })
        let monitor = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        func width(_ activity: String, offered: CGFloat = 900) throws -> CGFloat {
            let line = try #require(AgentLine([agent("a", .working, activity)]))
            let view = BranchAgentLine(line: line, monitor: monitor, model: model, repositoryName: "basic")
            return NSHostingController(rootView: view).sizeThatFits(in: CGSize(width: offered, height: BranchBar.buttonSize)).width
        }
        // The agent's icon leads, in place of its name (decision 161).
        let name = NSHostingController(rootView: AgentWords(icon: .claude, words: "", spoken: "").text.font(.system(size: BranchBar.fontSize)))
            .sizeThatFits(in: CGSize(width: 900, height: BranchBar.buttonSize)).width
        let widest = name + BranchAgentLine.wordsGap + BranchAgentLine.widestWords + 2 * BranchBar.partPadding
        let short = try width("Run the tests")
        let long = try width("Reading BranchAgentLine.swift to see how the second line is cut short")
        #expect(short < widest)
        #expect(abs(long - widest) < 0.5)
        // However much longer it gets, and as narrow as the row makes it.
        #expect(try width(String(repeating: "word ", count: 24)) == long)
        #expect(try width(String(repeating: "word ", count: 24), offered: 200) <= 200)
    }

    /// When what the line says changes, the old words fade out before the
    /// new ones fade in where they were. Fading one into the other drew both
    /// at once, and the old words slid across the new ones to where the new
    /// line put them, so the line looked garbled while it changed.
    @MainActor @Test func oneLineFadesOutBeforeTheNextFadesIn() async throws {
        let repository = try await Fixture.repository("basic")
        let session = try await RepositorySession.open(containing: repository, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: repository, keepsCommitGraphCurrent: { false })
        let monitor = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        // A mark comes in and the lead grows, which moves the words.
        let working = try #require(AgentLine([agent("a", .working, "Run the test suite")]))
        let waiting = try #require(AgentLine([agent("a", .waiting(.permission), "git push")]))
        let before = try await DrawnLine(working, monitor: monitor, model: model).settledInk()
        let after = try await DrawnLine(waiting, monitor: monitor, model: model).settledInk()
        let onlyBefore = before.subtracting(after)
        let onlyAfter = after.subtracting(before)
        #expect(onlyBefore.count > 100 && onlyAfter.count > 100)

        let drawn = DrawnLine(working, monitor: monitor, model: model)
        await drawn.wait(0.3)
        drawn.changing.line = waiting
        var frames: [Set<Int>] = []
        let end = Date().addingTimeInterval(BranchAgentLine.fadeOut + BranchAgentLine.fadeIn + 0.3)
        while Date() < end {
            await drawn.wait(0.015)
            frames.append(try drawn.ink())
        }
        // Each frame has one line or the other, never both. A little of
        // both is antialiasing where their letters meet.
        for (index, frame) in frames.enumerated() {
            let old = frame.intersection(onlyBefore).count
            let new = frame.intersection(onlyAfter).count
            #expect(old < 20 || new < 20, "frame \(index) has \(old) pixels of the old line and \(new) of the new")
        }
        await drawn.wait(0.5)
        #expect(try drawn.ink() == after)
    }

    /// Lines that come while one fades into the next only change which line
    /// it goes on to, so the line ends up saying the last of them.
    @MainActor @Test func aBurstOfLinesEndsOnTheLast() async throws {
        let repository = try await Fixture.repository("basic")
        let session = try await RepositorySession.open(containing: repository, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: repository, keepsCommitGraphCurrent: { false })
        let monitor = AgentMonitor(supportFolder: URL(filePath: "/nonexistent"), checkInterval: nil)
        let lines = try ["Run the test suite", "Read a.swift", "Read b.swift", "Edit c.swift"].map {
            try #require(AgentLine([agent("a", .working, $0)]))
        }
        let last = try await DrawnLine(lines[3], monitor: monitor, model: model).settledInk()
        let drawn = DrawnLine(lines[0], monitor: monitor, model: model)
        await drawn.wait(0.3)
        for line in lines.dropFirst() {
            drawn.changing.line = line
            await drawn.wait(0.02)
        }
        // Long enough for one more fade, in case the last line came after
        // the first fade had put another in.
        await drawn.wait(2 * (BranchAgentLine.fadeOut + BranchAgentLine.fadeIn) + BranchAgentLine.stay + 1)
        #expect(try drawn.ink() == last)
    }
}

/// A line the test changes, as the agent monitor does.
@MainActor @Observable
private final class ChangingLine {
    var line: AgentLine

    init(_ line: AgentLine) {
        self.line = line
    }
}

/// The agent line on white, which reads the line in its body, so that it
/// redraws when the test changes it.
private struct ChangingLineView: View {
    let changing: ChangingLine
    let monitor: AgentMonitor
    let model: RepositoryModel

    var body: some View {
        BranchAgentLine(line: changing.line, monitor: monitor, model: model, repositoryName: "basic")
            .frame(width: 480, height: BranchBar.buttonSize, alignment: .leading)
            .background(Color.white)
    }
}

/// The branch row's agent line on white, in a window that's never shown,
/// which a test can change and see which pixels have ink.
@MainActor
private final class DrawnLine {
    let changing: ChangingLine
    private let window: NSWindow
    private let host: NSView

    init(_ line: AgentLine, monitor: AgentMonitor, model: RepositoryModel) {
        changing = ChangingLine(line)
        host = NSHostingView(rootView: ChangingLineView(changing: changing, monitor: monitor, model: model))
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 480, height: BranchBar.buttonSize), styleMask: .borderless,
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
    }

    /// Runs the run loop, which plays the animations, and lets the main
    /// actor's other work run between its turns, which spinning the run loop
    /// from within a test on the main actor doesn't, such as the task that
    /// fades the line.
    func wait(_ seconds: TimeInterval) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            Self.runLoop(for: 0.005)
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Outside `wait`, since an async function can't run the run loop.
    private static func runLoop(for seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func settledInk() async throws -> Set<Int> {
        await wait(0.3)
        return try ink()
    }

    /// The pixels darker than the white behind the line, by a little more
    /// than a line a tenth of the way in shows.
    func ink() throws -> Set<Int> {
        host.layoutSubtreeIfNeeded()
        let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        try #require(image.bitsPerSample == 8 && !image.isPlanar)
        let data = try #require(image.bitmapData)
        let first = image.bitmapFormat.contains(.alphaFirst) ? 1 : 0
        var ink: Set<Int> = []
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let pixel = data + y * image.bytesPerRow + x * image.samplesPerPixel + first
                let darkness = 3 * 255 - Int(pixel[0]) - Int(pixel[1]) - Int(pixel[2])
                if darkness > 24 { ink.insert(y * image.pixelsWide + x) }
            }
        }
        return ink
    }
}
