import AgentEngine
import AgentHooks
import Foundation
import GitRunner

/// Reads what OpenCode's sessions are doing from the events of its server
/// (decision 164), as `HookListener` hears Claude Code's and Codex's hooks.
///
/// OpenCode runs one server for everyone's windows, and `opencode api GET
/// /api/event` passes on its events, so Roga never needs the server's address
/// or password. Roga never starts that server either: it asks `opencode
/// service status` whether one runs, every `checkInterval` while none does,
/// and reads its events only while it runs. When the events stop, because the
/// server stopped, Roga asks again.
///
/// Once it's reading, it asks the server which sessions are running and
/// which wait for an answer, for the ones that started before Roga could
/// hear them, as the monitor asks Claude Code at launch.
enum OpenCodeReader {
    /// Whether Roga reads OpenCode's events, for Settings.
    enum Connection: Equatable, Sendable {
        /// Roga hasn't asked yet.
        case starting
        /// OpenCode's server isn't running, so there's nothing to read until
        /// someone opens OpenCode.
        case serverStopped
        /// Roga reads the server's events.
        case reading
        /// Roga couldn't ask or read, for this reason, and tries again.
        case failed(String)
    }

    /// What the server said about the sessions it was running when Roga
    /// started reading.
    struct Running: Equatable, Sendable {
        struct Session: Equatable, Sendable {
            var id: String
            var folder: String?
            var parent: String?
        }

        /// When Roga asked, which events after it know better than.
        var asked: Date
        var sessions: [Session]
        /// The sessions waiting for an answer to a permission request or a
        /// question.
        var waiting: Set<String>
        /// The server's process, whose exit ends its sessions.
        var pid: Int32?
    }

    enum Update: Sendable {
        case connection(Connection)
        case running(Running)
        case events([HookEvent])
    }

    /// How often Roga asks whether the server runs while it doesn't.
    static let checkInterval = Duration.seconds(30)
    /// How long Roga waits before trying again after reading failed.
    static let retryDelay = Duration.seconds(5)
    /// The longest line Roga reads. A longer one, such as a tool's whole
    /// output, is passed over.
    static let lineLimit = 4 << 20
    /// The most running sessions Roga asks about one by one.
    static let sessionsAsked = 32

    /// Environment for every `opencode` Roga runs, so that none of them
    /// updates OpenCode.
    static let environment = ["OPENCODE_DISABLE_AUTOUPDATE": "1"]

