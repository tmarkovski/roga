import Darwin
import Foundation

/// What the `roga` helper does when git or ssh runs it as their askpass program:
/// it passes the question to the copy of Roga that ran git, waits for someone
/// to answer it there, and prints the answer.
///
/// Roga sets `GIT_ASKPASS` and `SSH_ASKPASS` to the helper only for commands
/// someone asked for, along with the socket to reach it on and a token for the
/// one command (`AskpassListener.environment`). git asks only once every
/// credential helper has come up empty, so a credential that the Keychain, Git
/// Credential Manager or `gh` has never comes here.
public enum AskpassHelper {
    /// The socket of the copy of Roga that's waiting for the answer.
    public static let socketVariable = "ROGA_ASKPASS_SOCKET"
    /// Which command is asking, which tells Roga the window to ask in.
    public static let tokenVariable = "ROGA_ASKPASS_TOKEN"

    /// Whether git or ssh started the helper to ask something. They pass the
    /// question as the only argument, and agents' hooks pass several, starting
    /// with `hook`, so a hook that runs inside a command Roga started still
    /// reaches the hooks.
    public static func isAsked(
        arguments: [String] = CommandLine.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        environment[socketVariable] != nil && environment[tokenVariable] != nil
            && arguments.count == 2 && arguments[1] != "hook"
    }

    /// Asks, prints the answer and exits with status 0, or exits with status 1
    /// when nobody answered, which git reports as a question it couldn't ask.
    public static func main() -> Never {
        let environment = ProcessInfo.processInfo.environment
        let prompt = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
        guard let answer = ask(prompt, socket: environment[socketVariable] ?? "", token: environment[tokenVariable] ?? "") else {
            exit(1)
        }
        FileHandle.standardOutput.write(Data((answer + "\n").utf8))
        exit(0)
    }

    /// Sends the question and waits for the answer, for as long as someone
    /// takes to give it. It's nil when they cancelled, when Roga has stopped
    /// waiting for the command, or when Roga can't be reached.
    public static func ask(_ prompt: String, socket path: String, token: String) -> String? {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var on: Int32 = 1
        // A closed socket fails the write rather than ending the helper with SIGPIPE.
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        guard AskpassSocket.withAddress(of: path, { connect(descriptor, $0, $1) }) == 0,
              let request = try? JSONEncoder().encode(AskpassRequest(token: token, prompt: prompt)),
              AskpassSocket.write(Array(request) + [UInt8(ascii: "\n")], to: descriptor),
              let line = AskpassSocket.readLine(from: descriptor),
              let reply = try? JSONDecoder().decode(AskpassReply.self, from: Data(line))
        else { return nil }
        return reply.answer
    }
}

/// What the helper sends: one line of JSON.
struct AskpassRequest: Codable, Sendable {
    var token: String
    var prompt: String
}

/// What Roga sends back: one line of JSON, with no answer when the question
/// was cancelled.
struct AskpassReply: Codable, Sendable {
    var answer: String?
}

/// Reading and writing lines on the socket between the helper and Roga.
enum AskpassSocket {
    /// The longest line either side sends. A question is a line or two, and an
    /// answer is a password or a token.
    static let lineLimit = 64 * 1024

    /// The longest socket path in bytes. `sockaddr_un` holds 104 bytes,
    /// including the zero that ends the path.
    static let maximumPathLength = MemoryLayout.size(ofValue: sockaddr_un().sun_path) - 1

    /// Calls `body` with the socket address of `path`, or returns nil when the
    /// path is too long to fit in one.
    static func withAddress<Result>(of path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) -> Result? {
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count <= maximumPathLength, !bytes.contains(0) else { return nil }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: bytes)
            buffer[bytes.count] = 0
        }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// Writes all of `bytes` to a blocking socket, and says whether it could.
    static func write(_ bytes: [UInt8], to descriptor: Int32) -> Bool {
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { buffer in
                Darwin.write(descriptor, buffer.baseAddress! + written, bytes.count - written)
            }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            written += count
        }
        return true
    }

    /// Reads a blocking socket up to its first newline, or nil when it closes
    /// first or the line is too long.
    static func readLine(from descriptor: Int32) -> [UInt8]? {
        var line: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while line.count <= lineLimit {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return nil }
            if let end = buffer[..<count].firstIndex(of: UInt8(ascii: "\n")) {
                return line + buffer[..<end]
            }
            line += buffer[..<count]
        }
        return nil
    }
}
