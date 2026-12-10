import Foundation
import Testing
@testable import AgentHooks

/// Lines from OpenCode 2.5.1's `opencode api GET /api/event`, with their
/// folders shortened and the parts Roga doesn't read left out: a run that
/// answered OK, one that ran a command, one that asked a question, and one
/// whose request to read `.env` was refused.
private enum Recorded {
    static let session = "ses_da02def06ffetUKsOF1ckXxOsn"
    static let connected = #"data: {"id":"evt_25fd1cb5d0016uTtmxOde1O8Fa","type":"server.connected","data":{"stream":"7b60114a-aef8-4ff5-954d-16eb9f977a90"}}"#
    static let heartbeat = ": heartbeat"
    static let created = #"data: {"id":"evt_25fd2112100172cvuuhGNY0PAr","created":1796903932193,"type":"session.created","location":{"directory":"/Users/me/w"},"data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn","slug":"sunny-knight","version":"2.5.1","location":{"directory":"/Users/me/w"},"subpath":"","agent":"plan"}}"#
    static let archived = #"data: {"id":"evt_25fd2112600176DCJrwjqT3FDD","created":1796903932198,"type":"session.archived","data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn"}}"#
    static let started = #"data: {"id":"evt_25fd211eb001DLqkFV1G4iZb1D","created":1796903932395,"type":"session.execution.started","data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn"}}"#
    static let step = #"data: {"id":"evt_25fd21b14001VTjNjXGx1dN1gX","created":1796903934740,"type":"session.step.started","location":{"directory":"/Users/me/w"},"data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn","agent":"plan","model":{"id":"big-pickle","providerID":"opencode"}}}"#
    static let delta = #"data: {"id":"evt_25fd21b19001aaaaaaaaaaaaaa","created":1796903934745,"type":"session.text.delta","location":{"directory":"/Users/me/w"},"data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn","delta":"O"}}"#
    static let text = #"data: {"id":"evt_25fd21b1a002Rdtc781b12clh8","created":1796903934746,"type":"session.text.ended","location":{"directory":"/Users/me/w"},"data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn","ordinal":0,"text":"OK\n\nNothing else to do."}}"#
    static let succeeded = #"data: {"id":"evt_25fd21b1f001T0wpkxQL9sxeTC","created":1796903934751,"type":"session.execution.succeeded","data":{"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn"}}"#

    static let shell = "ses_da0212b1bffeY3dUVRGUKv0Vsu"
    static let shellStarted = #"data: {"id":"evt_25fdedf9f0012TMtInbY4K7Jyb","created":1796904771487,"type":"session.tool.input.started","location":{"directory":"/Users/me/w2"},"data":{"sessionID":"ses_da0212b1bffeY3dUVRGUKv0Vsu","id":"call_24d2bcc41ef34a27bd4abfca","name":"shell"}}"#
    static let shellCalled = #"data: {"id":"evt_25fdee07f001ucI8v1F1TOWwQh","created":1796904771711,"type":"session.tool.called","location":{"directory":"/Users/me/w2"},"data":{"sessionID":"ses_da0212b1bffeY3dUVRGUKv0Vsu","id":"call_24d2bcc41ef34a27bd4abfca","input":{"command":"echo roga-probe"},"executed":false}}"#
    static let shellSucceeded = #"data: {"id":"evt_25fdee08f001ucI8v1F1TOWwQi","created":1796904771811,"type":"session.tool.success","location":{"directory":"/Users/me/w2"},"data":{"sessionID":"ses_da0212b1bffeY3dUVRGUKv0Vsu","id":"call_24d2bcc41ef34a27bd4abfca","executed":true}}"#

    static let asker = "ses_da0210b7bffePc5GnAXNafNKUS"
    static let form = #"data: {"id":"evt_25fdefc99002uT34LNJMM7NtmK","created":1796904778905,"type":"form.created","location":{"directory":"/Users/me/w2"},"data":{"form":{"id":"frm_25fdefc99001krb7jyS3qHtx1U","sessionID":"ses_da0210b7bffePc5GnAXNafNKUS","title":"Questions","metadata":{"kind":"question"},"fields":[{"key":"q0","title":"Color preference"}]}}}"#
    static let formReplied = #"data: {"id":"evt_25fdefc9a002uT34LNJMM7NtmL","created":1796904790000,"type":"form.replied","location":{"directory":"/Users/me/w2"},"data":{"form":{"id":"frm_25fdefc99001krb7jyS3qHtx1U","sessionID":"ses_da0210b7bffePc5GnAXNafNKUS"}}}"#

