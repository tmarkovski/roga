import Darwin
import Dispatch
import Foundation
import Synchronization

/// Why Roga couldn't listen for questions from the askpass helper.
public enum AskpassListenerError: Error, Sendable, Hashable, CustomStringConvertible {
    case pathTooLong(String)
    case system(String, path: String, errorNumber: Int32)

    public var description: String {
        switch self {
        case .pathTooLong(let path):
            "Can't listen for git's questions at \(path), because the path is longer than a socket's can be."
        case .system(let call, let path, let errorNumber):
            "Can't listen for git's questions at \(path), because \(call) failed: \(String(cString: strerror(errorNumber)))."
        }
    }
}

/// Listens for the questions that git and ssh ask through the `roga` helper, and
/// passes each one to whoever is waiting for the command that asked.
///
/// Each copy of Roga has a socket of its own, in a new folder in its temporary
/// folder that only the user can open, because the helper is only ever run by
/// git commands this copy started, and the socket's path goes to them in the
/// environment. It isn't the hooks' socket (decision 41), where helpers write a
/// line and leave within a fraction of a second: here the helper waits for as
/// long as someone takes to answer.
///
/// A command gets a token when it starts, from `register`, and the token goes
/// in its environment. A question with a token nobody registered, or one
/// that's been unregistered because its command ended, gets no answer, so no
/// other program can use the socket to put a question in front of someone.
public final class AskpassListener: Sendable {
    /// Answers a question, or returns nil when someone cancelled it. It's
    /// cancelled itself when the command ends or the helper goes away first.
    public typealias Answer = @Sendable (AskpassPrompt) async -> String?

    public let socketPath: String
    private let folder: String
    private let ownsFolder: Bool
    /// Where everything to do with the sockets happens, one thing at a time.
    private let queue = DispatchQueue(label: "sh.roga.askpass", qos: .userInitiated)
    private let state = Mutex(State())

    private struct State {
        var accepting: (any DispatchSourceRead)?
        var answers: [String: Answer] = [:]
        var connections: [UInt64: Connection] = [:]
        var nextConnection: UInt64 = 0
        var stopped = false
    }

    private struct Connection {
        var descriptor: Int32
        var source: any DispatchSourceRead
        var buffer: [UInt8] = []
        /// The command's token, once the helper has sent its question.
        var token: String?
        var answering: Task<Void, Never>?
    }

    /// Starts listening on a socket in a new folder of its own, or in `folder`.
    public init(folder: URL? = nil) throws {
        if let folder {
            self.folder = folder.path(percentEncoded: false)
            ownsFolder = false
        } else {
            let template = (NSTemporaryDirectory() as NSString).appendingPathComponent("roga-askpass.XXXXXX")
            var bytes = Array(template.utf8CString)
            guard mkdtemp(&bytes) != nil else {
                throw AskpassListenerError.system("mkdtemp", path: template, errorNumber: errno)
            }
            self.folder = String(cString: bytes)
            ownsFolder = true
        }
        let path = (self.folder as NSString).appendingPathComponent("askpass.sock")
        socketPath = path

        let listening = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listening >= 0 else { throw AskpassListenerError.system("socket", path: path, errorNumber: errno) }
        _ = fcntl(listening, F_SETFD, FD_CLOEXEC)
        _ = fcntl(listening, F_SETFL, O_NONBLOCK)
        unlink(path)
        guard let bound = AskpassSocket.withAddress(of: path, { bind(listening, $0, $1) }) else {
            close(listening)
            throw AskpassListenerError.pathTooLong(path)
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(listening, 16) == 0 else {
            let error = errno
            close(listening)
            throw AskpassListenerError.system("bind", path: path, errorNumber: error)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: listening, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptWaiting(on: listening) }
        source.setCancelHandler { close(listening) }
        state.withLock { $0.accepting = source }
        source.resume()
    }

    /// The variables that make git and ssh ask through `helper` for a command
    /// with `token`. ssh asks through it even when there's a terminal, as when
    /// Roga is started from one.
    public func environment(token: String, helper: String) -> [String: String] {
        [
            "GIT_ASKPASS": helper,
            "SSH_ASKPASS": helper,
            "SSH_ASKPASS_REQUIRE": "force",
            AskpassHelper.socketVariable: socketPath,
            AskpassHelper.tokenVariable: token,
        ]
    }

    /// Takes questions for a command that's about to start, and returns the
    /// token that goes in its environment.
    public func register(_ answer: @escaping Answer) -> String {
        let token = UUID().uuidString
        state.withLock { $0.answers[token] = answer }
        return token
    }

    /// Stops taking questions for a command that has ended, and cancels any it
    /// asked that are still waiting.
    public func unregister(_ token: String) {
        state.withLock { _ = $0.answers.removeValue(forKey: token) }
        queue.async { [self] in
            let waiting = state.withLock { state in state.connections.filter { $0.value.token == token }.map(\.key) }
            for id in waiting { end(id) }
        }
    }

    /// Stops listening, cancels every question, and removes the socket. Don't
    /// call it from inside an `Answer`.
    public func stop() {
        queue.sync {
            let ids = state.withLock { state -> [UInt64] in
                guard !state.stopped else { return [] }
                state.stopped = true
                state.accepting?.cancel()
                state.accepting = nil
                state.answers = [:]
                return Array(state.connections.keys)
            }
            for id in ids { end(id) }
        }
        unlink(socketPath)
        if ownsFolder { rmdir(folder) }
    }

    // MARK: On the queue

    private func acceptWaiting(on listening: Int32) {
        while true {
            let descriptor = accept(listening, nil, nil)
            guard descriptor >= 0 else { return }
            open(descriptor)
        }
    }

    private func open(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var user: uid_t = 0
        var group: gid_t = 0
        guard getpeereid(descriptor, &user, &group) == 0, user == getuid() else {
            close(descriptor)
            return
        }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let source = state.withLock { state -> (any DispatchSourceRead)? in
            guard !state.stopped else { return nil }
            let id = state.nextConnection
            state.nextConnection += 1
            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.read(id) }
            source.setCancelHandler { close(descriptor) }
            state.connections[id] = Connection(descriptor: descriptor, source: source)
            return source
        }
        guard let source else {
            close(descriptor)
            return
        }
        source.resume()
    }

