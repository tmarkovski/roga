import Testing
@testable import GitCore

struct PushReportParserTests {
    static let commit = "8251625610ff077d06b077b09544d8b72bf412a3"

    /// What git 2.54 said about pushing the same commit to four branches at two URLs.
    @Test func readsEveryFlagOfEachBranch() {
        let output = """
            To ../r.git
            =\t\(Self.commit):refs/heads/there\t[up to date]
             \t\(Self.commit):refs/heads/rewound\t437051b..8251625
            *\t\(Self.commit):refs/heads/gone\t[new branch]
            !\t\(Self.commit):refs/heads/ahead\t[rejected] (fetch first)
            Done
            To ../m.git
            =\t\(Self.commit):refs/heads/gone\t[up to date]
            =\t\(Self.commit):refs/heads/there\t[up to date]
            Done

            """
        #expect(PushReportParser.parse(Array(output.utf8)) == [
            "refs/heads/there": [.upToDate],
            "refs/heads/rewound": [.fastForward],
            "refs/heads/gone": [.isNew, .upToDate],
            "refs/heads/ahead": [.rejected],
        ])
    }

    @Test func readsWhatADeletionSays() {
        let output = "To ../r.git\n-\t:refs/heads/fix\t[deleted]\n!\t(delete):refs/heads/other\t[rejected] (stale info)\nDone\n"
        #expect(PushReportParser.parse(Array(output.utf8)) == ["refs/heads/fix": [.deleted], "refs/heads/other": [.rejected]])
    }

    @Test func leavesOutWhatIsntAboutABranch() {
        #expect(PushReportParser.parse([]) == [:])
        #expect(PushReportParser.parse(Array("Checking the names\tof\tbranches\n?\ta:b\tc\n=\tno names\there\n".utf8)) == [:])
    }
}