    /// What Roga reads from the server, for as long as the returned stream is
    /// iterated. Ending the iteration stops every `opencode` it started.
    static func updates(executable: String, programs: Programs) -> AsyncStream<Update> {
        let (stream, continuation) = AsyncStream.makeStream(of: Update.self)
        let task = Task.detached {
            await read(executable: executable, programs: programs) { continuation.yield($0) }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    private static func read(executable: String, programs: Programs, send: @Sendable (Update) -> Void) async {
        var last: Connection?
        func say(_ connection: Connection) {
            if connection != last { send(.connection(connection)) }
            last = connection
        }
        while !Task.isCancelled {
            let delay: Duration
            do {
                if try await serverRuns(executable: executable, programs: programs) {
                    try await readEvents(executable: executable, programs: programs, say: say, send: send)
                    // The server stopped, or someone stopped `opencode api`.
                    delay = .seconds(1)
                } else {
                    say(.serverStopped)
                    delay = checkInterval
                }
            } catch is CancellationError {
                return
            } catch {
                // `opencode api` fails when the server it reads stops, which
                // is OpenCode being closed rather than something going wrong.
                if (try? await serverRuns(executable: executable, programs: programs)) == false {
                    say(.serverStopped)
                    delay = checkInterval
                } else {
                    say(.failed(reason(error)))
                    delay = retryDelay
                }
            }
            guard (try? await Task.sleep(for: delay)) != nil else { return }
        }
    }

    /// Whether OpenCode's server runs: `opencode service status` prints its
    /// address while it does and "stopped" while it doesn't.
    static func serverRuns(executable: String, programs: Programs) async throws -> Bool {
        let result = try await programs.run(command(executable, ["service", "status"]))
        guard result.status == .exited(0) else {
            throw ProgramError.exited(command(executable, ["service", "status"]), result.status, errorOutput: result.errorOutput)
        }
        return isRunning(statusOutput: String(decoding: result.output, as: UTF8.self))
    }

    static func isRunning(statusOutput: String) -> Bool {
        statusOutput.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("http")
    }

    private static func readEvents(
        executable: String,
        programs: Programs,
        say: (Connection) -> Void,
        send: @Sendable (Update) -> Void
    ) async throws {
        var translator = OpenCodeEvents()
        if let info = try? await api(executable, "/api/info", programs: programs),
           let pid = OpenCodeEvents.serverPID(info) {
            translator.serverPID = pid
            translator.processStart = AgentProcess.startTime(of: pid)
        }
        var chunks = programs.stream(command(executable, ["api", "GET", "/api/event"])).makeAsyncIterator()
        // The server says it's connected first, and its events wait in the
        // stream while Roga asks what's running.
        guard let first = try await chunks.next() else { return }
        let running = await running(executable: executable, programs: programs, pid: translator.serverPID)
        for session in running.sessions {
            translator.remember(session: session.id, folder: session.folder, parent: session.parent)
        }
        send(.running(running))
        say(.reading)

        var lines = LineSplitter(limit: lineLimit)
        var chunk: [UInt8]? = first
        while let bytes = chunk {
            var events: [HookEvent] = []
            for line in lines.lines(in: bytes) {
                events += translator.events(fromLine: line)
            }
            if !events.isEmpty { send(.events(events)) }
            chunk = try await chunks.next()
        }
    }

    /// The sessions the server is running, and which of them wait for an
    /// answer. The lists of requests are kept by folder, so Roga asks in each
    /// running session's folder.
    static func running(executable: String, programs: Programs, pid: Int32?) async -> Running {
        let asked = Date()
        let active = (try? await api(executable, "/api/session/active", programs: programs)).map(OpenCodeEvents.activeSessions) ?? []
        var sessions: [Running.Session] = []
        for id in active.prefix(sessionsAsked) {
            let info = (try? await api(executable, "/api/session/\(id)", programs: programs)).flatMap(OpenCodeEvents.sessionInfo)
            sessions.append(Running.Session(id: id, folder: info?.folder, parent: info?.parent.flatMap { $0.isEmpty ? nil : $0 }))
        }
        var waiting: Set<String> = []
        for folder in Set(sessions.compactMap(\.folder)).sorted() {
            for path in ["/api/permission/request", "/api/form"] {
                if let list = try? await api(executable, path, in: folder, programs: programs) {
                    waiting.formUnion(OpenCodeEvents.waitingSessions(list))
                }
            }
        }
        return Running(asked: asked, sessions: sessions, waiting: waiting, pid: pid)
    }

    /// What `opencode api GET` answers for a path.
    static func api(_ executable: String, _ path: String, in folder: String? = nil, programs: Programs) async throws -> [UInt8] {
        var command = command(executable, ["api", "GET", path])
        command.directory = folder
        command.timeout = .seconds(10)
        let result = try await programs.run(command)
        guard result.status == .exited(0) else {
            throw ProgramError.exited(command, result.status, errorOutput: result.errorOutput)
        }
        return result.output
    }

    static func command(_ executable: String, _ arguments: [String]) -> ProgramCommand {
        var command = ProgramCommand(executable, arguments)
        command.environment = environment
        command.timeout = .seconds(10)
        return command
    }

    /// Why reading failed, in OpenCode's words where it gave some.
    private static func reason(_ error: any Error) -> String {
        if case .exited(_, _, let words)? = error as? ProgramError, !words.isEmpty {
            return words.split(whereSeparator: \.isNewline).last.map(String.init) ?? words
        }
        return String(describing: error)
    }
}

/// Splits the bytes of a stream into lines, keeping what comes after the last
/// line ending for the next bytes. A line longer than the limit is passed
/// over whole.
struct LineSplitter {
    let limit: Int
    private var pending: [UInt8] = []
    private var skipping = false

    init(limit: Int) {
        self.limit = limit
    }

    mutating func lines(in bytes: [UInt8]) -> [String] {
        var lines: [String] = []
        var start = bytes.startIndex
        while let end = bytes[start...].firstIndex(of: UInt8(ascii: "\n")) {
            if !skipping {
                pending.append(contentsOf: bytes[start..<end])
                if pending.last == UInt8(ascii: "\r") { pending.removeLast() }
                if pending.count <= limit { lines.append(String(decoding: pending, as: UTF8.self)) }
            }
            pending.removeAll(keepingCapacity: true)
            skipping = false
            start = end + 1
        }
        if !skipping {
            pending.append(contentsOf: bytes[start...])
            if pending.count > limit {
                pending.removeAll()
                skipping = true
            }
        }
        return lines
    }
}
