import Testing
@testable import GitCore

/// Finding the conflicts in a file and writing what resolves them (decision 60).
struct ConflictedFileTests {
    func parse(_ text: String) -> ConflictedFile {
        ConflictedFile.parse(Array(text.utf8))
    }

    func text(_ bytes: some Collection<UInt8>) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    let merge = """
        a
        <<<<<<< HEAD
        ours
        =======
        theirs one
        theirs two
        >>>>>>> origin/main
        b

        """

    @Test func findsAConflictsSidesAndLabels() {
        let file = parse(merge)
        #expect(file.conflicts.count == 1)
        let conflict = file.conflicts[0]
        #expect(text(file.bytes[conflict.ours]) == "ours\n")
        #expect(text(file.bytes[conflict.theirs]) == "theirs one\ntheirs two\n")
        #expect(conflict.base == nil)
        #expect(conflict.oursLabel == "HEAD")
        #expect(conflict.theirsLabel == "origin/main")
        #expect(conflict.line == 2)
        #expect(text(file.bytes[conflict.range]).hasPrefix("<<<<<<< HEAD\n"))
        #expect(text(file.bytes[conflict.range]).hasSuffix(">>>>>>> origin/main\n"))
    }

    @Test func findsWhatBothStartedFromInDiff3Style() {
        let file = parse("<<<<<<< HEAD\nours\n||||||| 18f3a41\nbase\n=======\ntheirs\n>>>>>>> a17f9d3 (Add a retry button)\n")
        let conflict = file.conflicts[0]
        #expect(text(file.bytes[conflict.ours]) == "ours\n")
        #expect(conflict.base.map { text(file.bytes[$0]) } == "base\n")
        #expect(conflict.baseLabel == "18f3a41")
        #expect(text(file.bytes[conflict.theirs]) == "theirs\n")
        #expect(conflict.theirsLabel == "a17f9d3 (Add a retry button)")
    }

    @Test func aSideCanBeEmpty() {
        let file = parse("<<<<<<< HEAD\nkept\n=======\n>>>>>>> parent of 86b3386 (Show the error)\n")
        let conflict = file.conflicts[0]
        #expect(text(file.bytes[conflict.ours]) == "kept\n")
        #expect(conflict.theirs.isEmpty)
        #expect(conflict.theirsLabel == "parent of 86b3386 (Show the error)")
    }

    @Test func findsSeveralConflicts() {
        let file = parse(merge + merge)
        #expect(file.conflicts.count == 2)
        #expect(file.conflicts[1].line == 10)
    }

    @Test func keepsCarriageReturnsOutOfLabels() {
        let file = parse("<<<<<<< HEAD\r\nours\r\n=======\r\ntheirs\r\n>>>>>>> feature\r\n")
        let conflict = file.conflicts[0]
        #expect(conflict.oursLabel == "HEAD")
        #expect(conflict.theirsLabel == "feature")
        #expect(text(file.bytes[conflict.ours]) == "ours\r\n")
    }

    @Test func readsAConflictAtTheEndWithoutANewline() {
        let file = parse("<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> feature")
        #expect(file.conflicts.count == 1)
        #expect(file.conflicts[0].range == 0..<file.bytes.count)
    }

    @Test func takesMarkersOfAnotherSize() {
        let file = parse("<<<<<<<< HEAD\nours\n=======\nstill ours? no, theirs\n========\ntheirs\n>>>>>>>> feature\n")
        #expect(file.conflicts.count == 1)
        #expect(text(file.bytes[file.conflicts[0].ours]) == "ours\n=======\nstill ours? no, theirs\n")
        #expect(text(file.bytes[file.conflicts[0].theirs]) == "theirs\n")
    }

    @Test func leavesStrayMarkersAsText() {
        #expect(parse("Title\n=======\n\n>>>>>>> quoted\n").conflicts.isEmpty)
        #expect(parse("<<<<<<< HEAD\nnever closed\n=======\n").conflicts.isEmpty)
        #expect(parse("<<<<<<<HEAD\nours\n=======\ntheirs\n>>>>>>> x\n").conflicts.isEmpty)
    }

