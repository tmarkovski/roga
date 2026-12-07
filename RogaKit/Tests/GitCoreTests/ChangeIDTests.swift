import Testing
@testable import GitCore

/// Change IDs, as jj writes them into commits and makes them for commits git
/// made (decision 141). The expected IDs are what jj 0.48 printed for the same
/// commits in a scratch repository.
struct ChangeIDTests {
    @Test func makesTheIDJJGivesACommitGitMade() {
        let commit = ObjectID(hex: "f054d5db6f24f182ee94a49fcbdcb03f745941d8")!
        #expect(ChangeID.derived(from: commit)?.text == "yorxqpxlknzmwomwkqxuxqssvyrkxvkt")
    }

    @Test func hasNoDerivedIDForSHA256() {
        let commit = ObjectID(hex: String(repeating: "ab", count: 32))!
        #expect(ChangeID.derived(from: commit) == nil)
    }

    @Test func acceptsOnlyJJsLetters() {
        #expect(ChangeID("zzqvzmkvuqkvknuyyzqmronxyvltlkxx") != nil)
        #expect(ChangeID("") == nil)
        #expect(ChangeID("abc") == nil)
        #expect(ChangeID("zzqv zmkv") == nil)
    }

    @Test func readsTheChangeIDAndConflictJJRecorded() throws {
        let id = ObjectID(hex: "467dba5ec13c3a2f1b0c9d8e7f6a5b4c3d2e1f00")!
        let commit = try CommitParser.parse(Array("""
            tree 7e7f536f7fa436c8ccd4f197a1d3cb2972ef23c8
            parent a3609068c16162c9a2e421e3a49bf26375008b89
            author Ana Kovač <ana@example.com> 1796605269 -0500
            committer Ana Kovač <ana@example.com> 1796605270 -0500
            jj:conflict-labels ywntrvsp a3609068 "left" (rebase destination)
             svqqvtsm a36c2995 "base" (parents of rebased revision)
             txyxkurp ead70163 "right" (rebased revision)
            jj:trees 82a07b22faea5fbdcba8bd47ca92d7be2146098d 9c9c6fddc68d8116ba3036cba9683b0bed5de3e3 0ad3328670cb7a1f1311b875f9fb4538e583ce85
            change-id txyxkurpsoxsxqmomszpztxqoxnturrx

            right

            """.utf8), id: id)
        #expect(commit.recordedChangeID?.text == "txyxkurpsoxsxqmomszpztxqoxnturrx")
        #expect(commit.changeID?.text == "txyxkurpsoxsxqmomszpztxqoxnturrx")
        #expect(commit.isConflictedChange)
        #expect(commit.subject == "right")
    }

    @Test func aCommitGitMadeHasADerivedIDAndNoConflict() throws {
        let id = ObjectID(hex: "f054d5db6f24f182ee94a49fcbdcb03f745941d8")!
        let commit = try CommitParser.parse(Array("""
            tree 4b825dc642cb6eb9a060e54bf8d69288fbee4904
            author Ana Kovač <ana@example.com> 1796604545 -0500
            committer Ana Kovač <ana@example.com> 1796604545 -0500

            init

            """.utf8), id: id)
        #expect(commit.recordedChangeID == nil)
        #expect(commit.changeID?.text == "yorxqpxlknzmwomwkqxuxqssvyrkxvkt")
        #expect(!commit.isConflictedChange)
    }
}
