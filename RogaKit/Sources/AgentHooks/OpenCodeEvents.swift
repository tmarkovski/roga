import Foundation

/// Turns the events of OpenCode's server into the events that Roga's hooks
/// send for Claude Code and Codex, so that `AgentSessions` keeps OpenCode's
/// sessions by the same rules (decision 164).
///
/// OpenCode has no hooks a program can run: its plugins run inside its
/// server, the one that every OpenCode window and `opencode run` share. That
/// server sends every event of every session as server-sent events, which
/// Roga reads with `opencode api GET /api/event`, one line at a time. Each
/// line is read here, and like the hook helper, this keeps only what Roga
/// needs: the session, its folder, the tool, and a short line that says what
/// the agent is doing (decision 47). Prompts, replies, and tools' input and
/// output go no further.
///
/// | OpenCode's event | Becomes |
/// | --- | --- |
/// | `session.created` | `SessionStart`, or `SubagentStart` for its parent when it has one |
/// | `session.step.started` | `CwdChanged`, the first time it names a session's folder |
/// | `session.execution.started` | `UserPromptSubmit` |
/// | `session.tool.called` | `PreToolUse`, with the tool's name from `session.tool.input.started` |
/// | `session.tool.success`, `session.tool.failed` | `PostToolUse`, `PostToolUseFailure` |
/// | `permission.asked` | `PermissionRequest` |
/// | `permission.replied` | `PreToolUse` once allowed, `PermissionDenied` once refused |
/// | `form.created` | `PreToolUse` of `question`, which waits for an answer |
/// | `form.replied`, `form.cancelled` | `PostToolUse` of `question` |
/// | `session.execution.succeeded` | `Stop`, with the first line of the reply from `session.text.ended` |
/// | `session.execution.failed` | `StopFailure` |
/// | `session.execution.interrupted` | `Interrupt` |
/// | `session.deleted` | `SessionEnd` |
///
/// A session with a parent is a subagent the parent started, so its events
/// go to the parent with `subagent` set, and its end is the parent's
/// `SubagentStop`. Its permission requests and questions go to the parent
/// as the parent's own, since the person answers them there.
///
/// `session.archived` ends nothing: `opencode run --archived` archives a
/// session as it starts it, and the person can still use an archived one.
public struct OpenCodeEvents: Sendable {
    /// The server's process, which every event carries, so that the app ends
    /// OpenCode's sessions when the server exits.
    public var serverPID: Int32?
    /// When that process started, in seconds since 1970.
    public var processStart: Double?

    /// The folder of each session, from the first event that named it.
    private var folders: [String: String] = [:]
    /// The parent of each subagent's session.
    private var parents: [String: String] = [:]
    /// The tool of each call that has started and not ended, since only
    /// `session.tool.input.started` names it.
    private var tools: [String: String] = [:]
    private var toolOrder: [String] = []
    /// What each permission request asked for, by its ID, until it's
    /// answered.
    private var permissions: [String: (tool: String, line: String?)] = [:]
    /// The first line of each session's latest reply, until its turn ends.
    private var replies: [String: String] = [:]

    /// How many calls' tools to keep. A call whose end never came is
    /// forgotten once this many newer ones have started.
    static let toolsKept = 256

    public init(serverPID: Int32? = nil, processStart: Double? = nil) {
        self.serverPID = serverPID
        self.processStart = processStart
    }

    /// The events Roga's other agents would have sent for one line of the
    /// stream, usually one or none. Comments, such as `: heartbeat`, and the
    /// events nobody needs, such as every word of a reply as it's written,
    /// give none, and they're passed over before their JSON is read.
    public mutating func events(fromLine line: some StringProtocol) -> [HookEvent] {
        guard line.hasPrefix("data:") else { return [] }
        let body = line.dropFirst(5).drop { $0 == " " }
        guard let type = Self.envelopeType(of: body), Self.readTypes.contains(type),
              let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        else { return [] }
        return events(type: type, envelope: object)
    }

    /// The event types that say something Roga keeps.
    static let readTypes: Set<String> = [
        "session.created", "session.deleted",
        "session.execution.started", "session.execution.succeeded", "session.execution.failed", "session.execution.interrupted",
        "session.step.started",
        "session.tool.input.started", "session.tool.called", "session.tool.success", "session.tool.failed",
        "session.text.ended",
        "permission.asked", "permission.replied",
        "form.created", "form.replied", "form.cancelled",
    ]

