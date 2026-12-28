import Testing
@testable import GitCore

struct PushRefusalParserTests {
    /// What git 2.54 prints when it deletes some branches and can't delete others.
    @Test func readsWhoRefusedEachBranch() {
        let refusals = PushRefusalParser.parse("""
            remote: Protected        
            remote: error: hook declined to update refs/heads/fix(login)        
            To github.com:acme/app.git
             - [deleted]         done
             ! [remote rejected] fix(login) (hook declined)
             ! [rejected]        (delete) -> tm/moved (stale info)
             ! [remote rejected] (delete) (hook declined)
            error: failed to push some refs to 'github.com:acme/app.git'
            """)
        #expect(refusals == ["fix(login)": [.remote], "tm/moved": [.git], "(delete)": [.remote]])
    }

    @Test func readsWhatEachURLSaid() {
        let refusals = PushRefusalParser.parse("""
            To one.git
             ! [remote rejected] fix (hook declined)
             ! [rejected]        (delete) -> gone (stale info)
            error: failed to push some refs to 'one.git'
            To two.git
             ! [rejected]        (delete) -> fix (stale info)
             - [deleted]         gone
            error: failed to push some refs to 'two.git'
            """)
        #expect(refusals == ["fix": [.remote, .git], "gone": [.git]])
    }

    /// git doesn't know what became of the branch in any of these.
    @Test(arguments: [
        "",
        "fatal: the remote end hung up unexpectedly\n",
        "error: RPC failed; HTTP 504 curl 22 The requested URL returned error: 504\nEverything up-to-date\n",
        "To one.git\n ! [remote failure]  fix (remote failed to report status)\n",
        "remote:  ! [remote rejected] fix (hook declined)\n",
        " ! [remote rejected] \n",
    ]) func readsNoRefusalWithoutAnAnswer(output: String) {
        #expect(PushRefusalParser.parse(output).isEmpty)
    }
}