    static let reader = "ses_da01ffdc1ffeUa35uIBxR0b6qQ"
    static let asked = #"data: {"id":"evt_25fe00d79002tx7BOIk1o0l1q6","created":1796904848761,"type":"permission.asked","location":{"directory":"/Users/me/w3"},"data":{"id":"per_25fe00d790010twePcZox0Xy4x","sessionID":"ses_da01ffdc1ffeUa35uIBxR0b6qQ","action":"read","resources":[".env"],"save":["*"]}}"#
    static let rejected = #"data: {"id":"evt_25fe00d7d001bQoJxuf8QBz0iK","created":1796904848765,"type":"permission.replied","location":{"directory":"/Users/me/w3"},"data":{"sessionID":"ses_da01ffdc1ffeUa35uIBxR0b6qQ","requestID":"per_25fe00d790010twePcZox0Xy4x","reply":"reject"}}"#
    static let allowed = #"data: {"id":"evt_25fe00d7d001bQoJxuf8QBz0iK","created":1796904848765,"type":"permission.replied","location":{"directory":"/Users/me/w3"},"data":{"sessionID":"ses_da01ffdc1ffeUa35uIBxR0b6qQ","requestID":"per_25fe00d790010twePcZox0Xy4x","reply":"once"}}"#
}

/// A line of an event that the recordings don't have, in the same shape.
private func line(_ type: String, created: Int = 1796905000000, location: String? = "/Users/me/w", _ data: String) -> String {
    let place = location.map { #","location":{"directory":"\#($0)"}"# } ?? ""
    return #"data: {"id":"evt_x","created":\#(created),"type":"\#(type)"\#(place),"data":\#(data)}"#
}

@Suite
struct OpenCodeEventsTests {
    @Test func aNewSessionStartsInItsFolder() throws {
        var events = OpenCodeEvents(serverPID: 9687, processStart: 1796903900)
        let start = try #require(events.events(fromLine: Recorded.created).first)
        #expect(start.host == .opencode)
        #expect(start.event == "SessionStart")
        #expect(start.session == Recorded.session)
        #expect(start.source == "startup")
        #expect(start.cwd == "/Users/me/w")
        #expect(start.pid == 9687)
        #expect(start.processStart == 1796903900)
        #expect(start.time == 1796903932.193)
    }

    @Test func aTurnWorksAndFinishesWithTheFirstLineOfItsReply() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: Recorded.created)
        let prompt = events.events(fromLine: Recorded.started)
        #expect(prompt.map(\.event) == ["UserPromptSubmit"])
        // The turn's events don't name the folder, so it's the session's.
        #expect(prompt.first?.cwd == "/Users/me/w")
        #expect(events.events(fromLine: Recorded.step).isEmpty)
        #expect(events.events(fromLine: Recorded.text).isEmpty)
        let stop = events.events(fromLine: Recorded.succeeded)
        #expect(stop.map(\.event) == ["Stop"])
        #expect(stop.first?.activity == "OK")
    }

    @Test func linesThatSayNothingRogaKeepsGiveNoEvents() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: Recorded.created)
        #expect(events.events(fromLine: Recorded.connected).isEmpty)
        #expect(events.events(fromLine: Recorded.heartbeat).isEmpty)
        #expect(events.events(fromLine: "").isEmpty)
        #expect(events.events(fromLine: Recorded.delta).isEmpty)
        #expect(events.events(fromLine: "data: {not json").isEmpty)
    }

    @Test func archivingASessionDoesntEndIt() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: Recorded.created)
        #expect(events.events(fromLine: Recorded.archived).isEmpty)
        #expect(events.folder(of: Recorded.session) == "/Users/me/w")
    }

    @Test func deletingASessionEndsIt() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: Recorded.created)
        let end = events.events(fromLine: line("session.deleted", #"{"sessionID":"\#(Recorded.session)"}"#))
        #expect(end.map(\.event) == ["SessionEnd"])
        #expect(end.first?.cwd == "/Users/me/w")
        #expect(events.folder(of: Recorded.session) == nil)
    }

    @Test func aToolSaysWhatItRunsByTheNameItStartedWith() {
        var events = OpenCodeEvents()
        #expect(events.events(fromLine: Recorded.shellStarted).isEmpty)
        let called = events.events(fromLine: Recorded.shellCalled)
        #expect(called.map(\.event) == ["PreToolUse"])
        #expect(called.first?.tool == "shell")
        #expect(called.first?.activity == "echo roga-probe")
        #expect(called.first?.cwd == "/Users/me/w2")
        let done = events.events(fromLine: Recorded.shellSucceeded)
        #expect(done.map(\.event) == ["PostToolUse"])
        #expect(done.first?.tool == "shell")
    }

    @Test func aCallWhoseToolItNeverHeardOfGivesNothing() {
        var events = OpenCodeEvents()
        #expect(events.events(fromLine: Recorded.shellCalled).isEmpty)
    }

    @Test func readingAFileSaysWhichFile() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: line("session.tool.input.started", #"{"sessionID":"s","id":"c","name":"read"}"#))
        let called = events.events(fromLine: line("session.tool.called", #"{"sessionID":"s","id":"c","input":{"filePath":"/Users/me/w/notes.txt"}}"#))
        #expect(called.first?.activity == "Reading notes.txt")
    }

    @Test func aQuestionWaitsUntilItsAnswered() {
        var events = OpenCodeEvents()
        let asked = events.events(fromLine: Recorded.form)
        #expect(asked.map(\.event) == ["PreToolUse"])
        #expect(asked.first?.tool == "question")
        #expect(asked.first?.session == Recorded.asker)
        #expect(asked.first.map(AgentSessions.asksAQuestion) == true)
        #expect(asked.first?.activity == "Asked a question")
        let answered = events.events(fromLine: Recorded.formReplied)
        #expect(answered.map(\.event) == ["PostToolUse"])
        #expect(answered.first?.tool == "question")
    }

    @Test func aPermissionRequestWaitsAndSaysWhatItsFor() {
        var events = OpenCodeEvents()
        let asked = events.events(fromLine: Recorded.asked)
        #expect(asked.map(\.event) == ["PermissionRequest"])
        #expect(asked.first?.tool == "read")
        #expect(asked.first?.activity == "Reading .env")
        #expect(asked.first?.cwd == "/Users/me/w3")
        let refused = events.events(fromLine: Recorded.rejected)
        #expect(refused.map(\.event) == ["PermissionDenied"])
    }

    @Test func anAllowedRequestGoesBackToWork() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: Recorded.asked)
        let allowed = events.events(fromLine: Recorded.allowed)
        #expect(allowed.map(\.event) == ["PreToolUse"])
        #expect(allowed.first?.activity == "Reading .env")
    }

    @Test func aCommandsPermissionSaysTheCommand() {
        // Only the program and its subcommand, as for any command.
        #expect(OpenCodeEvents.permissionLine(action: "shell", resource: "git push origin main") == "git push")
    }

    @Test func aSubagentsSessionIsItsParents() {
        var events = OpenCodeEvents()
        _ = events.events(fromLine: Recorded.created)
        let child = "ses_child"
        let start = events.events(fromLine: line("session.created", #"{"sessionID":"\#(child)","parentID":"\#(Recorded.session)"}"#))
        #expect(start.map(\.event) == ["SubagentStart"])
        #expect(start.first?.session == Recorded.session)
        #expect(start.first?.subagent == child)
        #expect(events.isSubagent(child))

        // Its turn starting says nothing more.
        #expect(events.events(fromLine: line("session.execution.started", location: nil, #"{"sessionID":"\#(child)"}"#)).isEmpty)

        _ = events.events(fromLine: line("session.tool.input.started", #"{"sessionID":"\#(child)","id":"c1","name":"read"}"#))
        let tool = events.events(fromLine: line("session.tool.called", #"{"sessionID":"\#(child)","id":"c1","input":{"filePath":"a.txt"}}"#))
        #expect(tool.first?.session == Recorded.session)
        #expect(tool.first?.subagent == child)

        // Its requests are the parent's, since that's where they're answered.
        let asked = events.events(fromLine: line("permission.asked", #"{"id":"per_1","sessionID":"\#(child)","action":"read","resources":[".env"]}"#))
        #expect(asked.first?.session == Recorded.session)
        #expect(asked.first?.subagent == nil)

        let stop = events.events(fromLine: line("session.execution.succeeded", location: nil, #"{"sessionID":"\#(child)"}"#))
        #expect(stop.map(\.event) == ["SubagentStop"])
        #expect(stop.first?.session == Recorded.session)

        // Its end isn't the parent's.
        #expect(events.events(fromLine: line("session.deleted", #"{"sessionID":"\#(child)"}"#)).isEmpty)
    }

    @Test func aFailedTurnSaysWhy() {
        var events = OpenCodeEvents()
        let failed = events.events(fromLine: line("session.execution.failed", location: nil, #"{"sessionID":"s","error":{"type":"provider.auth","message":"No key"}}"#))
        #expect(failed.map(\.event) == ["StopFailure"])
        #expect(failed.first?.error == "provider.auth")
    }

    @Test func anInterruptedTurnIsIdle() {
        var events = OpenCodeEvents()
        let stopped = events.events(fromLine: line("session.execution.interrupted", location: nil, #"{"sessionID":"s","reason":"user"}"#))
        #expect(stopped.map(\.event) == ["Interrupt"])
        #expect(stopped.first?.reason == "user")
    }

    @Test func aStepNamesTheFolderOfASessionThatStartedBeforeRogaHeardIt() {
        var events = OpenCodeEvents()
        let moved = events.events(fromLine: Recorded.step)
        #expect(moved.map(\.event) == ["CwdChanged"])
        #expect(moved.first?.cwd == "/Users/me/w")
        // Once it's known, a step says nothing.
        #expect(events.events(fromLine: Recorded.step).isEmpty)
    }

    @Test func rememberedSessionsKeepTheirFolderAndParent() {
        var events = OpenCodeEvents()
        events.remember(session: "child", folder: "/Users/me/w", parent: "parent")
        events.remember(session: "parent", folder: "/Users/me/w", parent: nil)
        let stop = events.events(fromLine: line("session.execution.succeeded", location: nil, #"{"sessionID":"child"}"#))
        #expect(stop.first?.event == "SubagentStop")
        #expect(stop.first?.cwd == "/Users/me/w")
    }

    @Test func aCallThatNeverEndsIsForgottenInTime() {
        var events = OpenCodeEvents()
        for index in 0...OpenCodeEvents.toolsKept {
            _ = events.events(fromLine: line("session.tool.input.started", #"{"sessionID":"s","id":"c\#(index)","name":"read"}"#))
        }
        #expect(events.events(fromLine: line("session.tool.called", #"{"sessionID":"s","id":"c0","input":{}}"#)).isEmpty)
        #expect(!events.events(fromLine: line("session.tool.called", #"{"sessionID":"s","id":"c1","input":{}}"#)).isEmpty)
    }

    // MARK: - What the server says when asked

    @Test func readsWhatTheServerSaysWhenAsked() {
        #expect(OpenCodeEvents.activeSessions(Array(#"{"data":{"ses_b":{"type":"running"},"ses_a":{"type":"running"},"ses_c":{"type":"idle"}}}"#.utf8)) == ["ses_a", "ses_b"])
        #expect(OpenCodeEvents.activeSessions(Array(#"{"data":{}}"#.utf8)).isEmpty)
        #expect(OpenCodeEvents.activeSessions(Array("not json".utf8)).isEmpty)

        let info = OpenCodeEvents.sessionInfo(Array(#"{"data":{"id":"ses_a","parentID":"ses_p","location":{"directory":"/Users/me/w"}}}"#.utf8))
        #expect(info?.folder == "/Users/me/w")
        #expect(info?.parent == "ses_p")

        let permissions = #"{"location":{"directory":"/Users/me/w"},"data":[{"id":"per_1","sessionID":"ses_a"},{"id":"per_2","sessionID":"ses_a"}]}"#
        #expect(OpenCodeEvents.waitingSessions(Array(permissions.utf8)) == ["ses_a"])
        let forms = #"{"location":{"directory":"/Users/me/w"},"data":[{"form":{"id":"frm_1","sessionID":"ses_b"}}]}"#
        #expect(OpenCodeEvents.waitingSessions(Array(forms.utf8)) == ["ses_b"])
        #expect(OpenCodeEvents.waitingSessions(Array(#"{"location":{"directory":"/Users/me"},"data":[]}"#.utf8)).isEmpty)

        #expect(OpenCodeEvents.serverPID(Array(#"{"version":"2.5.1","pid":9687,"hostname":"mac.lan"}"#.utf8)) == 9687)
    }
}