    /// Reads what the helper sent. Its question is the first line, and the
    /// connection closing before it's answered means the helper has gone, as
    /// when git was stopped.
    private func read(_ id: UInt64) {
        guard let descriptor = state.withLock({ $0.connections[id]?.descriptor }) else { return }
        var chunk = [UInt8](repeating: 0, count: 4096)
        let count = chunk.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
        if count < 0, errno == EAGAIN || errno == EINTR { return }
        guard count > 0 else {
            end(id)
            return
        }
        enum Outcome { case waiting, tooLong, asked(AskpassRequest, Answer?) }
        let outcome = state.withLock { state -> Outcome in
            guard var connection = state.connections[id], connection.token == nil else { return .waiting }
            connection.buffer += chunk[..<count]
            guard let end = connection.buffer.firstIndex(of: UInt8(ascii: "\n")) else {
                state.connections[id] = connection
                return connection.buffer.count > AskpassSocket.lineLimit ? .tooLong : .waiting
            }
            guard let request = try? JSONDecoder().decode(AskpassRequest.self, from: Data(connection.buffer[..<end])) else {
                return .tooLong
            }
            connection.token = request.token
            connection.buffer = []
            state.connections[id] = connection
            return .asked(request, state.answers[request.token])
        }
        switch outcome {
        case .waiting:
            return
        case .tooLong:
            end(id)
        case .asked(_, nil):
            reply(nil, to: id)
        case .asked(let request, let answer?):
            // A question that was cancelled has already lost its connection, so
            // whatever this returns then goes nowhere.
            let task = Task { [weak self] in
                let answered = await answer(AskpassPrompt(text: request.prompt))
                self?.queue.async { self?.reply(answered, to: id) }
            }
            state.withLock { $0.connections[id]?.answering = task }
        }
    }

    /// Sends the answer, or that there's none, and closes the connection.
    private func reply(_ answer: String?, to id: UInt64) {
        guard let descriptor = state.withLock({ $0.connections[id]?.descriptor }) else { return }
        if let line = try? JSONEncoder().encode(AskpassReply(answer: answer)) {
            // Small enough to go at once, so the write can block.
            _ = fcntl(descriptor, F_SETFL, 0)
            _ = AskpassSocket.write(Array(line) + [UInt8(ascii: "\n")], to: descriptor)
        }
        end(id)
    }

    /// Closes a connection, and cancels its question if it's still waiting.
    private func end(_ id: UInt64) {
        guard let connection = state.withLock({ $0.connections.removeValue(forKey: id) }) else { return }
        connection.answering?.cancel()
        connection.source.cancel()
    }
}