    @Test func startsAgainAtAMarkerInsideAConflict() {
        let file = parse("<<<<<<< HEAD\nstray\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> x\n")
        #expect(file.conflicts.count == 1)
        #expect(file.conflicts[0].line == 3)
    }

    @Test func resolvesEachConflictItsOwnWay() {
        let file = parse(merge + merge + merge)
        let resolved = file.resolving([0: .ours, 1: .both, 2: .lines(file.lines(typed: "mine"))])
        #expect(text(resolved) == "a\nours\nb\na\nours\ntheirs one\ntheirs two\nb\na\nmine\nb\n")
        #expect(text(file.resolving([1: .theirs])) == merge + "a\ntheirs one\ntheirs two\nb\n" + merge)
        #expect(file.resolving([:]) == file.bytes)
    }

    @Test func bothSidesGoInEitherOrder() {
        let file = parse(merge)
        #expect(text(file.resolving([0: .both])) == "a\nours\ntheirs one\ntheirs two\nb\n")
        #expect(text(file.resolving([0: .bothTheirsFirst])) == "a\ntheirs one\ntheirs two\nours\nb\n")
    }

    @Test func findsWhatEachConflictStartedFrom() {
        // git keeps lines both sides have inside a conflict when it writes what
        // they started from, and it joins two conflicts that are close together.
        let file = parse("<<<<<<< A\nours 1\n=======\ntheirs 1\n>>>>>>> B\nsame\n<<<<<<< A\nours 2\r\n=======\n>>>>>>> B\nrest\n<<<<<<< A\nx\n=======\ny\n>>>>>>> B\n")
        let merge = parse("<<<<<<< A\nours 1\nsame\nours 2\n||||||| base\nold 1\nsame\nold 2\n=======\ntheirs 1\nsame\n>>>>>>> B\nrest\n<<<<<<< A\nx\n||||||| base\nz\n=======\ny\n>>>>>>> B\n")
        let bases = file.bases(from: merge).mapValues { String(decoding: $0, as: UTF8.self) }
        #expect(bases == [0: "old 1\nsame\nold 2\n", 1: "old 1\nsame\nold 2\n", 2: "z\n"])
        // One that isn't in the merge any more has none.
        #expect(parse("<<<<<<< A\nedited\n=======\ny\n>>>>>>> B\n").bases(from: merge).isEmpty)
        // A file that says it itself needs no merge.
        #expect(merge.bases(from: nil)[1] == Array("z\n".utf8))
        #expect(file.bases(from: nil).isEmpty)
    }

    @Test func linesTypedEndWithANewline() {
        let file = parse(merge)
        #expect(file.lines(typed: "one\ntwo") == Array("one\ntwo\n".utf8))
        #expect(file.lines(typed: "one\n") == Array("one\n".utf8))
        #expect(file.lines(typed: "").isEmpty)
    }

    @Test func linesTypedEndAsTheFilesOwnDo() {
        let windows = parse(merge.replacing("\n", with: "\r\n"))
        #expect(windows.hasWindowsLineEndings)
        #expect(windows.lines(typed: "one\n\ntwo") == Array("one\r\n\r\ntwo\r\n".utf8))
        // Ones that end that way already stay as they are.
        #expect(windows.lines(typed: "one\r\ntwo\n") == Array("one\r\ntwo\r\n".utf8))
        #expect(windows.lines(typed: "").isEmpty)
        // One line of a file that ends the other way doesn't decide for the rest.
        let mixed = parse("first\r\n" + merge)
        #expect(!mixed.hasWindowsLineEndings)
        #expect(mixed.lines(typed: "one\ntwo") == Array("one\ntwo\n".utf8))
        #expect(!parse("").hasWindowsLineEndings)
    }
}
