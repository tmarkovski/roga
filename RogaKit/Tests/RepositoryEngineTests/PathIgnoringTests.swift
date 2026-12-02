import Foundation
import GitCore
import GitRunner
import TestSupport
import Testing
@testable import RepositoryEngine

/// Ignoring a path from the uncommitted files, and taking its tracked files out
/// of the index, against real git (decision 131).
@Suite(.timeLimit(.minutes(1)))
struct PathIgnoringTests {
    struct Work {
        var session: RepositorySession
        var path: String

        func read(_ file: String) throws -> String {
            try String(contentsOfFile: path + "/" + file, encoding: .utf8)
        }

        func write(_ text: String, to file: String) throws {
            let url = URL(filePath: path + "/" + file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }

        func exists(_ file: String) -> Bool {
            FileManager.default.fileExists(atPath: path + "/" + file)
        }

        /// What git says is uncommitted, one short line per file.
        func short() async throws -> [String] {
            try await runGit("status", "--short", "--untracked-files=all", in: path)
                .split(separator: "\n").map(String.init)
        }

        func prepare(_ path: String, isFolder: Bool = false) async throws -> PathIgnoring {
            try await session.prepareToIgnore(path, isFolder: isFolder, in: self.path)
        }

        /// Ignores a path with the rule that reaches as far as `reach`.
        func ignore(
            _ path: String,
            isFolder: Bool = false,
            reach: PathIgnoring.Pattern.Reach = .only,
            writingTo destination: PathIgnoring.Destination = .gitignore
        ) async throws {
            let ignoring = try await prepare(path, isFolder: isFolder)
            let pattern = ignoring.patterns.first { $0.reach == reach }
            try await session.ignore(ignoring, with: pattern, writingTo: destination, in: self.path)
        }
    }

    func work(files: [String: String] = ["a.txt": "a\n", "src/b.txt": "b\n"]) async throws -> Work {
        let path = try makeTemporaryFolder() + "/repository"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", "--initial-branch=main", in: path)
        try await runGit("config", "user.name", "Ana", in: path)
        try await runGit("config", "user.email", "ana@example.com", in: path)
        let work = Work(session: try await openSession(path), path: path)
        for (file, text) in files { try work.write(text, to: file) }
        if !files.isEmpty {
            try await runGit("add", "--all", in: path)
            try await runGit("commit", "--quiet", "--message=First", in: path)
        }
        return work
    }

    // MARK: Rules

    @Test func offersTheFileItsNameItsExtensionAndItsFolder() {
        let patterns = PathIgnoring.patterns(for: "logs/today/run.log", isFolder: false)
        #expect(patterns.map(\.rule) == ["/logs/today/run.log", "run.log", "*.log", "/logs/today/"])
        #expect(patterns.map(\.reach) == [.only, .anyNamed("run.log"), .anyEnding("log"), .everythingIn("logs/today")])
    }

    @Test func offersAFolderAndItsName() {
        #expect(PathIgnoring.patterns(for: "app/build", isFolder: true).map(\.rule) == ["/app/build/", "build/"])
    }

    @Test func aDotFileHasNoExtensionAndAFileAtTheTopNoFolder() {
        #expect(PathIgnoring.patterns(for: ".env", isFolder: false).map(\.rule) == ["/.env", ".env"])
        #expect(PathIgnoring.patterns(for: "Makefile", isFolder: false).map(\.rule) == ["/Makefile", "Makefile"])
    }

    @Test func escapesWhatGitWouldReadAsAWildcardACommentOrANegation() {
        #expect(PathIgnoring.patterns(for: "a[1]*?.txt", isFolder: false).first?.rule == #"/a\[1]\*\?.txt"#)
        #expect(PathIgnoring.patterns(for: "#notes", isFolder: false).map(\.rule) == ["/#notes", ##"\#notes"##])
        #expect(PathIgnoring.patterns(for: "!keep", isFolder: false).map(\.rule) == ["/!keep", #"\!keep"#])
        #expect(PathIgnoring.patterns(for: "back\\slash", isFolder: false).first?.rule == #"/back\\slash"#)
        #expect(PathIgnoring.patterns(for: "spaced  ", isFolder: false).map(\.rule) == [#"/spaced\ \ "#, #"spaced\ \ "#])
    }

