import GitRunner
import Testing
@testable import AgentEngine

/// Reading what Claude Code and Codex print, with the error texts they really
/// print where they're known.
@Suite(.timeLimit(.minutes(1)))
struct CommitMessageReplyTests {
    func result(_ output: String, errorOutput: String = "", status: Int32 = 0) -> ProgramResult {
        ProgramResult(status: .exited(status), output: Array(output.utf8), errorOutput: errorOutput, duration: .seconds(2))
    }

    func claudeJSON(result: String, isError: Bool, apiErrorStatus: String = "null") -> String {
        """
        {"type":"result","subtype":"success","is_error":\(isError),"api_error_status":\(apiErrorStatus),"duration_ms":2400,\
        "result":\(String(reflecting: result)),"session_id":"17a60621-58b1-4c6e-aa80-090b9ba78cdb"}
        """
    }

    func failure(_ result: ProgramResult, _ agent: AgentKind) -> CommitMessageError? {
        do {
            _ = try CommitMessageReply.message(from: result, agent: agent)
            return nil
        } catch {
            return error
        }
    }

    func message(of error: CommitMessageError?) -> String? {
        if case .agentFailed(_, let message, _) = error { return message }
        return nil
    }

    // MARK: Claude Code

    @Test func readsClaudeCodesResult() throws {
        let reply = result(claudeJSON(result: "Add the sidebar\n\nIt lists every worktree.", isError: false) + "\n")
        #expect(try CommitMessageReply.message(from: reply, agent: .claude) == "Add the sidebar\n\nIt lists every worktree.")
    }

    @Test func readsTheLastLineOfJSONAfterAWarning() throws {
        let reply = result("Warning: something about the terminal\n" + claudeJSON(result: "Add the sidebar", isError: false) + "\n")
        #expect(try CommitMessageReply.message(from: reply, agent: .claude) == "Add the sidebar")
    }

