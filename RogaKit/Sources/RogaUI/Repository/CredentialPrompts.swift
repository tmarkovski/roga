import AppKit
import Askpass
import Foundation
import GitRunner

/// Lets git and ssh ask for a password, a token or an SSH key's passphrase in
/// the window that ran the command, rather than failing because nobody could
/// see a terminal (issue 187).
///
/// git asks only once every credential helper has come up empty, so whatever
/// the Keychain, Git Credential Manager or `gh` already has never comes here,
/// and when a push works, git gives what was typed to those helpers to keep.
/// Roga keeps nothing.
final class CredentialPrompts {
    /// The one every window uses. It's off when Roga isn't running from its
    /// bundle, as in the tests, since there's no helper to run then.
    static let shared = CredentialPrompts(helper: AgentProvider.bundledHelperPath)

    private let listener: AskpassListener?
    private let helper: String?
    private var terminationObserver: (any NSObjectProtocol)?

    init(helper: String?) {
        self.helper = helper
        listener = helper == nil ? nil : try? AskpassListener()
        if let listener {
            terminationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification, object: nil, queue: nil
            ) { _ in listener.stop() }
        }
    }

    /// Runs `work` so that whatever git or ssh asks while it runs goes to `ask`,
    /// until it ends, when anything still being asked is cancelled.
    func answering<Result>(
        with ask: @escaping AskpassListener.Answer,
        _ work: () async throws -> Result
    ) async throws -> Result {
        guard let listener, let helper else { return try await work() }
        let token = listener.register(ask)
        defer { listener.unregister(token) }
        return try await GitPrompts.$environment.withValue(listener.environment(token: token, helper: helper)) {
            try await work()
        }
    }
}

extension BranchModel {
    /// A question from git or ssh that's waiting for someone in this window,
    /// with what's been typed so far.
    struct CredentialPrompt: Equatable, Identifiable {
        let id = UUID()
        let prompt: AskpassPrompt
        var username = ""
        var secret = ""

        /// Whether the primary button can answer it yet.
        var canAnswer: Bool {
            switch prompt.kind {
            // git asks for the password next, so the sheet takes both at once.
            case .username: !username.isEmpty && !secret.isEmpty
            case .confirmation: true
            case .password, .passphrase, .secret: !secret.isEmpty
            }
        }
    }

    /// Asks someone in this window, and waits for them. A question for a
    /// password that comes straight after a username's, for the same host, is
    /// answered with what was typed beside the username, so that signing in
    /// takes one sheet.
    func ask(_ prompt: AskpassPrompt) async -> String? {
        if prompt.kind == .password, let held = heldPassword, held.host == prompt.host {
            heldPassword = nil
            return held.password
        }
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Only one command runs at a time, and it asks one question at a time.
                credentialReply?.resume(returning: nil)
                credentialReply = continuation
                credentialPrompt = CredentialPrompt(prompt: prompt)
            }
        } onCancel: {
            // The command ended, or git was stopped, while the question showed.
            Task { @MainActor [weak self] in self?.answerPrompt(nil, cancelledBySomeone: false) }
        }
    }

    /// Answers with what's been typed.
    func submitPrompt() {
        guard let shown = credentialPrompt, shown.canAnswer else { return }
        switch shown.prompt.kind {
        case .username:
            heldPassword = (shown.prompt.host, shown.secret)
            answerPrompt(shown.username)
        case .confirmation:
            answerPrompt("yes")
        case .password, .passphrase, .secret:
            answerPrompt(shown.secret)
        }
    }

    /// Answers, or cancels with nil, and closes the sheet.
    ///
    /// - Parameter cancelledBySomeone: Whether the person cancelled, so that the
    ///   refusal git then gives doesn't show as a failure they need to read.
    func answerPrompt(_ answer: String?, cancelledBySomeone: Bool = true) {
        guard let reply = credentialReply else { return }
        credentialReply = nil
        credentialPrompt = nil
        if answer == nil, cancelledBySomeone { promptWasCancelled = true }
        reply.resume(returning: answer)
    }
}