    @Test func aNameWithALineBreakHasNoRule() async throws {
        #expect(PathIgnoring.patterns(for: "two\nlines", isFolder: false).isEmpty)
        let work = try await work()
        await #expect(throws: PathIgnoring.Refusal(reason: .lineBreak)) {
            try await work.prepare("two\nlines")
        }
    }

    /// Each rule ignores the file it was made for, as git reads it.
    @Test func gitReadsTheRulesAsTheNamesTheyWereMadeFrom() async throws {
        let names = ["a[1]*?.txt", "#notes", "!keep", "back\\slash", "spaced  ", "plain name.md"]
        for name in names {
            let work = try await work()
            try work.write("x\n", to: "deep/" + name)
            for reach in [PathIgnoring.Pattern.Reach.only, .anyNamed(name)] {
                let rule = try #require(PathIgnoring.patterns(for: "deep/" + name, isFolder: false).first { $0.reach == reach }).rule
                var check = GitCommand("check-ignore", "--no-index", "--quiet", "--stdin", "-z", in: work.path)
                check.successStatuses = [0, 1]
                try work.write(rule + "\n", to: ".gitignore")
                let result = try await TestGit.make().run(check, input: Array(("deep/" + name).utf8) + [0])
                #expect(result.status == 0, "\(rule) doesn't ignore \(name)")
            }
        }
    }

    // MARK: Untracked paths

    @Test func anUntrackedFileGetsARuleAndNothingElse() async throws {
        let work = try await work()
        try work.write("log\n", to: "src/run.log")
        let ignoring = try await work.prepare("src/run.log")
        #expect(ignoring.tracked.isEmpty)
        #expect(ignoring.untrackArguments == nil)
        #expect(ignoring.existingRule == nil)

        try await work.ignore("src/run.log")
        #expect(try work.read(".gitignore") == "/src/run.log\n")
        #expect(try await work.short() == ["?? .gitignore"])
        #expect(try work.read("src/run.log") == "log\n")
    }

    @Test func anUntrackedFolderGoesAsOne() async throws {
        let work = try await work()
        try work.write("x\n", to: "build/one.o")
        try work.write("y\n", to: "build/deep/two.o")
        try await work.ignore("build", isFolder: true)
        #expect(try work.read(".gitignore") == "/build/\n")
        #expect(try await work.short() == ["?? .gitignore"])
    }

    @Test func aRepositoryInsideTheWorktreeCanBeIgnored() async throws {
        let work = try await work()
        let nested = work.path + "/nested"
        try FileManager.default.createDirectory(atPath: nested, withIntermediateDirectories: true)
        try await runGit("init", "--quiet", in: nested)
        // git lists it as one untracked folder, ending with a slash.
        let ignoring = try await work.prepare("nested/", isFolder: true)
        #expect(ignoring.path == "nested")
        try await work.session.ignore(ignoring, with: ignoring.patterns.first, writingTo: .gitignore, in: work.path)
        #expect(try work.read(".gitignore") == "/nested/\n")
        #expect(try await work.short() == ["?? .gitignore"])
    }

    @Test func aRuleGoesOnALineOfItsOwnAfterWhatsThere() async throws {
        let work = try await work()
        try work.write("*.tmp", to: ".gitignore")
        try work.write("x\n", to: "notes.md")
        try await work.ignore("notes.md", reach: .anyNamed("notes.md"))
        #expect(try work.read(".gitignore") == "*.tmp\nnotes.md\n")
    }

    @Test func aRuleOnlyInThisCloneGoesInTheExcludeFile() async throws {
        let work = try await work()
        try work.write("x\n", to: "scratch.txt")
        try await work.ignore("scratch.txt", writingTo: .exclude)
        #expect(!work.exists(".gitignore"))
        #expect(try work.read(".git/info/exclude").hasSuffix("\n/scratch.txt\n"))
        #expect(try await work.short().isEmpty)
    }