    /// The event's type, which is the first `"type"` in the line, since the
    /// envelope's `id`, `created` and `type` come before its `data`.
    static func envelopeType(of body: some StringProtocol) -> String? {
        let key = "\"type\":\""
        guard let start = body.firstRange(of: key) else { return nil }
        let rest = body[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private mutating func events(type: String, envelope: [String: Any]) -> [HookEvent] {
        guard let data = envelope["data"] as? [String: Any] else { return [] }
        let time = (envelope["created"] as? Double).map { $0 / 1000 } ?? Date().timeIntervalSince1970
        let location = Self.directory(envelope["location"]) ?? Self.directory(data["location"])

        switch type {
        case "session.created":
            guard let id = data["sessionID"] as? String else { return [] }
            if let location { folders[id] = location }
            if let parent = data["parentID"] as? String, !parent.isEmpty {
                parents[id] = parent
                return [event("SubagentStart", session: parent, subagent: id, time: time)]
            }
            return [event("SessionStart", session: id, source: "startup", time: time)]

        case "session.deleted":
            guard let id = data["sessionID"] as? String else { return [] }
            defer { forget(id) }
            if parents[id] != nil { return [] }
            return [event("SessionEnd", session: id, time: time)]

        case "session.execution.started", "session.execution.succeeded", "session.execution.failed", "session.execution.interrupted":
            guard let id = data["sessionID"] as? String else { return [] }
            if let location { folders[id] = folders[id] ?? location }
            if let parent = parents[id] {
                return type == "session.execution.started" ? [] : [event("SubagentStop", session: parent, subagent: id, time: time)]
            }
            switch type {
            case "session.execution.started":
                replies[id] = nil
                return [event("UserPromptSubmit", session: id, time: time)]
            case "session.execution.succeeded":
                return [event("Stop", session: id, activity: replies.removeValue(forKey: id), time: time)]
            case "session.execution.failed":
                replies[id] = nil
                let error = data["error"] as? [String: Any]
                return [event("StopFailure", session: id, error: (error?["type"] ?? error?["name"]) as? String, time: time)]
            default:
                replies[id] = nil
                return [event("Interrupt", session: id, reason: data["reason"] as? String, time: time)]
            }

        case "session.step.started":
            // The turn's first event that names the folder, for a session
            // that started before Roga could hear it.
            guard let id = data["sessionID"] as? String, let location, folders[id] == nil else { return [] }
            folders[id] = location
            return parents[id] == nil ? [event("CwdChanged", session: id, time: time)] : []

        case "session.tool.input.started":
            if let call = data["id"] as? String, let name = data["name"] as? String {
                remember(tool: name, for: call)
            }
            return []

        case "session.tool.called", "session.tool.success", "session.tool.failed":
            guard let id = data["sessionID"] as? String, let call = data["id"] as? String, let tool = tools[call] else { return [] }
            if let location { folders[id] = folders[id] ?? location }
            let parent = parents[id]
            let session = parent ?? id
            switch type {
            case "session.tool.called":
                let input = HookHelper.ToolInput(data["input"] as? [String: Any] ?? [:])
                let line = HookHelper.Activity.line(host: .opencode, tool: tool, input: input)
                return [event("PreToolUse", session: session, tool: tool, subagent: parent == nil ? nil : id, activity: line, time: time)]
            default:
                forget(call: call)
                let name = type == "session.tool.success" ? "PostToolUse" : "PostToolUseFailure"
                return [event(name, session: session, tool: tool, subagent: parent == nil ? nil : id, time: time)]
            }

        case "session.text.ended":
            guard let id = data["sessionID"] as? String, parents[id] == nil, let text = data["text"] as? String else { return [] }
            replies[id] = HookHelper.Activity.firstLine(ofReply: String(text.prefix(HookHelper.Activity.replyLimit)))
            return []

        case "permission.asked":
            guard let id = data["sessionID"] as? String else { return [] }
            if let location { folders[id] = folders[id] ?? location }
            let action = data["action"] as? String ?? "permission"
            let resource = (data["resources"] as? [Any])?.compactMap { $0 as? String }.first
            let line = Self.permissionLine(action: action, resource: resource)
            if let request = data["id"] as? String {
                permissions[request] = (action, line)
                if permissions.count > Self.toolsKept, let any = permissions.keys.first { permissions[any] = nil }
            }
            return [event("PermissionRequest", session: parents[id] ?? id, tool: action, activity: line, time: time)]

        case "permission.replied":
            guard let id = data["sessionID"] as? String, let request = data["requestID"] as? String else { return [] }
            let asked = permissions.removeValue(forKey: request)
            let session = parents[id] ?? id
            if data["reply"] as? String == "reject" {
                return [event("PermissionDenied", session: session, tool: asked?.tool, time: time)]
            }
            return [event("PreToolUse", session: session, tool: asked?.tool ?? "permission", activity: asked?.line, time: time)]

        case "form.created":
            let form = data["form"] as? [String: Any] ?? data
            guard let id = form["sessionID"] as? String ?? data["sessionID"] as? String else { return [] }
            if let location { folders[id] = folders[id] ?? location }
            return [event("PreToolUse", session: parents[id] ?? id, tool: "question", activity: "Asked a question", time: time)]

        case "form.replied", "form.cancelled":
            let form = data["form"] as? [String: Any] ?? data
            guard let id = form["sessionID"] as? String ?? data["sessionID"] as? String else { return [] }
            return [event("PostToolUse", session: parents[id] ?? id, tool: "question", time: time)]

        default:
            return []
        }
    }

    /// The line for a permission request, as for the tool that asks: "git
    /// push" to run a command, or "Reading .env" to read a file OpenCode
    /// guards.
    static func permissionLine(action: String, resource: String?) -> String? {
        let input: HookHelper.ToolInput = switch action {
        case "shell", "bash": HookHelper.ToolInput(command: resource.map(HookHelper.ToolInput.Command.line))
        case "webfetch": HookHelper.ToolInput(url: resource)
        default: HookHelper.ToolInput(filePath: resource)
        }
        return HookHelper.Activity.line(host: .opencode, tool: action, input: input)
    }

    private func event(
        _ name: String,
        session: String,
        tool: String? = nil,
        source: String? = nil,
        reason: String? = nil,
        subagent: String? = nil,
        error: String? = nil,
        activity: String? = nil,
        time: Double
    ) -> HookEvent {
        HookEvent(
            host: .opencode,
            event: name,
            session: session,
            cwd: folders[session],
            pid: serverPID,
            processStart: serverPID == nil ? nil : processStart,
            tool: tool,
            source: source,
            reason: reason,
            subagent: subagent,
            error: error,
            activity: activity,
            time: time
        )
    }

    private mutating func remember(tool: String, for call: String) {
        if tools.updateValue(tool, forKey: call) == nil { toolOrder.append(call) }
        while toolOrder.count > Self.toolsKept {
            tools[toolOrder.removeFirst()] = nil
        }
    }

    private mutating func forget(call: String) {
        guard tools.removeValue(forKey: call) != nil else { return }
        toolOrder.removeAll { $0 == call }
    }

    private mutating func forget(_ session: String) {
        folders[session] = nil
        parents[session] = nil
        replies[session] = nil
    }

    /// Notes a session's folder and parent, as `GET /api/session/<id>` says
    /// them, for a session that started before Roga could hear it.
    public mutating func remember(session: String, folder: String?, parent: String?) {
        if let folder { folders[session] = folder }
        if let parent, !parent.isEmpty { parents[session] = parent }
    }

    /// The folder a session works in, once an event or `remember` named it.
    public func folder(of session: String) -> String? {
        folders[session]
    }

    /// Whether a session is a subagent's.
    public func isSubagent(_ session: String) -> Bool {
        parents[session] != nil
    }

    private static func directory(_ location: Any?) -> String? {
        ((location as? [String: Any])?["directory"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - What the server says when asked

    /// The sessions `GET /api/session/active` says are running, which answers
    /// `{"data":{"ses_…":{"type":"running"}}}`. Sessions it leaves out are idle.
    public static func activeSessions(_ bytes: [UInt8]) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
              let data = object["data"] as? [String: Any]
        else { return [] }
        return data.compactMap { id, value in
            ((value as? [String: Any])?["type"] as? String) == "running" ? id : nil
        }.sorted()
    }

    /// A session's folder and parent, from `GET /api/session/<id>`, which
    /// answers `{"data":{"id":"ses_…","parentID":…,"location":{"directory":"…"},…}}`.
    public static func sessionInfo(_ bytes: [UInt8]) -> (folder: String?, parent: String?)? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any],
              let data = object["data"] as? [String: Any]
        else { return nil }
        return (directory(data["location"]), data["parentID"] as? String)
    }

    /// The sessions with a request waiting for an answer, from
    /// `GET /api/permission/request` or `GET /api/form`, which answer
    /// `{"location":{…},"data":[…]}`, a list of requests that each name their
    /// `sessionID`, or their form's. Each lists only the requests of the
    /// folder it's asked in.
    public static func waitingSessions(_ bytes: [UInt8]) -> [String] {
        guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) else { return [] }
        let list: [Any] = if let array = object as? [Any] {
            array
        } else if let data = (object as? [String: Any])?["data"] {
            data as? [Any] ?? (data as? [String: Any]).map { Array($0.values) } ?? []
        } else {
            []
        }
        let sessions = list.compactMap { item -> String? in
            guard let item = item as? [String: Any] else { return nil }
            return item["sessionID"] as? String ?? (item["form"] as? [String: Any])?["sessionID"] as? String
        }
        return Array(Set(sessions)).sorted()
    }

    /// The server's process, from `GET /api/info`, which answers
    /// `{"version":"2.5.1","pid":9687,…}`.
    public static func serverPID(_ bytes: [UInt8]) -> Int32? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any] else { return nil }
        let info = object["data"] as? [String: Any] ?? object
        return (info["pid"] as? Int).map(Int32.init)
    }
}
