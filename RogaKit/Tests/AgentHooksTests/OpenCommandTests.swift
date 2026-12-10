import Foundation
import Testing
@testable import AgentHooks

/// `roga`, `roga <path>` and `roga --standalone <path>` typed in a terminal
/// (decision 169), with LaunchServices replaced by a closure that records
/// what it was asked to open.
struct OpenCommandTests {
    /// A folder with a fake Roga.app holding the helper, and a repository
    /// with a subfolder and a file.
    struct Layout {
        let root: String
        let app: String
        let helper: String
        let repository: String

        init() throws {
            root = (try makeTemporaryFolder().path(percentEncoded: false) as NSString).standardizingPath
            app = root + "/Roga.app"
            helper = app + "/Contents/Helpers/roga"
            repository = root + "/project"
            let files = FileManager.default
            try files.createDirectory(atPath: app + "/Contents/Helpers", withIntermediateDirectories: true)
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "sh.roga.test.open"], format: .xml, options: 0)
            files.createFile(atPath: app + "/Contents/Info.plist", contents: info)
            files.createFile(atPath: helper, contents: Data())
            try OpenCommandTests.makeGitDirectory(repository + "/.git")
            try files.createDirectory(atPath: repository + "/Sources/App", withIntermediateDirectories: true)
            files.createFile(atPath: repository + "/Sources/App/main.swift", contents: Data())
        }
    }

    /// What git looks for in a git directory: `HEAD`, `objects` and `refs`.
    static func makeGitDirectory(_ folder: String) throws {
        let files = FileManager.default
        try files.createDirectory(atPath: folder + "/objects", withIntermediateDirectories: true)
        try files.createDirectory(atPath: folder + "/refs", withIntermediateDirectories: true)
        files.createFile(atPath: folder + "/HEAD", contents: Data("ref: refs/heads/main\n".utf8))
    }

    /// Runs the command and returns what it did and what it asked to open.
    func run(_ arguments: [String], in folder: String, layout: Layout, status: OSStatus = 0) -> (OpenCommand.Outcome, [String]) {
        var opened: [String] = []
        let outcome = OpenCommand.run(arguments: arguments, currentFolder: folder, executable: layout.helper) { folder, app, standalone in
            opened.append("\(folder) with \(app)\(standalone ? ", standalone" : "")")
            return status
        }
        return (outcome, opened)
    }

    // MARK: - Which mode

    @Test func opensWhenTypedWithNothingAPathOrItsOptions() {
        #expect(OpenCommand.isAsked(arguments: ["roga"]))
        #expect(OpenCommand.isAsked(arguments: ["roga", "."]))
        #expect(OpenCommand.isAsked(arguments: ["roga", "-s", "../api"]))
        #expect(OpenCommand.isAsked(arguments: ["roga", "--help"]))
    }

    @Test func leavesHooksTheWorktreeHookAndVersionAlone() {
        #expect(!OpenCommand.isAsked(arguments: ["roga", "hook", "--host", "claude", "--event", "Stop"]))
        #expect(!OpenCommand.isAsked(arguments: ["roga", "hook"]))
        #expect(!OpenCommand.isAsked(arguments: ["roga", "worktree", "create"]))
        #expect(!OpenCommand.isAsked(arguments: ["roga", "--version"]))
    }

    // MARK: - Arguments

    @Test func readsAPathAndTheStandaloneOptionInAnyOrder() throws {
        #expect(try OpenCommand.Request.parse([]).get() == .init())
        #expect(try OpenCommand.Request.parse(["."]).get() == .init(path: "."))
        #expect(try OpenCommand.Request.parse(["-s", "api"]).get() == .init(path: "api", standalone: true))
        #expect(try OpenCommand.Request.parse(["api", "--standalone"]).get() == .init(path: "api", standalone: true))
        #expect(try OpenCommand.Request.parse(["-h"]).get() == .init(asksForHelp: true))
        #expect(try OpenCommand.Request.parse(["--help", "api"]).get() == .init(path: "api", asksForHelp: true))
    }

    @Test func takesWhatFollowsADoubleDashAsThePath() throws {
        #expect(try OpenCommand.Request.parse(["--", "-s"]).get() == .init(path: "-s"))
        #expect(try OpenCommand.Request.parse(["-"]).get() == .init(path: "-"))
    }

    @Test func refusesUnknownOptionsAndASecondPath() {
        #expect(throws: OpenCommand.Request.Problem.self) { try OpenCommand.Request.parse(["--new-window"]).get() }
        #expect(throws: OpenCommand.Request.Problem.self) { try OpenCommand.Request.parse(["api", "web"]).get() }
    }

    // MARK: - Finding the repository

    @Test func findsTheFolderAPathStandsFor() throws {
        let layout = try Layout()
        #expect(OpenCommand.folder(for: ".", in: layout.repository) == layout.repository)
        #expect(OpenCommand.folder(for: "Sources/../Sources/App/", in: layout.repository) == layout.repository + "/Sources/App")
        #expect(OpenCommand.folder(for: "Sources/App/main.swift", in: layout.repository) == layout.repository + "/Sources/App")
        #expect(OpenCommand.folder(for: layout.repository, in: "/") == layout.repository)
        #expect(OpenCommand.folder(for: "missing", in: layout.repository) == nil)
    }

    @Test func findsARepositoryAboveTheFolder() throws {
        let layout = try Layout()
        #expect(OpenCommand.isInRepository(layout.repository))
        #expect(OpenCommand.isInRepository(layout.repository + "/Sources/App"))
        #expect(!OpenCommand.isInRepository(layout.root))
    }

    @Test func findsALinkedWorktreeByItsGitFile() throws {
        let layout = try Layout()
        let files = FileManager.default
        let gitDirectory = layout.repository + "/.git/worktrees/feature"
        try files.createDirectory(atPath: gitDirectory, withIntermediateDirectories: true)
        files.createFile(atPath: gitDirectory + "/HEAD", contents: Data("ref: refs/heads/feature\n".utf8))
        files.createFile(atPath: gitDirectory + "/commondir", contents: Data("../..\n".utf8))
        let worktree = layout.root + "/feature"
        try files.createDirectory(atPath: worktree + "/Sources", withIntermediateDirectories: true)
        files.createFile(atPath: worktree + "/.git", contents: Data("gitdir: \(gitDirectory)\n".utf8))
        #expect(OpenCommand.isInRepository(worktree + "/Sources"))
        files.createFile(atPath: worktree + "/.git", contents: Data("gitdir: ../project/.git/worktrees/feature\n".utf8))
        #expect(OpenCommand.isInRepository(worktree))
    }

    /// git refuses a folder whose `.git` file names no git directory, even
    /// in a repository, so that `roga` says so in the terminal rather than
    /// Roga in a dialog.
    @Test func refusesAWorktreeWhoseGitDirectoryIsGone() throws {
        let layout = try Layout()
        let files = FileManager.default
        let worktree = layout.repository + "/moved"
        try files.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        files.createFile(atPath: worktree + "/.git", contents: Data("gitdir: \(layout.root)/nowhere\n".utf8))
        #expect(!OpenCommand.isInRepository(worktree))
        files.createFile(atPath: worktree + "/.git", contents: Data("not a git file\n".utf8))
        #expect(!OpenCommand.isInRepository(worktree))
        let (outcome, opened) = run([worktree], in: layout.root, layout: layout)
        #expect(outcome == .failed("roga: \(worktree) isn't in a git repository.", status: 1))
        #expect(opened.isEmpty)
    }

    /// git looks further up past a `.git` folder that isn't a git directory.
    @Test func looksAboveAGitFolderThatIsntAGitDirectory() throws {
        let layout = try Layout()
        let files = FileManager.default
        try files.createDirectory(atPath: layout.repository + "/vendor/.git", withIntermediateDirectories: true)
        try files.createDirectory(atPath: layout.root + "/loose/.git", withIntermediateDirectories: true)
        #expect(OpenCommand.isInRepository(layout.repository + "/vendor"))
        #expect(!OpenCommand.isInRepository(layout.root + "/loose"))
    }

    @Test func findsABareRepositoryByWhatAGitDirectoryHolds() throws {
        let layout = try Layout()
        let bare = layout.root + "/project.git"
        let files = FileManager.default
        try files.createDirectory(atPath: bare + "/objects", withIntermediateDirectories: true)
        try files.createDirectory(atPath: bare + "/refs", withIntermediateDirectories: true)
        #expect(!OpenCommand.isInRepository(bare))
        files.createFile(atPath: bare + "/HEAD", contents: Data("ref: refs/heads/main\n".utf8))
        #expect(OpenCommand.isInRepository(bare))
        #expect(OpenCommand.isInRepository(bare + "/refs"))
    }

    // MARK: - Running

    @Test func opensTheFolderWithTheAppTheHelperIsIn() throws {
        let layout = try Layout()
        let (outcome, opened) = run([], in: layout.repository + "/Sources", layout: layout)
        #expect(outcome == .opened(folder: layout.repository + "/Sources", app: layout.app, standalone: false))
        #expect(opened == ["\(layout.repository)/Sources with \(layout.app)"])
    }

    @Test func asksForAStandaloneWindow() throws {
        let layout = try Layout()
        let (outcome, opened) = run(["-s", "project"], in: layout.root, layout: layout)
        #expect(outcome == .opened(folder: layout.repository, app: layout.app, standalone: true))
        #expect(opened == ["\(layout.repository) with \(layout.app), standalone"])
    }

    @Test func saysSoOutsideARepositoryAndOpensNothing() throws {
        let layout = try Layout()
        let (outcome, opened) = run(["."], in: layout.root, layout: layout)
        #expect(outcome == .failed("roga: \(layout.root) isn't in a git repository.", status: 1))
        #expect(opened.isEmpty)
    }

    @Test func saysSoWhenThePathIsMissing() throws {
        let layout = try Layout()
        let (outcome, opened) = run(["nowhere"], in: layout.root, layout: layout)
        #expect(outcome == .failed("roga: Can't find nowhere.", status: 1))
        #expect(opened.isEmpty)
    }

    @Test func printsUsageWithStatusTwoForUnknownOptions() throws {
        let layout = try Layout()
        let (outcome, opened) = run(["--new-window"], in: layout.repository, layout: layout)
        #expect(outcome == .failed("roga: Unknown option --new-window.\n\n\(OpenCommand.usage)", status: 2))
        #expect(opened.isEmpty)
        #expect(run(["--help"], in: layout.root, layout: layout).0 == .printedHelp)
    }

    @Test func needsToBeInsideAnApp() throws {
        let layout = try Layout()
        var opened = false
        let outcome = OpenCommand.run(arguments: [], currentFolder: layout.repository, executable: layout.root + "/roga") { _, _, _ in
            opened = true
            return 0
        }
        #expect(outcome == .failed("roga: This copy of roga isn't inside Roga.app, so it can't open Roga.", status: 1))
        #expect(!opened)
    }

    @Test func saysWhenLaunchServicesRefuses() throws {
        let layout = try Layout()
        let (outcome, _) = run([], in: layout.repository, layout: layout, status: -10814)
        #expect(outcome == .failed("roga: macOS couldn't open \(layout.app) (error -10814).", status: 1))
    }
}