    @Test func aLinkedWorktreesRuleOnlyInThisCloneGoesInTheSharedExcludeFile() async throws {
        let work = try await work()
        try await runGit("worktree", "add", "--quiet", "-b", "side", "../linked", in: work.path)
        let linked = URL(filePath: work.path).deletingLastPathComponent().appending(path: "linked").path
        try Data("x\n".utf8).write(to: URL(filePath: linked + "/scratch.txt"))
        let ignoring = try await work.session.prepareToIgnore("scratch.txt", isFolder: false, in: linked)
        try await work.session.ignore(ignoring, with: ignoring.patterns.first, writingTo: .exclude, in: linked)
        #expect(try work.read(".git/info/exclude").hasSuffix("\n/scratch.txt\n"))
        #expect(try await runGit("status", "--short", in: linked).isEmpty)
    }

    // MARK: Tracked paths

    @Test func aCommittedFileLeavesTheIndexWithTheRuleStaged() async throws {
        let work = try await work(files: ["a.txt": "a\n", ".env": "secret\n"])
        try work.write("other\n", to: ".env")
        let ignoring = try await work.prepare(".env")
        #expect(ignoring.tracked == [".env"])
        #expect(ignoring.committedCount == 1)
        #expect(ignoring.partlyStaged.isEmpty)
        #expect(ignoring.untrackArguments == ["rm", "--cached", "--", ".env"])
        #expect(ignoring.stagesRule(writingTo: .gitignore))
        #expect(!ignoring.stagesRule(writingTo: .exclude))

        try await work.ignore(".env")
        #expect(try await work.short() == ["D  .env", "A  .gitignore"])
        #expect(try work.read(".env") == "other\n")
        #expect(try work.read(".gitignore") == "/.env\n")
    }

    @Test func aGitignoreWithChangesOfItsOwnIsLeftForSomeoneToStage() async throws {
        let work = try await work(files: ["a.txt": "a\n", ".gitignore": "*.tmp\n"])
        try work.write("*.tmp\n*.bak\n", to: ".gitignore")
        let ignoring = try await work.prepare("a.txt")
        #expect(!ignoring.canStageGitignore)
        #expect(!ignoring.stagesRule(writingTo: .gitignore))

        try await work.ignore("a.txt")
        #expect(try await work.short() == [" M .gitignore", "D  a.txt"])
        #expect(try work.read(".gitignore") == "*.tmp\n*.bak\n/a.txt\n")
    }

    @Test func aGitignoreWithOnlyStagedChangesIsStagedWithTheRule() async throws {
        let work = try await work(files: ["a.txt": "a\n", ".gitignore": "*.tmp\n"])
        try work.write("*.tmp\n*.bak\n", to: ".gitignore")
        try await runGit("add", ".gitignore", in: work.path)
        try await work.ignore("a.txt")
        #expect(try await work.short() == ["M  .gitignore", "D  a.txt"])
    }

    @Test func aFolderOfTrackedFilesLeavesTheIndexTogether() async throws {
        let work = try await work(files: ["a.txt": "a\n", "vendor/one.js": "1\n", "vendor/lib/two.js": "2\n"])
        try work.write("new\n", to: "vendor/three.js")
        let ignoring = try await work.prepare("vendor", isFolder: true)
        #expect(ignoring.tracked == ["vendor/lib/two.js", "vendor/one.js"])
        #expect(ignoring.untrackArguments == ["rm", "--cached", "-r", "--", "vendor"])

        try await work.ignore("vendor", isFolder: true)
        #expect(try await work.short() == ["A  .gitignore", "D  vendor/lib/two.js", "D  vendor/one.js"])
        #expect(work.exists("vendor/three.js"))
    }

    @Test func aFileOnlyStagedSoFarJustLeavesTheIndex() async throws {
        let work = try await work()
        try work.write("new\n", to: "draft.md")
        try await runGit("add", "draft.md", in: work.path)
        let ignoring = try await work.prepare("draft.md")
        #expect(ignoring.committedCount == 0)
        #expect(!ignoring.stagesRule(writingTo: .gitignore))

        try await work.ignore("draft.md")
        #expect(try await work.short() == ["?? .gitignore"])
        #expect(work.exists("draft.md"))
    }

