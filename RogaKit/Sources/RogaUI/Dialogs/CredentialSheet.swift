import Askpass
import SwiftUI

extension BranchModel {
    /// What the sheet says about a question from git or ssh. The terminal block
    /// shows the question exactly as it was asked.
    func dialog(for shown: CredentialPrompt) -> DialogContent {
        let prompt = shown.prompt
        let cancel = { [weak self] in self?.answerPrompt(nil); return () }
        let host = prompt.host ?? "the remote"
        let title: String
        let message: DialogText
        var note: DialogText?
        var answerTitle = "Continue"
        var answerOnReturn = true
        switch prompt.kind {
        case .username:
            title = "Sign in to \(host)"
            message = "Git needs a username and password for \(code: prompt.quoted ?? host)."
            note = Self.tokenNote(for: host)
            answerTitle = "Sign In"
        case .password:
            title = "Password for \(host)"
            message = if let user = prompt.user {
                "Git needs the password for \(code: user) on \(code: host)."
            } else {
                "Git needs a password for \(code: host)."
            }
            note = Self.tokenNote(for: host)
            answerTitle = "Sign In"
        case .passphrase:
            let key = prompt.quoted.map { ($0 as NSString).lastPathComponent } ?? "SSH key"
            title = "Unlock \(key)"
            message = "ssh needs the passphrase for \(code: prompt.quoted ?? "your key") to reach the remote."
            note = "To stop being asked, add the key to the SSH agent with \(code: "ssh-add --apple-use-keychain")."
            answerTitle = "Unlock"
        case .confirmation:
            title = "Trust \(host)?"
            message = "ssh hasn't connected to \(code: host) before. Check that the fingerprint below is one the host publishes before you trust it."
            answerTitle = "Trust and Connect"
            // Trusting a host takes a click, since Return could be a slip.
            answerOnReturn = false
        case .secret:
            title = "Git is asking for something"
            message = "A command Roga is running needs an answer, which goes to it and nowhere else."
        }
        if note == nil, prompt.kind != .confirmation {
            note = "Roga keeps nothing you type. Git gives it to your credential helper, if you have one, once it works."
        }
        return DialogContent(
            id: "credential",
            title: title,
            message: message,
            note: note,
            terminal: [.output(prompt.text.trimmingCharacters(in: .whitespacesAndNewlines))],
            buttons: [
                .cancel(cancel),
                .init(title: answerTitle, kind: .primary, isEnabled: shown.canAnswer, pressesWithReturn: answerOnReturn) { [weak self] in
                    self?.submitPrompt()
                },
            ],
            dismiss: cancel
        )
    }

    /// Hosts that take a token in place of an account's password.
    private static func tokenNote(for host: String) -> DialogText? {
        switch host {
        case "github.com": "GitHub takes a personal access token in place of your password."
        case "gitlab.com": "GitLab takes a personal access token in place of your password when you sign in with two-factor authentication."
        case "bitbucket.org": "Bitbucket takes an app password or an API token in place of your password."
        default: nil
        }
    }
}

/// Asks what git or ssh is asking for, in the window that ran the command. It
/// reads the question in its own body, so that a second one, such as a key's
/// passphrase after trusting its host, takes the place of the first.
struct CredentialSheet: View {
    let branch: BranchModel
    /// The question as it was asked, for while the sheet closes and it's gone.
    @State private var shown: BranchModel.CredentialPrompt
    @FocusState private var focused: Field?

    private enum Field {
        case username, secret
    }

    init(branch: BranchModel) {
        self.branch = branch
        _shown = State(initialValue: branch.credentialPrompt ?? .init(prompt: AskpassPrompt(text: "")))
    }

    private var current: BranchModel.CredentialPrompt {
        branch.credentialPrompt ?? shown
    }

    /// One of the typed fields. Setting it only writes.
    private func binding(_ field: WritableKeyPath<BranchModel.CredentialPrompt, String>) -> Binding<String> {
        Binding {
            current[keyPath: field]
        } set: { [branch] text in
            branch.credentialPrompt?[keyPath: field] = text
        }
    }

    var body: some View {
        DialogSheet(content: branch.dialog(for: current)) {
            switch current.prompt.kind {
            case .confirmation:
                EmptyView()
            case .username:
                VStack(spacing: 6) {
                    row("Username", text: binding(\.username), field: .username, hidesText: false)
                    row("Password", text: binding(\.secret), field: .secret, hidesText: true)
                }
            case .password:
                row("Password", text: binding(\.secret), field: .secret, hidesText: true)
            case .passphrase:
                row("Passphrase", text: binding(\.secret), field: .secret, hidesText: true)
            case .secret:
                row("Answer", text: binding(\.secret), field: .secret, hidesText: true)
            }
        }
        .onAppear { focus(current) }
        .onChange(of: branch.credentialPrompt) { old, new in
            guard let new else { return }
            shown = new
            if old?.id != new.id { focus(new) }
        }
    }

    private func focus(_ prompt: BranchModel.CredentialPrompt) {
        switch prompt.prompt.kind {
        case .confirmation: focused = nil
        case .username: focused = .username
        case .password, .passphrase, .secret: focused = .secret
        }
    }

    private func row(_ title: String, text: Binding<String>, field: Field, hidesText: Bool) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .fontWeight(.medium)
                .frame(width: 80, alignment: .leading)
            Group {
                if hidesText {
                    SecureField(title, text: text)
                } else {
                    TextField(title, text: text)
                        .autocorrectionDisabled()
                }
            }
            .labelsHidden()
            .textFieldStyle(.plain)
            .focused($focused, equals: field)
        }
        .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14))
        .background(DialogColors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if focused == field {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DialogColors.ink, lineWidth: 1.5)
            }
        }
    }
}
