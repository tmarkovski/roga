import Darwin
import Foundation
import GitRunner
import Synchronization
import Testing
import TestSupport
@testable import Askpass

/// The `roga-askpass` executable that the tests build beside themselves, which
/// does what the `roga` helper does when git or ssh runs it.
private let helper: String = {
    // The tests' own binary is inside `RogaKitPackageTests.xctest`, in the
    // folder where SwiftPM puts the executables.
    var info = Dl_info()
    guard dladdr(#dsohandle, &info) != 0, let name = info.dli_fname else { return "" }
    var folder = URL(filePath: String(cString: name))
    for _ in 0..<5 {
        folder.deleteLastPathComponent()
        let path = folder.appending(path: "roga-askpass").path(percentEncoded: false)
        if FileManager.default.isExecutableFile(atPath: path) { return path }
    }
    return ""
}()

/// Runs a program with `environment` added to the tests' own, nothing on its
/// standard input, and no terminal.
///
/// It runs programs the way Roga does rather than with Foundation's `Process`,
/// whose `waitUntilExit()` sometimes never saw a program exit once an `await`
/// had moved the test to another of Swift's shared threads. Two of these tests
/// waited that way for two hours in 0.0.19's release run. Here nothing holds up
/// a shared thread while it waits, a test's time limit stops the program, and a
/// program still running after 30 seconds is stopped and fails the test.
private func run(_ executable: String, _ arguments: [String], environment: [String: String]) async throws -> ProgramResult {
    var command = ProgramCommand(executable, arguments)
    command.environment = environment
    command.timeout = .seconds(30)
    let programs = Programs(searchPath: ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")
    return try await programs.run(command)
}

/// The questions an answer was asked, in order.
private final class Asked: Sendable {
    private let prompts = Mutex<[AskpassPrompt]>([])

    func add(_ prompt: AskpassPrompt) {
        prompts.withLock { $0.append(prompt) }
    }

    var all: [AskpassPrompt] {
        prompts.withLock { $0 }
    }
}

@Suite(.timeLimit(.minutes(1)))
struct AskpassListenerTests {
    @Test func theHelperPrintsTheAnswer() async throws {
        try #require(!helper.isEmpty, "the tests build roga-askpass beside themselves")
        let listener = try AskpassListener()
        defer { listener.stop() }
        let asked = Asked()
        let token = listener.register { prompt in
            asked.add(prompt)
            return "s3cret"
        }
        let ran = try await run(helper, ["Password for 'https://tm@example.test': "], environment: listener.environment(token: token, helper: helper))
        #expect(ran.status == .exited(0))
        #expect(ran.text == "s3cret\n")
        #expect(asked.all.map(\.kind) == [.password])
    }

    @Test func aCancelledQuestionEndsTheHelperWithAFailure() async throws {
        try #require(!helper.isEmpty)
        let listener = try AskpassListener()
        defer { listener.stop() }
        let token = listener.register { _ in nil }
        let ran = try await run(helper, ["Username for 'https://example.test': "], environment: listener.environment(token: token, helper: helper))
        #expect(ran.status == .exited(1))
        #expect(ran.output.isEmpty)
    }

    @Test func aTokenNobodyRegisteredGetsNoAnswer() async throws {
        try #require(!helper.isEmpty)
        let listener = try AskpassListener()
        defer { listener.stop() }
        let registered = listener.register { _ in "s3cret" }
        let ran = try await run(helper, ["Password: "], environment: listener.environment(token: UUID().uuidString, helper: helper))
        #expect(ran.status == .exited(1))
        listener.unregister(registered)
        let afterwards = try await run(helper, ["Password: "], environment: listener.environment(token: registered, helper: helper))
        #expect(afterwards.status == .exited(1))
    }

    @Test func aCommandEndingCancelsItsQuestion() async throws {
        try #require(!helper.isEmpty)
        let listener = try AskpassListener()
        defer { listener.stop() }
        let started = AsyncStream<Void>.makeStream()
        let wasCancelled = Mutex(false)
        let token = listener.register { _ in
            started.continuation.yield()
            // Waits like someone who hasn't answered yet.
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            wasCancelled.withLock { $0 = true }
            return "too late"
        }
        async let ran = run(helper, ["Password: "], environment: listener.environment(token: token, helper: helper))
        for await _ in started.stream { break }
        listener.unregister(token)
        #expect(try await ran.status == .exited(1))
        let deadline = ContinuousClock.now + .seconds(5)
        while !wasCancelled.withLock({ $0 }), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(wasCancelled.withLock { $0 })
    }

    @Test func hooksStillReachTheHooks() {
        let environment = [AskpassHelper.socketVariable: "/s", AskpassHelper.tokenVariable: "t"]
        #expect(AskpassHelper.isAsked(arguments: ["roga", "Password: "], environment: environment))
        #expect(!AskpassHelper.isAsked(arguments: ["roga", "hook", "--host", "claude", "--event", "Stop"], environment: environment))
        #expect(!AskpassHelper.isAsked(arguments: ["roga", "hook"], environment: environment))
        #expect(!AskpassHelper.isAsked(arguments: ["roga", "Password: "], environment: [:]))
    }

    /// git asks for a username and then a password once its credential helpers
    /// have nothing, as it would for a push, and uses what comes back.
    @Test func gitAsksThroughTheHelper() async throws {
        try #require(!helper.isEmpty)
        let listener = try AskpassListener()
        defer { listener.stop() }
        let asked = Asked()
        let token = listener.register { prompt in
            asked.add(prompt)
            return prompt.kind == .username ? "tm" : "s3cret"
        }
        let git = try await TestGit.make()
        var command = GitCommand("credential", "fill")
        // No credential helper, so git has to ask.
        command.configuration = ["credential.helper": ""]
        let input = Array("protocol=https\nhost=git.example.test\npath=team/repo.git\n\n".utf8)
        let result = try await GitPrompts.$environment.withValue(listener.environment(token: token, helper: helper)) {
            try await git.run(command, input: input)
        }
        #expect(result.text.contains("username=tm\n"))
        #expect(result.text.contains("password=s3cret\n"))
        #expect(asked.all.map(\.kind) == [.username, .password])
        #expect(asked.all.map(\.host) == ["git.example.test", "git.example.test"])
    }

    /// Without the helper, git can't ask, which is how every command ran before.
    @Test func gitCantAskWithoutIt() async throws {
        let git = try await TestGit.make()
        var command = GitCommand("credential", "fill")
        command.configuration = ["credential.helper": ""]
        let input = Array("protocol=https\nhost=git.example.test\n\n".utf8)
        await #expect(throws: GitError.self) { try await git.run(command, input: input) }
    }

    /// ssh asks for a key's passphrase through the helper even with no
    /// terminal. ssh-keygen asks the same way ssh does, without a server.
    @Test func sshAsksForAPassphraseThroughTheHelper() async throws {
        try #require(!helper.isEmpty)
        let folder = FileManager.default.temporaryDirectory.appending(path: "ap-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = folder.appending(path: "id_ed25519").path(percentEncoded: false)
        let made = try await run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "pass phrase", "-C", "test", "-f", key], environment: [:])
        try #require(made.status == .exited(0))

        let listener = try AskpassListener()
        defer { listener.stop() }
        let asked = Asked()
        let token = listener.register { prompt in
            asked.add(prompt)
            return "pass phrase"
        }
        let ran = try await run("/usr/bin/ssh-keygen", ["-y", "-f", key], environment: listener.environment(token: token, helper: helper))
        #expect(ran.status == .exited(0))
        #expect(ran.text.hasPrefix("ssh-ed25519 "))
        #expect(asked.all.map(\.kind) == [.passphrase])
    }
}