    @Test func aFileAddedWithIntentToAddIsNew() async throws {
        let work = try await work()
        try work.write("new\n", to: "planned.md")
        try await runGit("add", "--intent-to-add", "planned.md", in: work.path)
        let ignoring = try await work.prepare("planned.md")
        #expect(ignoring.committedCount == 0)
        #expect(ignoring.partlyStaged.isEmpty)
        try await work.ignore("planned.md")
        #expect(try await work.short() == ["?? .gitignore"])
    }

    @Test func aPartlyStagedFileLosesItsStagedVersionWithForce() async throws {
        let work = try await work()
        try work.write("staged\n", to: "a.txt")
        try await runGit("add", "a.txt", in: work.path)
        try work.write("on disk\n", to: "a.txt")
        let ignoring = try await work.prepare("a.txt")
        #expect(ignoring.partlyStaged == ["a.txt"])
        #expect(ignoring.losesStagedChanges)
        #expect(ignoring.untrackArguments == ["rm", "--cached", "--force", "--", "a.txt"])

        try await work.ignore("a.txt")
        #expect(try await work.short() == ["A  .gitignore", "D  a.txt"])
        #expect(try work.read("a.txt") == "on disk\n")
    }

    @Test func aFileStagedInFullIsNotPartlyStaged() async throws {
        let work = try await work()
        try work.write("staged\n", to: "a.txt")
        try await runGit("add", "a.txt", in: work.path)
        #expect(try await work.prepare("a.txt").partlyStaged.isEmpty)
    }

    @Test func aRuleThatAlreadyIgnoresATrackedFileIsSaidAndNotAddedAgain() async throws {
        let work = try await work(files: ["a.txt": "a\n", "build/out.o": "o\n"])
        try work.write("# Build output\nbuild/\n", to: ".gitignore")
        try await runGit("add", ".gitignore", in: work.path)
        try await runGit("commit", "--quiet", "--message=Ignore", in: work.path)
        try work.write("changed\n", to: "build/out.o")

        let ignoring = try await work.prepare("build/out.o")
        #expect(ignoring.existingRule == PathIgnoring.ExistingRule(source: ".gitignore", line: 2, pattern: "build/"))
        #expect(ignoring.patterns.isEmpty)
        #expect(!ignoring.stagesRule(writingTo: .gitignore))

        try await work.session.ignore(ignoring, with: nil, writingTo: .gitignore, in: work.path)
        #expect(try await work.short() == ["D  build/out.o"])
        #expect(try work.read(".gitignore") == "# Build output\nbuild/\n")
    }

    @Test func aRuleThatKeepsAPathIsNotOneThatIgnoresIt() async throws {
        let work = try await work(files: ["a.txt": "a\n", "logs/keep.log": "k\n"])
        try work.write("*.log\n!keep.log\n", to: ".gitignore")
        #expect(try await work.prepare("logs/keep.log").existingRule == nil)
    }

    // MARK: What can't be ignored from here

    @Test func aFolderWithASubmoduleInItIsRefused() async throws {
        let work = try await work()
        let head = try await runGit("rev-parse", "HEAD", in: work.path)
        try await runGit("update-index", "--add", "--cacheinfo", "160000,\(head),lib/module", in: work.path)
        await #expect(throws: PathIgnoring.Refusal(reason: .submodule("lib/module"))) {
            try await work.prepare("lib", isFolder: true)
        }
    }

    @Test func aConflictIsRefused() async throws {
        let work = try await work()
        let blob = try await runGit("hash-object", "-w", "a.txt", in: work.path)
        var command = GitCommand("update-index", "--index-info", in: work.path)
        command.successStatuses = [0]
        let entries = "0 \(String(repeating: "0", count: 40))\ta.txt\n"
            + (1...3).map { "100644 \(blob) \($0)\ta.txt\n" }.joined()
        _ = try await TestGit.make().run(command, input: Array(entries.utf8))
        await #expect(throws: PathIgnoring.Refusal(reason: .conflicted("a.txt"))) {
            try await work.prepare("a.txt")
        }
    }
}