    @Test func saysClaudeCodeIsntSignedIn() {
        // What `claude -p --output-format json` printed on this Mac, with the
        // OAuth session expired: JSON on standard output, nothing on standard
        // error, and status 1.
        let real = """
            {"duration_api_ms":0,"stop_reason":"stop_sequence","session_id":"17a60621-58b1-4c6e-aa80-090b9ba78cdb",\
            "total_cost_usd":0,"modelUsage":{},"permission_denials":[],"terminal_reason":"api_error","safety_stops":0,\
            "is_error":true,"num_turns":1,"subtype":"success","api_error_status":null,\
            "result":"Failed to authenticate: OAuth session expired and could not be refreshed","type":"result",\
            "duration_ms":35,"uuid":"f392e596-b81c-41c6-8a05-7c9105b94d69","queued_turn_count":0,"result_index":0}
            """
        let error = failure(result(real + "\n", status: 1), .claude)
        #expect(error == .agentFailed(
            "Claude Code",
            message: "Claude Code isn't signed in. Run claude auth login in Terminal.",
            output: "Failed to authenticate: OAuth session expired and could not be refreshed"
        ))
        #expect(error?.description == "Claude Code isn't signed in. Run claude auth login in Terminal.")

        let notLoggedIn = failure(result(claudeJSON(result: "Not logged in · Please run /login", isError: true), status: 1), .claude)
        #expect(message(of: notLoggedIn) == "Claude Code isn't signed in. Run claude auth login in Terminal.")
    }

    @Test func saysClaudeCodeHasReachedALimit() {
        let limit = "Claude Code has reached a usage limit, so try again once it resets, or choose another model."
        for text in ["You've hit your limit · resets 3pm (Europe/Zagreb)", "Claude AI usage limit reached|1793929461", "API Error: 429 rate_limit_error"] {
            #expect(message(of: failure(result(claudeJSON(result: text, isError: true), status: 1), .claude)) == limit)
        }
        let byStatus = failure(result(claudeJSON(result: "API Error: overloaded", isError: true, apiErrorStatus: "429"), status: 1), .claude)
        #expect(message(of: byStatus) == limit)
    }

    @Test func passesOnClaudeCodesOwnFirstLine() {
        let error = failure(result(claudeJSON(result: "API Error: 500 Internal server error\nRequest ID: abc", isError: true), status: 1), .claude)
        #expect(message(of: error) == "API Error: 500 Internal server error")
        if case .agentFailed(_, _, let output) = error {
            #expect(output == "API Error: 500 Internal server error\nRequest ID: abc")
        }
    }

    @Test func requiresBothSuccessAndNoError() {
        // A failure's text must never land in the message box.
        #expect(failure(result(claudeJSON(result: "Add the sidebar", isError: false), status: 1), .claude) != nil)
        #expect(failure(result(claudeJSON(result: "Overloaded", isError: true), status: 0), .claude) != nil)
    }

    @Test func readsClaudeCodesStandardErrorWhenThereIsNoJSON() {
        let error = failure(result("", errorOutput: "error: unknown option '--safe-mode'\n", status: 1), .claude)
        #expect(error == .agentFailed("Claude Code", message: "error: unknown option '--safe-mode'", output: "error: unknown option '--safe-mode'"))

        let silent = failure(ProgramResult(status: .signaled(9), output: [], errorOutput: "", duration: .zero), .claude)
        #expect(message(of: silent) == "Claude Code stopped by signal 9 without saying why.")
    }

    @Test func refusesTextThatIsntJSON() {
        let error = failure(result("Add the sidebar\n"), .claude)
        #expect(message(of: error) == "Couldn't read Claude Code's reply: Add the sidebar.")
    }

    // MARK: Codex

    @Test func readsCodexsStandardOutput() throws {
        // Codex logs to standard error as it goes, even when it works.
        let stderr = """
            Reading additional input from stdin...
            2026-11-06T02:21:34.034010Z ERROR codex_models_manager::cache: failed to load models cache: unknown variant `max`
            tokens used
            1,234
            """
        let reply = result("Make the settings sidebar full height\n\nShow the page's title.\n", errorOutput: stderr)
        #expect(try CommitMessageReply.message(from: reply, agent: .codex) == "Make the settings sidebar full height\n\nShow the page's title.\n")
    }

    @Test func saysTheModelNeedsANewerCodex() {
        // What codex 0.137 printed for the account's model: the prompt echoed,
        // standard input included, then the same error twice.
        let line = """
            ERROR: {"type":"error","status":400,"error":{"type":"invalid_request_error","message":"The 'gpt-6-astra' model \
            requires a newer version of Codex. Please upgrade to the latest app or CLI and try again."}}
            """
        let stderr = """
            Reading additional input from stdin...
            OpenAI Codex v0.137.0
            --------
            user
            You write git commit messages.

            <stdin>
            diff --git a/a.txt b/a.txt
            </stdin>
            \(line)
            \(line)
            """
        let error = failure(result("", errorOutput: stderr, status: 1), .codex)
        #expect(error == .agentFailed(
            "Codex",
            message: "This model needs a newer version of Codex. Choose one on the Agents page.",
            output: line + "\n" + line
        ))
    }

    @Test func saysCodexIsntSignedIn() {
        let signedOut = "Codex isn't signed in. Run codex login in Terminal."
        let byStatus = #"ERROR: {"type":"error","status":401,"error":{"message":"Your access token could not be refreshed."}}"#
        #expect(message(of: failure(result("", errorOutput: byStatus, status: 1), .codex)) == signedOut)
        let plain = "ERROR: unexpected status 401 Unauthorized: Missing bearer or basic authentication in header"
        #expect(message(of: failure(result("", errorOutput: plain, status: 1), .codex)) == signedOut)
        #expect(message(of: failure(result("", errorOutput: "Not logged in\n", status: 1), .codex)) == signedOut)
    }

    @Test func saysCodexHasReachedALimit() {
        let limit = "Codex has reached a usage limit, so try again once it resets, or choose another model."
        let usage = #"ERROR: {"type":"error","status":429,"error":{"type":"usage_limit_reached","message":"You've hit your usage limit. Try again at 3:00 PM."}}"#
        #expect(message(of: failure(result("", errorOutput: usage, status: 1), .codex)) == limit)
        let plain = "ERROR: exceeded retry limit, last status: 429 Too Many Requests"
        #expect(message(of: failure(result("", errorOutput: plain, status: 1), .codex)) == limit)
    }

    @Test func passesOnCodexsOwnError() {
        let stderr = """
            user
            ERROR: this line came from the diff on standard input
            ERROR: {"type":"error","status":400,"error":{"message":"The model 'nope' does not exist."}}
            """
        #expect(message(of: failure(result("", errorOutput: stderr, status: 1), .codex)) == "The model 'nope' does not exist.")
        // A number in the text that only contains 401 isn't a sign-in problem.
        let other = "ERROR: Request 14012 failed"
        #expect(message(of: failure(result("", errorOutput: other, status: 1), .codex)) == "Request 14012 failed")
    }

    @Test func readsCodexsLastLineWhenThereIsNoError() {
        let stderr = "Reading additional input from stdin...\nError: unexpected argument '--frobnicate' found\n\n"
        let error = failure(result("", errorOutput: stderr, status: 2), .codex)
        #expect(error == .agentFailed(
            "Codex",
            message: "Error: unexpected argument '--frobnicate' found",
            output: "Reading additional input from stdin...\nError: unexpected argument '--frobnicate' found"
        ))
    }

    // MARK: OpenCode

    /// What `opencode run --format json` printed for a run that answered:
    /// a line for each part of the reply.
    func openCodeReply(_ text: String) -> String {
        let session = #""timestamp":1796903934740,"sessionID":"ses_da02def06ffetUKsOF1ckXxOsn""#
        return """
            {"type":"step_start",\(session),"part":{"id":"prt_1","type":"step-start"}}
            {"type":"text",\(session),"part":{"id":"prt_2","type":"text","text":\(String(reflecting: text))}}
            {"type":"step_finish",\(session),"part":{"id":"prt_3","type":"step-finish","reason":"stop","cost":0}}

            """
    }

    func openCodeError(type: String, message: String) -> String {
        #"{"type":"error","timestamp":1796904004583,"sessionID":"ses_da02cd627ffelXNH4RSKmz6y9w","error":{"type":"\#(type)","message":"\#(message)"}}"# + "\n"
    }

    @Test func readsOpenCodesReply() throws {
        let reply = result(openCodeReply("Add the sidebar\n\nIt lists every worktree."))
        #expect(try CommitMessageReply.message(from: reply, agent: .opencode) == "Add the sidebar\n\nIt lists every worktree.")
    }

    @Test func passesOnOpenCodesOwnError() {
        let error = failure(result(openCodeError(type: "provider.no-route", message: "Model unavailable: nosuch/model"), status: 1), .opencode)
        #expect(error == .agentFailed("OpenCode", message: "Model unavailable: nosuch/model", output: "Model unavailable: nosuch/model"))
    }

    @Test func saysOpenCodeHasReachedALimit() {
        // What OpenCode printed once its free models' limit was reached.
        let free = "Free usage limit reached. Connect a provider or subscribe to OpenCode Go to keep going, or switch models."
        #expect(message(of: failure(result(openCodeError(type: "provider.free-limit", message: free), status: 1), .opencode))
            == "OpenCode has reached a usage limit, so try again once it resets, or choose another model.")
    }

    @Test func saysOpenCodeIsntSignedIn() {
        let signedOut = "OpenCode isn't signed in. Run opencode auth login in Terminal."
        #expect(message(of: failure(result(openCodeError(type: "provider.auth", message: "The provider refused the key."), status: 1), .opencode)) == signedOut)
        #expect(message(of: failure(result(openCodeError(type: "unknown", message: "401 Unauthorized"), status: 1), .opencode)) == signedOut)
    }

    @Test func saysWhenOpenCodeRepliedWithNothing() {
        let error = failure(result(#"{"type":"step_start","part":{"type":"step-start"}}"# + "\n"), .opencode)
        #expect(message(of: error) == "OpenCode replied without a message.")
    }

    // MARK: Custom agents

    @Test func takesWhatACustomAgentPrinted() throws {
        let agent = CommitMessageAgent(name: "Ollama", command: "ollama run qwen2.5-coder:7b")
        #expect(try CommitMessageReply.message(from: result("Add the sidebar\n"), for: agent) == "Add the sidebar\n")
    }

    @Test func saysWhatACustomAgentPrintedWhenItFails() {
        let agent = CommitMessageAgent(name: "Ollama", command: "ollama run qwen2.5-coder:7b")
        let said = result("", errorOutput: "Error: model 'qwen2.5-coder:7b' not found\n", status: 1)
        #expect(throws: CommitMessageError.agentFailed(
            "Ollama",
            message: "Error: model 'qwen2.5-coder:7b' not found",
            output: "Error: model 'qwen2.5-coder:7b' not found"
        )) {
            try CommitMessageReply.message(from: said, for: agent)
        }
        let silent = result("", status: 3)
        #expect(throws: CommitMessageError.agentFailed("Ollama", message: "Ollama \(ExitStatus.exited(3)) without saying why.", output: "")) {
            try CommitMessageReply.message(from: silent, for: agent)
        }
    }

    // MARK: Errors

    @Test func describesEachError() {
        #expect(CommitMessageError.empty("Codex").description == "Codex replied without a message.")
        let command = ProgramCommand("/bin/claude", ["-p"])
        let timedOut = ProgramError.timedOut(command, .seconds(60), errorOutput: "partway\n")
        #expect(CommitMessageError.program(timedOut).description == timedOut.description)
        #expect(CommitMessageError.program(timedOut).output == "partway\n")
        #expect(CommitMessageError.agentFailed("Claude Code", message: "Sign in.", output: "").output == nil)
        #expect(CommitMessageError.agentFailed("Claude Code", message: "Sign in.", output: "details").output == "details")
    }
}
