import Foundation
import GitRunner
import Synchronization
import Testing
@testable import AgentEngine

/// Asking an agent to resolve a file's conflicts (decision 60).
struct ConflictResolutionAgentTests {
    let request = ConflictResolutionRequest(
        worktree: "/work",
        path: "Sources/LoginView.swift",
        ours: .init(name: "main", detail: "a17f9d3 · Add a retry button"),
        theirs: .init(name: "origin/main", detail: "86b3386 · Show the error"),
        conflicts: [
            .init(before: "struct LoginView {\n", ours: "    var attempts = 0\n", theirs: "    var failure: String?\n", after: "}\n"),
            .init(before: "", ours: "a\n", base: "base\n", theirs: "", after: ""),
        ]
    )
    let claude = CommitMessageAgent(kind: .claude, executable: "/usr/local/bin/claude", model: "sonnet")

    final class Inputs: Sendable {
        let inputs = Mutex<[(ProgramCommand, String)]>([])
    }

    /// A run that answers with Claude Code's JSON around `reply`.
    func claudeReply(_ reply: String, _ inputs: Inputs = Inputs()) -> @Sendable (ProgramCommand, [UInt8]) async throws -> ProgramResult {
        { command, input in
            inputs.inputs.withLock { $0.append((command, String(decoding: input, as: UTF8.self))) }
            let json = #"{"type":"result","is_error":false,"result":\#(String(reflecting: reply))}"#
            return ProgramResult(status: .exited(0), output: Array(json.utf8), errorOutput: "", duration: .seconds(12))
        }
    }

    @Test func sendsEachConflictWithGitsMarkersInBlocksOfItsOwn() {
        let input = ConflictResolutionPrompt.input(for: request, token: "feedface")
        #expect(input == """
            <context-feedface>
            File: Sources/LoginView.swift
            First side: main (a17f9d3 · Add a retry button)
            Second side: origin/main (86b3386 · Show the error)
            Conflicts: 2
            </context-feedface>

            <conflict-1-feedface>
            struct LoginView {
            <<<<<<< first side, main
                var attempts = 0
            =======
                var failure: String?
            >>>>>>> second side, origin/main
            }
            </conflict-1-feedface>

            <conflict-2-feedface>
            <<<<<<< first side, main
            a
            ||||||| what both started from
            base
            =======
            >>>>>>> second side, origin/main
            </conflict-2-feedface>

            """)
    }

    @Test func readsTheLinesAndTheReasonForEachConflict() {
        let reply = """
            Here you go.
            <conflict n="1">
            <why>main counts attempts,
            and origin/main keeps the error.</why>
            <lines>
                var attempts = 0
                var failure: String?
            </lines>
            </conflict>
            <conflict n="2">
            <why>origin/main took it out.</why>
            <lines>
            </lines>
            </conflict>
            """
        #expect(ConflictResolutionPrompt.parse(reply, count: 2) == [
            0: .init(reason: "main counts attempts, and origin/main keeps the error.", lines: "    var attempts = 0\n    var failure: String?"),
            1: .init(reason: "origin/main took it out.", lines: ""),
        ])
    }

    @Test func anAgentCanSayThatItCantTell() {
        let reply = "<conflict n=\"1\">\n<why>Nothing says whether 4 or 12 is right.</why>\n<unsure/>\n</conflict>\n<conflict n=\"2\">\n<unsure/>\n</conflict>"
        // One that doesn't say why has nothing to show.
        #expect(ConflictResolutionPrompt.parse(reply, count: 2) == [0: .init(reason: "Nothing says whether 4 or 12 is right.", lines: nil)])
    }

    /// Claude Code and OpenCode mostly wrote it like this when they were tried,
    /// where the instructions ask for it in place of the lines and their tags.
    @Test(arguments: ["\n<unsure/>\n", "<unsure/>", "\n  <unsure />\n", "\n<unsure></unsure>\n", "\n<unsure/>\n  \"maxRetries\": 4,\n"])
    func aMarkForNotKnowingIsNeverALineOfTheFile(_ lines: String) {
        let reply = "<conflict n=\"1\">\n<why>Nothing says whether 4 or 12 is right.</why>\n<lines>\(lines)</lines>\n</conflict>"
        #expect(ConflictResolutionPrompt.parse(reply, count: 1) == [0: .init(reason: "Nothing says whether 4 or 12 is right.", lines: nil)])
        // Nor when it doesn't say why.
        #expect(ConflictResolutionPrompt.parse("<conflict n=\"1\"><lines>\(lines)</lines></conflict>", count: 1).isEmpty)
    }

    @Test func aLineThatOnlyHasTheMarkInItIsALine() {
        let reply = "<conflict n=\"1\"><why>Kept it.</why><lines>\nlet mark = \"<unsure/>\"\n</lines></conflict>"
        #expect(ConflictResolutionPrompt.parse(reply, count: 1) == [0: .init(reason: "Kept it.", lines: "let mark = \"<unsure/>\"")])
    }

    @Test func readsAReplyWithWindowsLineEndings() {
        let reply = "<conflict n=\"1\">\r\n<why>Kept both.</why>\r\n<lines>\r\nport=443\r\ntls=on\r\n</lines>\r\n</conflict>"
        #expect(ConflictResolutionPrompt.parse(reply, count: 1) == [0: .init(reason: "Kept both.", lines: "port=443\ntls=on")])
    }

    @Test func leavesOutConflictsItDidntAnswerAndCodeFences() {
        let reply = "<conflict n=\"2\">\n<lines>\n```swift\nb\n```\n</lines>\n</conflict>"
        #expect(ConflictResolutionPrompt.parse(reply, count: 2) == [1: .init(reason: "", lines: "b")])
    }

    @Test func runsTheAgentWithNoToolsAndTheFileOnItsInput() async throws {
        let inputs = Inputs()
        let resolution = try await ConflictResolutionWriter.resolve(
            request,
            with: claude,
            makeToken: { "feedface" },
            run: claudeReply("<conflict n=\"1\"><why>Kept both.</why><lines>\nx\n</lines></conflict>", inputs)
        )
        #expect(resolution == AgentResolution(answers: [0: .init(reason: "Kept both.", lines: "x")], duration: .seconds(12)))
        let (command, input) = try #require(inputs.inputs.withLock { $0.first })
        #expect(command.arguments.contains("--tools="))
        #expect(command.arguments.contains(ConflictResolutionPrompt.instructions))
        #expect(command.arguments.last == ConflictResolutionPrompt.task)
        #expect(command.environment[CommitMessageCommand.generatingVariable] == "1")
        #expect(command.timeout == ConflictResolutionWriter.shortestTimeLimit)
        #expect(input.hasPrefix("<context-feedface>"))
    }

    @Test func aReplyWithNoConflictsIsAFailure() async throws {
        await #expect(throws: CommitMessageError.agentFailed("Claude Code", message: "Claude Code replied without an answer.", output: "Not sure.")) {
            try await ConflictResolutionWriter.resolve(request, with: claude, run: claudeReply("Not sure."))
        }
    }

    @Test func aLongTimeLimitStaysLong() {
        var agent = claude
        agent.timeLimit = .seconds(600)
        #expect(ConflictResolutionWriter.command(for: agent, worktree: "/work").timeout == .seconds(600))
    }

    @Test func aRequestThatsTooBigDoesntFit() {
        var big = request
        big.conflicts[0].ours = String(repeating: "x", count: ConflictResolutionRequest.sizeLimit)
        #expect(request.fits)
        #expect(!big.fits)
    }
}
