import Testing
@testable import Askpass

/// The questions as git 2.54 and OpenSSH 10 ask them.
struct AskpassPromptTests {
    @Test func readsGitsQuestions() {
        let username = AskpassPrompt(text: "Username for 'https://git.example.test/team/repo.git': ")
        #expect(username.kind == .username)
        #expect(username.quoted == "https://git.example.test/team/repo.git")
        #expect(username.host == "git.example.test")

        let password = AskpassPrompt(text: "Password for 'https://tm@git.example.test/team/repo.git': ")
        #expect(password.kind == .password)
        #expect(password.host == "git.example.test")
        #expect(password.user == "tm")
    }

    @Test func readsSSHsQuestions() {
        let passphrase = AskpassPrompt(text: "Enter passphrase for key '/Users/tm/.ssh/id_ed25519': ")
        #expect(passphrase.kind == .passphrase)
        #expect(passphrase.quoted == "/Users/tm/.ssh/id_ed25519")
        // ssh-keygen quotes the file in double quotes.
        #expect(AskpassPrompt(text: #"Enter passphrase for "k": "#).quoted == "k")

        let password = AskpassPrompt(text: "tm@build.example.test's password: ")
        #expect(password.kind == .password)
        #expect(password.host == "build.example.test")
        #expect(password.user == "tm")

        let host = AskpassPrompt(text: """
            The authenticity of host '[127.0.0.1]:22999 ([127.0.0.1]:22999)' can't be established.
            ED25519 key fingerprint is: SHA256:cFVwI2WxLMmhcG9+LUX7EWlwf0N4THzMnxVUM2A0DPY
            This key is not known by any other names.
            Are you sure you want to continue connecting (yes/no/[fingerprint])? 
            """)
        #expect(host.kind == .confirmation)
        #expect(host.host == "[127.0.0.1]:22999")
    }

    @Test func treatsAnythingElseAsASecret() {
        let other = AskpassPrompt(text: "Verification code: ")
        #expect(other.kind == .secret)
        #expect(other.host == nil)
    }
}
