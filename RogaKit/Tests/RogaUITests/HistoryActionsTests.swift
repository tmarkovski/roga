import AppKit
import Foundation
import GitCore
import GitRunner
import HistoryUI
import MenuUI
import RepositoryEngine
import TestSupport
import Testing
@testable import RogaUI

/// What right-clicking a commit or a branch does (decision 65), against real git, in
/// a clone of the `basic` repository: `main` has Add the readme, Add the app
/// (`src/app.txt` reads `one`) and Change the app (it reads `one`, `two`), and
/// `feature` adds `NOTES.md` after Add the app.
@Suite(.timeLimit(.minutes(1)))
struct HistoryActionsTests {
    struct Worktree {
        var model: RepositoryModel
        var path: String
        var branch: BranchModel { model.branch }
    }

    let originFeature = "refs/remotes/origin/feature"
    /// Add notes, on `feature`.
    let addNotes = ObjectID(hex: Fixture.Basic.feature)!
    /// Add the app, which `main` and `feature` both have.
    let addTheApp = ObjectID(hex: Fixture.Basic.mainHistory[1])!
    /// Change the app, on `main`.
    let changeTheApp = ObjectID(hex: Fixture.Basic.main)!

    @discardableResult
    func git(_ arguments: String..., in folder: String) async throws -> String {
        try await TestGit.make().text(GitCommand(arguments, in: folder))
    }

    func worktree() async throws -> Worktree {
        let folder = try makeTemporaryFolder()
        let path = folder + "/work"
        try await git("clone", "--quiet", "--no-local", try await Fixture.repository("basic"), path, in: folder)
        try await git("config", "user.name", "T", in: path)
        try await git("config", "user.email", "t@example.com", in: path)
        return try await open(path)
    }

    func open(_ path: String) async throws -> Worktree {
        let session = try await RepositorySession.open(containing: path, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: path, fetchesByItself: { false }, drafts: .none)
        model.branch.timeToPlayHouse = { _ in .zero }
        model.branch.timeToShowFinished = { _ in .seconds(600) }
        await model.appear()
        await model.refRelationsUpdate?.value
        return Worktree(model: model, path: path)
    }

    func settled(_ work: Worktree) async {
        await work.model.preparingAction?.value
        await work.branch.preparingIntegration?.value
        await work.model.checkout?.value
        await work.branch.running?.value
        await work.model.check?.value
        await work.model.load()
        await work.model.refRelationsUpdate?.value
    }

    /// Has the model notice what a test changed behind its back, which a window
    /// hears about from its file watcher.
    func changedBehindItsBack(_ work: Worktree) async {
        work.model.refsChanged()
        await settled(work)
    }

    func head(_ work: Worktree, _ revision: String = "HEAD") async throws -> ObjectID {
        try #require(ObjectID(hex: try await git("rev-parse", revision, in: work.path)))
    }

    func write(_ text: String, to file: String, in work: Worktree) throws {
        try Data(text.utf8).write(to: URL(filePath: work.path + "/" + file))
    }

    func read(_ file: String, in work: Worktree) throws -> String {
        try String(contentsOfFile: work.path + "/" + file, encoding: .utf8)
    }

    func message(_ work: Worktree) throws -> DialogContent {
        guard case .message(let content) = try #require(work.model.dialog) else {
            throw SelectedFileTests.TestError("The dialog isn't a message.")
        }
        return content
    }

    /// Makes a branch off Add the app whose only commit conflicts with Change the app.
    func addConflictingBranch(_ work: Worktree) async throws -> ObjectID {
        try await git("switch", "--quiet", "-c", "other", addTheApp.hex, in: work.path)
        try write("one\nthree\n", to: "src/app.txt", in: work)
        try await git("commit", "--quiet", "--all", "--message=Change it another way", in: work.path)
        let tip = try await head(work)
        try await git("switch", "--quiet", "main", in: work.path)
        await changedBehindItsBack(work)
        return tip
    }

    // MARK: Merging

    @Test func aMergeSaysWhatComesInAndMakesAMergeCommit() async throws {
        let work = try await worktree()
        work.branch.askToIntegrate(.merge, ref: originFeature)
        await settled(work)
        let dialog = try message(work)
        #expect(dialog.id == "integration")
        #expect(dialog.title == "Merge origin/feature into main?")
        #expect(dialog.message?.plain == "Merge 1 commit from origin/feature into main. Git creates a merge commit.")
        #expect(dialog.cards == [[.commit(hash: "b07dd8d5", subject: "Add notes")]])
        #expect(dialog.terminal == [.command(["merge", "--no-edit", "--no-ff", "origin/feature"])])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .primary])

        work.branch.confirmIntegration()
        await settled(work)
        let parents = try await git("log", "-1", "--format=%P", in: work.path).split(separator: " ")
        #expect(parents.count == 2)
        #expect(try read("NOTES.md", in: work).isEmpty == false)
        #expect(work.branch.finished == "Merged origin/feature")
    }

    @Test func aMergeThatStopsOnAConflictCanBeUndone() async throws {
        let work = try await worktree()
        let tip = try await addConflictingBranch(work)
        #expect(tip != changeTheApp)
        work.branch.askToIntegrate(.merge, ref: "refs/heads/other")
        await settled(work)
        work.branch.confirmIntegration()
        await settled(work)

        let conflict = try #require(work.branch.conflict)
        #expect(conflict.work == .merge)
        #expect(!conflict.startedByPull)
        let dialog = try message(work)
        #expect(dialog.title == "The merge stopped on a conflict")
        #expect(dialog.buttons.map(\.title) == ["Undo Merge", "Resolve"])

        work.branch.undoConflict()
        await settled(work)
        #expect(try await head(work) == changeTheApp)
        #expect(work.branch.finished == "Undid the merge")
    }

    @Test func aMergeWaitsForNothingWhenHeadHasEverything() async throws {
        let work = try await worktree()
        work.branch.askToIntegrate(.merge, ref: "refs/remotes/origin/main")
        await settled(work)
        #expect(work.branch.pendingIntegration == nil)
        #expect(try message(work).title == "Already up to date")
    }

    @Test func aMergeDoesntRunIfHeadMovedWhileItAsked() async throws {
        let work = try await worktree()
        work.branch.askToIntegrate(.merge, ref: originFeature)
        await settled(work)
        // An agent commits while the dialog waits.
        try write("agent\n", to: "README.md", in: work)
        try await git("commit", "--quiet", "--all", "--message=Agent", in: work.path)
        let moved = try await head(work)

        work.branch.confirmIntegration()
        await settled(work)
        #expect(try await head(work) == moved)
        #expect(work.branch.failure?.title == "Can't merge origin/feature into main")
    }

    @Test func changesInTheWayOfAMergeGoAsideAndComeBack() async throws {
        let work = try await worktree()
        try await git("switch", "--quiet", "-c", "readme", addTheApp.hex, in: work.path)
        try write("theirs\n", to: "README.md", in: work)
        try await git("commit", "--quiet", "--all", "--message=Change the readme", in: work.path)
        try await git("switch", "--quiet", "main", in: work.path)
        // The branch changes this file, so git would refuse to merge over it.
        try write("mine\n", to: "README.md", in: work)
        await changedBehindItsBack(work)
        work.branch.askToIntegrate(.merge, ref: "refs/heads/readme")
        await settled(work)
        work.branch.confirmIntegration()
        await settled(work)
        // The merge went through, and the two versions conflict when they come back.
        #expect(try await git("log", "-1", "--format=%P", in: work.path).split(separator: " ").count == 2)
        #expect(work.branch.putBackConflict?.noun == "merge")
    }

    // MARK: Fast-forwarding

    @Test func aFastForwardGoesStraightAway() async throws {
        let work = try await worktree()
        try await git("reset", "--quiet", "--hard", addTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        #expect(work.model.relation(of: originFeature) == RefRelation(ahead: 1, behind: 0))
        work.branch.askToIntegrate(.fastForward, ref: originFeature)
        await settled(work)
        #expect(work.branch.pendingIntegration == nil)
        #expect(try await head(work) == addNotes)
        #expect(work.branch.finished == "Fast-forwarded to origin/feature")
    }

    @Test func aMergeWhereAFastForwardWouldDoStillMakesAMergeCommit() async throws {
        let work = try await worktree()
        try await git("reset", "--quiet", "--hard", addTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        work.branch.askToIntegrate(.merge, ref: originFeature)
        await settled(work)
        let dialog = try message(work)
        #expect(dialog.message?.plain == "Merge 1 commit from origin/feature into main. Git creates a merge commit.")
        work.branch.confirmIntegration()
        await settled(work)
        let parents = try await git("log", "-1", "--format=%P", in: work.path).split(separator: " ").map(String.init)
        #expect(parents == [addTheApp.hex, addNotes.hex])
        #expect(work.branch.finished == "Merged origin/feature")
    }

    @Test func aBranchThatIsntCheckedOutFastForwardsToItsUpstream() async throws {
        let work = try await worktree()
        try await git("branch", "--quiet", "--track", "feature", "origin/feature", in: work.path)
        try await git("update-ref", "refs/heads/feature", addTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        work.branch.fastForward(branch: "refs/heads/feature", toUpstream: originFeature)
        await settled(work)
        #expect(try await head(work, "refs/heads/feature") == addNotes)
        #expect(try await head(work) == changeTheApp)
    }

    // MARK: Rebasing

    @Test func aRebaseSaysWhatGetsNewHashes() async throws {
        let work = try await worktree()
        work.branch.askToIntegrate(.rebase, ref: originFeature)
        await settled(work)
        let dialog = try message(work)
        #expect(dialog.title == "Rebase main onto origin/feature?")
        #expect(dialog.message?.plain == "Git reapplies 1 commit from main on top of origin/feature with new hashes.")
        #expect(dialog.note?.plain == "1 of these is already on its upstream, so pushing afterward will need a force push.")
        #expect(dialog.cards == [[.commit(hash: "da9ff973", subject: "Change the app")]])
        #expect(dialog.terminal == [.command(["rebase", "origin/feature"])])

        work.branch.confirmIntegration()
        await settled(work)
        #expect(try await head(work, "HEAD~1") == addNotes)
        #expect(work.branch.finished == "Rebased onto origin/feature")
    }

    @Test func uncommittedChangesGoAsideForARebaseAndComeBack() async throws {
        let work = try await worktree()
        try write("mine\n", to: "README.md", in: work)
        await changedBehindItsBack(work)
        work.branch.askToIntegrate(.rebase, ref: originFeature)
        await settled(work)
        work.branch.confirmIntegration()
        await settled(work)
        #expect(try await head(work, "HEAD~1") == addNotes)
        #expect(try read("README.md", in: work) == "mine\n")
        #expect(work.branch.finished == "Rebased onto origin/feature · uncommitted changes restored")
    }

    @Test func aRebaseThatStopsIsARebaseEvenThoughGitIsPickingACommit() async throws {
        let work = try await worktree()
        _ = try await addConflictingBranch(work)
        work.branch.askToIntegrate(.rebase, ref: "refs/heads/other")
        await settled(work)
        work.branch.confirmIntegration()
        await settled(work)
        let conflict = try #require(work.branch.conflict)
        if case .rebase = conflict.work {} else { Issue.record("It says \(conflict.work).") }
        #expect(try message(work).title == "The rebase stopped on a conflict")
    }

    // MARK: Cherry-picking

    @Test func aPlainCherryPickGoesStraightAwayAndSelectsTheNewCommit() async throws {
        let work = try await worktree()
        work.model.askToCherryPick(commit: addNotes)
        await settled(work)
        #expect(work.model.pendingCherryPick == nil)
        #expect(try await git("log", "-1", "--format=%s", in: work.path) == "Add notes")
        #expect(try await head(work) != addNotes)
        #expect(work.branch.finished == "Cherry-picked b07dd8d5")
        #expect(work.model.selectedCommit.id == (try await head(work)))
    }

    @Test func aCherryPickThatStopsShowsAsPartwayAndCanBeUndone() async throws {
        let work = try await worktree()
        let tip = try await addConflictingBranch(work)
        work.model.askToCherryPick(commit: tip)
        await settled(work)

        #expect(work.branch.conflict?.work == .cherryPick(commit: tip))
        #expect(try message(work).title == "The cherry-pick stopped on a conflict")
        #expect(work.branch.unfinished?.title == "Cherry-picking \(tip.hex.prefix(8)) · 1 file conflicts")
        #expect(work.branch.unfinished?.work?.abortArguments == ["cherry-pick", "--abort"])

        work.branch.undoConflict()
        await settled(work)
        #expect(try await head(work) == changeTheApp)
        #expect(work.branch.unfinished == nil)
    }

    @Test func aCherryPickFinishedInTheCommitBoxKeepsItsAuthor() async throws {
        let work = try await worktree()
        let tip = try await addConflictingBranch(work)
        work.model.askToCherryPick(commit: tip)
        await settled(work)
        work.branch.conflict = nil
        #expect(work.model.composer.kind == nil)
        #expect(work.model.composer.action.title == "Commit Cherry-Pick")
        await work.model.composer.readingMessage?.value
        #expect(work.model.composer.message == "Change it another way")
    }

    @Test func aCommitThatChangesNothingLeavesTheWorktreeAsItWas() async throws {
        let work = try await worktree()
        // The same change as Change the app, on another line.
        try await git("switch", "--quiet", "-c", "same", addTheApp.hex, in: work.path)
        try write("one\ntwo\n", to: "src/app.txt", in: work)
        try await git("commit", "--quiet", "--all", "--message=The same change", in: work.path)
        let same = try await head(work)
        try await git("switch", "--quiet", "main", in: work.path)
        await changedBehindItsBack(work)

        work.model.askToCherryPick(commit: same)
        await settled(work)
        #expect(try await head(work) == changeTheApp)
        #expect(work.branch.failure?.message == "Everything \(same.hex.prefix(8)) changes is already here, so there's nothing to apply.")
        #expect(try await work.model.session.stoppedWork(in: work.path) == nil)
    }

    @Test func aCommitHeadAlreadyHasTakesAClick() async throws {
        let work = try await worktree()
        work.model.askToCherryPick(commit: addTheApp)
        await settled(work)
        let dialog = try message(work)
        #expect(dialog.title == "Cherry-pick \(addTheApp.hex.prefix(8)) into main?")
        #expect(dialog.message?.plain.contains("main already has this commit") == true)
        #expect(dialog.buttons.map(\.pressesWithReturn) == [true, false])
    }

    @Test func aMergeCherryPicksAgainstItsFirstParentAfterAsking() async throws {
        let work = try await worktree()
        try await git("merge", "--quiet", "--no-ff", "--no-edit", "origin/feature", in: work.path)
        let merge = try await head(work)
        try await git("reset", "--quiet", "--hard", changeTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        work.model.askToCherryPick(commit: merge)
        await settled(work)
        let dialog = try message(work)
        #expect(dialog.terminal == [.command(["cherry-pick", "-m", "1", merge.hex])])
        work.model.confirmCherryPick()
        await settled(work)
        #expect(try read("NOTES.md", in: work).isEmpty == false)
    }

    @Test func somethingStagedGoesAsideForACherryPickAndComesBack() async throws {
        let work = try await worktree()
        try write("mine\n", to: "README.md", in: work)
        try await git("add", "README.md", in: work.path)
        await changedBehindItsBack(work)
        work.model.askToCherryPick(commit: addNotes)
        await settled(work)
        #expect(try await git("log", "-1", "--format=%s", in: work.path) == "Add notes")
        #expect(try await git("diff", "--cached", "--name-only", in: work.path) == "README.md")
        #expect(work.branch.finished == "Cherry-picked b07dd8d5 · uncommitted changes restored")
    }

    // MARK: Resetting

    func askToReset(_ work: Worktree, to commit: ObjectID) async throws -> PendingReset {
        work.model.askToReset(to: commit, subject: "A subject")
        await settled(work)
        return try #require(work.model.pendingReset)
    }

    @Test func goingBackKeepsOrDiscardsTheChanges() async throws {
        let work = try await worktree()
        let pending = try await askToReset(work, to: addTheApp)
        #expect(pending.modes == [.soft, .hard])
        #expect(pending.modes.map(pending.title) == ["Keep changes", "Discard changes"])
        #expect(pending.modes.map(pending.summary) == [
            "Turns 1 commit into staged changes. Your files don't change.",
            "Discards 1 commit with changes to 1 file. The commit is still on origin.",
        ])
        let dialog = work.model.dialog(for: pending)
        #expect(dialog.title == "Reset main to \(addTheApp.hex.prefix(8))?")
        #expect(dialog.message == nil)
        #expect(dialog.terminal == [.command(["reset", "--soft", addTheApp.hex])])
        #expect(dialog.buttons.map(\.kind) == [.secondary, .primary])
        guard case .reset = try #require(work.model.dialog) else {
            Issue.record("It isn't the sheet with the choice.")
            return
        }
    }

    @Test func theCommandFollowsWhatsPicked() async throws {
        let work = try await worktree()
        var pending = try await askToReset(work, to: addTheApp)
        for mode in ResetMode.allCases {
            pending.mode = mode
            #expect(work.model.dialog(for: pending).terminal == [.command(["reset", "--\(mode.rawValue)", addTheApp.hex])])
        }
    }

    @Test func theArrowKeysMoveThroughTheWaysAndStopAtTheEnds() async throws {
        let work = try await worktree()
        _ = try await askToReset(work, to: addTheApp)
        work.model.pendingReset?.move(by: -1)
        #expect(work.model.pendingReset?.mode == .soft)
        for _ in 0..<5 { work.model.pendingReset?.move(by: 1) }
        #expect(work.model.pendingReset?.mode == .hard)
        work.model.pendingReset?.move(by: -1)
        #expect(work.model.pendingReset?.mode == .soft)
    }

    /// Staging the commits' changes there would undo what's on the other line,
    /// so only the uncommitted ones are there to keep.
    @Test func goingAcrossToAnotherLineKeepsOrDiscardsOnlyWhatsUncommitted() async throws {
        let work = try await worktree()
        try write("mine\n", to: "README.md", in: work)
        await changedBehindItsBack(work)
        let pending = try await askToReset(work, to: addNotes)
        #expect(pending.mode == .keep)
        #expect(pending.modes.map(pending.title) == ["Keep uncommitted changes", "Discard uncommitted changes"])
        #expect(work.model.dialog(for: pending).message?.plain.contains("is outside the current history of main") == true)
    }

    @Test func goingAcrossWithNothingUncommittedHasNothingToChoose() async throws {
        let work = try await worktree()
        let pending = try await askToReset(work, to: addNotes)
        #expect(pending.modes == [.keep])
        #expect(work.model.dialog(for: pending).terminal == [.command(["reset", "--keep", addNotes.hex])])
    }

    @Test func keepingLeavesTheCommitsChangesStagedAndTheRestAsTheyWere() async throws {
        let work = try await worktree()
        try write("mine\n", to: "README.md", in: work)
        await changedBehindItsBack(work)
        _ = try await askToReset(work, to: addTheApp)
        work.model.confirmReset()
        await settled(work)
        #expect(try await head(work) == addTheApp)
        #expect(try await git("diff", "--cached", "--name-only", in: work.path) == "src/app.txt")
        #expect(try await git("diff", "--name-only", in: work.path) == "README.md")
        #expect(try read("README.md", in: work) == "mine\n")
    }

    @Test func hardThrowsAwayWhatsUncommittedAndSaysSoInRed() async throws {
        let work = try await worktree()
        try write("mine\n", to: "README.md", in: work)
        await changedBehindItsBack(work)
        var pending = try await askToReset(work, to: addTheApp)
        pending.mode = .hard
        #expect(pending.isDestructive)
        #expect(work.model.dialog(for: pending).buttons.map(\.kind) == [.secondary, .destructive])
        #expect(pending.summary(.hard) == "Discards 1 commit with changes to 1 file. The commit is still on origin. Your uncommitted changes are lost.")
        #expect(work.model.dialog(for: pending).note?.plain == "1 file has uncommitted changes.")

        work.model.pendingReset?.mode = .hard
        work.model.confirmReset()
        await settled(work)
        #expect(try await head(work) == addTheApp)
        #expect(try read("README.md", in: work) == "yaga\n")
    }

    /// When git can't list the uncommitted files, here because the index is
    /// damaged, there may be some, so Hard is in red and says why.
    @Test func hardIsInRedWhenTheUncommittedFilesCantBeListed() async throws {
        let work = try await worktree()
        try Data("garbage".utf8).write(to: URL(filePath: work.path + "/.git/index"))
        await changedBehindItsBack(work)
        var pending = try await askToReset(work, to: addTheApp)
        #expect(pending.filesAreUnknown)
        #expect(pending.uncommittedFiles == 0)
        pending.mode = .hard
        #expect(pending.isDestructive)
        #expect(pending.summary(.hard) == "Discards 1 commit. The commit is still on origin. Any uncommitted changes are lost.")
        #expect(work.model.dialog(for: pending).buttons.map(\.kind) == [.secondary, .destructive])
        #expect(work.model.dialog(for: pending).note?.plain == "Couldn't check for uncommitted changes.")
        pending.mode = .soft
        #expect(!pending.isDestructive)
    }

    @Test func commitsThatWouldBeLostAreListed() async throws {
        let work = try await worktree()
        try write("new\n", to: "README.md", in: work)
        try await git("commit", "--quiet", "--all", "--message=Only here", in: work.path)
        let onlyHere = try await head(work)
        await changedBehindItsBack(work)
        var pending = try await askToReset(work, to: changeTheApp)
        #expect(pending.commits == [ListedCommit(hash: String(onlyHere.hex.prefix(8)), subject: "Only here")])
        #expect(!pending.isDestructive)
        #expect(pending.isPartlyDestructive)
        pending.mode = .hard
        #expect(pending.isDestructive)
        // The message says it's nowhere else, so the row doesn't say where it is.
        #expect(pending.summary(.hard) == "Discards 1 commit with changes to 1 file.")
        #expect(work.model.dialog(for: pending).message?.plain.contains("1 commit isn't on a remote, another branch or a tag") == true)
    }

    @Test func aResetSaysWhatItSquashesAndWhereTheCommitsStillAre() async throws {
        let work = try await worktree()
        try write("new\n", to: "README.md", in: work)
        try await git("commit", "--quiet", "--all", "--message=Not pushed", in: work.path)
        try await git("branch", "spare", in: work.path)
        await changedBehindItsBack(work)
        var pending = try await askToReset(work, to: addTheApp)
        #expect(pending.commitSwitch.takenOff == .init(commits: 2, files: 2))
        #expect(pending.summary(.soft) == "Squashes 2 commits into one set of staged changes. Your files don't change.")
        #expect(pending.summary(.hard) == "Discards 2 commits with changes to 2 files. The commits are still on another branch or a tag.")

        // A branch on the remote that isn't this one's upstream.
        try await git("update-ref", "refs/remotes/origin/spare", "spare", in: work.path)
        pending = try await askToReset(work, to: addTheApp)
        #expect(pending.commitSwitch.takenOff?.holder == .remotes)
        #expect(pending.summary(.hard) == "Discards 2 commits with changes to 2 files. The commits are still on a remote.")
    }

    // MARK: Going to a commit, and making things there

    @Test func checkingOutACommitLeavesEveryBranchWhereItIs() async throws {
        let work = try await worktree()
        work.model.checkOutDetached(commit: addTheApp)
        await settled(work)
        #expect(try await head(work) == addTheApp)
        #expect(try await head(work, "refs/heads/main") == changeTheApp)
        #expect(work.model.history?.refs.currentBranch == nil)
    }

    @Test func aNewBranchCanStartAtAnyCommit() async throws {
        let work = try await worktree()
        work.branch.startNewBranch(at: addTheApp, named: "ef4cfd96")
        #expect(work.branch.isCreatingBranch)
        let branch = NewBranch(name: "from-here", startPoint: work.branch.newBranchStart?.commit)
        #expect(branch.arguments == ["switch", "-c", "from-here", addTheApp.hex])
        let refused = await work.branch.create(branch) { _, _ in }
        #expect(refused == nil)
        #expect(try await head(work) == addTheApp)
        #expect(try await git("branch", "--show-current", in: work.path) == "from-here")
    }

    /// Create's popovers hang from the row whose menu asked for them, and from
    /// the New Branch button when nothing opened a menu (decision 83).
    @Test func createHangsItsPopoverWhereTheMenuOpened() async throws {
        let work = try await worktree()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        let row = NSView(frame: NSRect(x: 0, y: 100, width: 600, height: 28))
        window.contentView?.addSubview(row)
        func create(_ title: String) throws {
            let entries = work.model.menuEntries(forTag: "refs/tags/v1", commit: addTheApp, looksForHead: false) { _, _ in }
            let inner = entries.compactMap { entry -> [RefMenu.Entry]? in
                if case let .submenu(name, _, _, inner) = entry, name.plain == "Create" { inner } else { nil }
            }.first ?? []
            let action = inner.compactMap { entry -> (() -> Void)? in
                if case let .command(name, _, _, _, action) = entry, name.plain == title { action } else { nil }
            }.first
            let run = try #require(action)
            run()
        }

        MenuAnchor.opened(in: row, at: NSRect(x: 40, y: 0, width: 1, height: 28), edge: .maxY)
        MenuAnchor.closed()
        try create("Branch here…")
        #expect(work.branch.isCreatingBranch)
        #expect(work.branch.newRefPlace?.view === row)
        #expect(work.branch.newRefPlace?.edge == .maxY)
        let refused = await work.branch.create(NewBranch(name: "from-row", startPoint: addTheApp)) { _, _ in }
        #expect(refused == nil)
        #expect(work.branch.newRefPlace == nil)

        MenuAnchor.opened(in: row, at: row.bounds)
        MenuAnchor.closed()
        try create("Tag here…")
        #expect(work.branch.newTagStart != nil)
        #expect(work.branch.newRefPlace?.view === row)
        work.branch.newTagStart = nil

        // A row taken out of its window is no place to hang from.
        row.removeFromSuperview()
        try create("Branch here…")
        #expect(work.branch.newRefPlace == nil)
    }

    @Test func aTagGoesOnTheCommitAndSaysWhyItCant() async throws {
        let work = try await worktree()
        work.branch.startNewTag(at: addTheApp, named: "ef4cfd96")
        #expect(await work.branch.create(NewTag(name: "v2", commit: addTheApp)) == nil)
        #expect(work.branch.newTagStart == nil)
        #expect(try await head(work, "refs/tags/v2") == addTheApp)

        let refused = await work.branch.create(NewTag(name: "v2", commit: addTheApp))
        #expect(refused?.contains("already exists") == true)
    }

    @Test func aBranchThatsNeverBeenPushedGetsAnUpstream() async throws {
        let work = try await worktree()
        // A remote of its own to push to, since every test clones the fixture.
        let remote = try makeTemporaryFolder() + "/remote.git"
        try await git("clone", "--quiet", "--bare", "--no-local", try await Fixture.repository("basic"), remote, in: work.path)
        try await git("remote", "set-url", "origin", remote, in: work.path)
        try await git("branch", "--quiet", "other", addTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        let relation = try #require(work.model.relation(of: "refs/heads/other"))
        let push = try #require(work.branch.pushToRun(for: "refs/heads/other", relation))
        #expect(push == .otherBranchFirstTime("other", remote: "origin"))
        work.branch.push(branch: "refs/heads/other", by: push)
        await settled(work)
        #expect(try await head(work, "refs/remotes/origin/other") == addTheApp)
        #expect(try await git("config", "branch.other.remote", in: work.path) == "origin")
    }

    /// The menu's push of a branch in another worktree that tracks main, from
    /// the worktree on main, which has no distance from main to go by
    /// (decision 205).
    @Test func aBranchTrackingMainIsPushedUnderItsOwnNameFromItsMenu() async throws {
        let work = try await worktree()
        let remote = try makeTemporaryFolder() + "/remote.git"
        try await git("clone", "--quiet", "--bare", "--no-local", try await Fixture.repository("basic"), remote, in: work.path)
        try await git("remote", "set-url", "origin", remote, in: work.path)
        // The setting under which git sends a branch given by its name alone
        // to its upstream.
        try await git("config", "push.default", "upstream", in: work.path)
        let linked = try makeTemporaryFolder() + "/linked"
        try await git("worktree", "add", "--quiet", "--track", "-b", "other", linked, "origin/main", in: work.path)
        try await git("commit", "--quiet", "--allow-empty", "--message=Mine", in: linked)
        await changedBehindItsBack(work)
        let tip = try await head(work, "other")

        let entries = work.model.menuEntries(forBranch: "refs/heads/other", tip: tip, delete: nil, showWorktree: { _, _ in })
        let rows = try #require(entries.lazy.compactMap { entry -> [RefMenu.Entry]? in
            if case let .submenu(title, _, _, inner) = entry, title.plain == "Remote" { inner } else { nil }
        }.first)
        let push = try #require(rows.lazy.compactMap { entry -> (() -> Void)? in
            if case let .command(title, _, true, _, action) = entry, title.plain == "Push other" { action } else { nil }
        }.first)
        push()
        await settled(work)
        #expect(work.branch.failure == nil)
        #expect(try await git("rev-parse", "other", in: remote) == tip.hex)
        #expect(try await git("rev-parse", "main", in: remote) == changeTheApp.hex)
        #expect(work.model.relation(of: "refs/heads/other")?.upstream?.name == "refs/remotes/origin/other")
    }

    // MARK: Choosing a remote

    @Test func aBranchFollowsTheRemoteThatsChosen() async throws {
        let work = try await worktree()
        let main = "refs/heads/main"
        let onFork = "refs/remotes/fork/main"
        try await git("remote", "add", "fork", "https://example.com/fork.git", in: work.path)
        try await git("remote", "add", "empty", "https://example.com/empty.git", in: work.path)
        try await git("update-ref", onFork, changeTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        #expect(work.model.remoteNames == ["empty", "fork", "origin"])
        #expect(work.model.relation(of: main)?.remote == "origin")

        work.model.setUpstream(of: main, to: "fork")
        await settled(work)
        await work.model.refRelationsUpdate?.value
        #expect(try await git("config", "branch.main.remote", in: work.path) == "fork")
        #expect(try await git("config", "branch.main.pushRemote", in: work.path) == "fork")
        #expect(work.model.relation(of: main)?.upstream?.name == onFork)
        #expect(work.branch.status?.upstream == onFork)

        // That remote hasn't got the branch, so its first push goes there.
        work.model.setUpstream(of: main, to: "empty")
        await settled(work)
        await work.model.refRelationsUpdate?.value
        #expect(try await git("config", "branch.main.pushRemote", in: work.path) == "empty")
        #expect(work.model.relation(of: main)?.upstream == nil)
        #expect(work.model.relation(of: main)?.remote == "empty")
        #expect(work.branch.status?.push == .firstTime(remote: "empty"))
    }

    // MARK: Adding and removing remotes

    @Test func aNewRemoteKeepsBothURLsAndShowsItsBranches() async throws {
        let work = try await worktree()
        let source = try await Fixture.repository("basic")
        work.branch.add(NewRemote(name: "fork", url: source, pushURL: "https://example.com/push.git"))
        #expect(work.branch.remoteDraft == nil)
        await settled(work)
        await work.model.refRelationsUpdate?.value
        #expect(work.branch.failure == nil)
        #expect(try await git("config", "remote.fork.url", in: work.path) == source)
        #expect(try await git("config", "remote.fork.pushurl", in: work.path) == "https://example.com/push.git")
        #expect(try await head(work, "refs/remotes/fork/main") == changeTheApp)
        #expect(work.model.remoteNames == ["fork", "origin"])
    }

    @Test func aRemoteThatCantBeFetchedStaysAndTheDialogSaysSo() async throws {
        let work = try await worktree()
        work.branch.add(NewRemote(name: "fork", url: try makeTemporaryFolder() + "/nothing-here.git"))
        await settled(work)
        await work.model.refRelationsUpdate?.value
        #expect(work.branch.failure?.title == "Added fork, but can't fetch from it")
        #expect(work.model.remoteNames == ["fork", "origin"])
    }

    @Test func gitsRefusalToAddARemoteChangesNothing() async throws {
        let work = try await worktree()
        work.branch.add(NewRemote(name: "a..b", url: "https://example.com/a.git"))
        await settled(work)
        #expect(work.branch.failure?.title == "Can't add a..b")
        #expect(work.branch.failure?.changedNothing == true)
    }

    @Test func removingARemoteSaysWhoUsesItAndTakesItsBranches() async throws {
        let work = try await worktree()
        let main = "refs/heads/main"
        let remote = RemoteDetails(name: "origin", address: "example.com", branches: [
            RemoteBranchDetails(name: "refs/remotes/origin/main", tip: changeTheApp),
            RemoteBranchDetails(name: originFeature, tip: addNotes),
        ])
        #expect(work.model.relation(of: main)?.remote == "origin")
        work.model.askToRemove(remote: remote)
        let removal = try #require(work.branch.remoteRemoval)
        #expect(removal.name == "origin")
        #expect(removal.branchCount == 2)
        #expect(removal.branches == ["main"])

        let dialog = work.branch.dialog(for: removal)
        #expect(dialog.title == "Remove origin?")
        #expect(dialog.terminal == [.command(["remote", "remove", "origin"])])
        #expect(dialog.cards == [[.heading("This branch stops pushing and pulling there", isLost: false), .name("main")]])

        work.branch.confirmRemoteRemoval()
        await settled(work)
        await work.model.refRelationsUpdate?.value
        #expect(work.branch.remoteRemoval == nil)
        #expect(work.branch.failure == nil)
        #expect(try await git("remote", in: work.path) == "")
        #expect(work.model.remoteNames == [])
        #expect(work.model.relation(of: main)?.upstream == nil)
    }

    @Test func renamingARemoteTakesWhatUsesItAlong() async throws {
        let work = try await worktree()
        let main = "refs/heads/main"
        await work.branch.startEditing(remote: "origin")
        let start = try #require(work.branch.remoteDraft)
        #expect(start.editing?.name == "origin")
        #expect(start.url == (try await git("config", "remote.origin.url", in: work.path)))
        #expect(start.pushURL == "")
        let untouched = work.branch.dialog(for: start, among: work.model.remoteNames)
        #expect(untouched.title == "Edit origin")
        #expect(untouched.buttons.last?.isEnabled == false)
        #expect(untouched.terminal == [.comment("Nothing to change yet")])

        work.branch.remoteDraft?.name = "upstream"
        let renamed = work.branch.dialog(for: try #require(work.branch.remoteDraft), among: work.model.remoteNames)
        #expect(renamed.terminal == [.command(["remote", "rename", "origin", "upstream"])])
        #expect(renamed.buttons.last?.isEnabled == true)
        work.branch.saveDraftedEdit(among: work.model.remoteNames)
        #expect(work.branch.remoteDraft == nil)
        await settled(work)
        await work.model.refRelationsUpdate?.value
        #expect(work.branch.failure == nil)
        #expect(work.branch.finished == "Renamed origin to upstream")
        #expect(try await git("remote", in: work.path) == "upstream")
        #expect(try await git("config", "branch.main.remote", in: work.path) == "upstream")
        #expect(try await head(work, "refs/remotes/upstream/main") == changeTheApp)
        #expect(work.model.remoteNames == ["upstream"])
        #expect(work.model.relation(of: main)?.upstream?.name == "refs/remotes/upstream/main")
    }

    @Test func changingARemotesURLsFetchesFromTheNewOne() async throws {
        let work = try await worktree()
        // A copy, since the clone came from the fixture itself.
        let other = try makeTemporaryFolder() + "/other.git"
        try await git("clone", "--quiet", "--bare", try await Fixture.repository("basic"), other, in: work.path)
        await work.branch.startEditing(remote: "origin")
        work.branch.remoteDraft?.url = other
        work.branch.remoteDraft?.pushURL = "https://example.com/push.git"
        let dialog = work.branch.dialog(for: try #require(work.branch.remoteDraft), among: work.model.remoteNames)
        #expect(dialog.terminal == [
            .command(["remote", "set-url", "origin", other]),
            .command(["remote", "set-url", "--push", "origin", "https://example.com/push.git"]),
            .command(["fetch", "origin"]),
        ])
        work.branch.saveDraftedEdit(among: work.model.remoteNames)
        await settled(work)
        #expect(work.branch.failure == nil)
        #expect(work.branch.finished == "Changed origin")
        #expect(try await git("config", "remote.origin.url", in: work.path) == other)
        #expect(try await git("config", "remote.origin.pushurl", in: work.path) == "https://example.com/push.git")

        // Emptying the push URL takes it away, so pushes go to the pull URL.
        await work.branch.startEditing(remote: "origin")
        #expect(work.branch.remoteDraft?.pushURL == "https://example.com/push.git")
        work.branch.remoteDraft?.pushURL = ""
        work.branch.saveDraftedEdit(among: work.model.remoteNames)
        await settled(work)
        #expect(work.branch.failure == nil)
        #expect(!(try await git("config", "--get-regexp", #"^remote\.origin\."#, in: work.path)).contains("pushurl"))
    }

    @Test func aSavedTokenStaysOffTheScreenAndInTheURL() async throws {
        let work = try await worktree()
        try await git("remote", "set-url", "origin", "https://ana:secret@example.com/a/b.git", in: work.path)
        await changedBehindItsBack(work)
        await work.branch.startEditing(remote: "origin")
        let draft = try #require(work.branch.remoteDraft)
        #expect(draft.url == "https://example.com/a/b.git")
        let dialog = work.branch.dialog(for: draft, among: work.model.remoteNames)
        #expect(dialog.note?.plain == "Changing the pull URL drops the user name and password saved in it.")

        work.branch.remoteDraft?.name = "upstream"
        work.branch.saveDraftedEdit(among: work.model.remoteNames)
        await settled(work)
        #expect(work.branch.failure == nil)
        #expect(try await git("config", "remote.upstream.url", in: work.path) == "https://ana:secret@example.com/a/b.git")
    }

    @Test func aNewURLThatCantBeFetchedStaysAndTheDialogSaysSo() async throws {
        let work = try await worktree()
        let nowhere = try makeTemporaryFolder() + "/nothing-here.git"
        await work.branch.startEditing(remote: "origin")
        work.branch.remoteDraft?.url = nowhere
        work.branch.saveDraftedEdit(among: work.model.remoteNames)
        await settled(work)
        #expect(work.branch.failure?.title == "Changed origin, but can't fetch from it")
        #expect(try await git("config", "remote.origin.url", in: work.path) == nowhere)
    }

    @Test func aRemoteThatsGoneCantBeEdited() async throws {
        let work = try await worktree()
        await work.branch.startEditing(remote: "gone")
        #expect(work.branch.remoteDraft == nil)
        #expect(work.branch.failure?.title == "Can't change gone")
    }

    @Test func theAddDialogFillsInItsCommandsAndHoldsBackUntilItsRight() async throws {
        let work = try await worktree()
        let empty = work.branch.dialog(for: .init(), among: ["origin"])
        #expect(empty.buttons.last?.isEnabled == false)
        #expect(empty.terminal.first == .command(["remote", "add", "name", "url"]))

        let taken = work.branch.dialog(for: .init(name: "origin", url: "a"), among: ["origin"])
        #expect(taken.buttons.last?.isEnabled == false)
        #expect(taken.note?.plain == "origin is already a remote.")

        let ready = work.branch.dialog(for: .init(name: " fork ", url: "a", pushURL: "b"), among: ["origin"])
        #expect(ready.buttons.last?.isEnabled == true)
        #expect(ready.terminal == [
            .command(["remote", "add", "fork", "a"]),
            .command(["remote", "set-url", "--push", "fork", "b"]),
            .command(["fetch", "fork"]),
        ])
    }

    @Test func theAddButtonUsesWhatsTypedWhenItsPressedNotWhenItWasMade() async throws {
        let work = try await worktree()
        let source = try await Fixture.repository("basic")
        work.branch.remoteDraft = .init(name: "fork", url: "/")
        let draft = try #require(work.branch.remoteDraft)
        let early = try #require(work.branch.dialog(for: draft, among: ["origin"]).buttons.last)
        #expect(early.isEnabled)
        work.branch.remoteDraft?.url = source
        early.action()
        await settled(work)
        #expect(try await git("config", "remote.fork.url", in: work.path) == source)
    }

    // MARK: The menu in place

    func titles(_ entries: [RefMenu.Entry]) -> [String] {
        entries.compactMap { entry in
            switch entry {
            case let .command(title, _, _, _, _): title.plain
            case let .submenu(title, _, _, _): title.plain
            default: nil
            }
        }
    }

    @Test func theMenuForTheCurrentBranchsRowUsesWhatsKnown() async throws {
        let work = try await worktree()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("HistoryActionsTests." + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let row = try #require((0..<work.model.rowCount).first { work.model.commit(atRow: $0) == changeTheApp })
        let entries = work.model.menuEntries(forRow: row, badge: nil, pasteboard: pasteboard) { _, _ in }
        #expect(titles(entries).prefix(3) == ["Pull", "Push", "Fetch"])
    }

    @Test func theMenuForAnotherBranchKnowsHowItStands() async throws {
        let work = try await worktree()
        let row = try #require((0..<work.model.rowCount).first { work.model.commit(atRow: $0) == addNotes })
        let entries = work.model.menuEntries(forRow: row, badge: nil) { _, _ in }
        #expect(titles(entries).prefix(3) == ["Check out", "Merge origin/feature into main…", "Rebase main onto origin/feature…"])
        #expect(titles(entries).contains("Cherry-pick into main"))
    }

    /// A badge for a branch on two remotes asks which to check out from, until
    /// there's a branch here of its name, which either would check out
    /// (decision 135).
    @Test func aBadgeForTwoRemotesBranchesAsksWhichToCheckOutFrom() async throws {
        let work = try await worktree()
        try await git("update-ref", "refs/remotes/upstream/feature", addNotes.hex, in: work.path)
        await changedBehindItsBack(work)
        let row = try #require((0..<work.model.rowCount).first { work.model.commit(atRow: $0) == addNotes })
        let badge = try #require(work.model.rowContent(row).badges.first)
        #expect(work.model.rowContent(row).badges.count == 1)
        #expect(badge.remoteRefs == [originFeature, "refs/remotes/upstream/feature"])
        let entries = work.model.menuEntries(forRow: row, badge: badge) { _, _ in }
        #expect(titles(entries).first == "Check out from")
        #expect(!titles(entries).contains("Check out"))
        // Away from the badge, the row asks the same.
        #expect(titles(work.model.menuEntries(forRow: row, badge: nil) { _, _ in }).first == "Check out from")

        try await git("branch", "--no-track", "feature", addTheApp.hex, in: work.path)
        await changedBehindItsBack(work)
        let row2 = try #require((0..<work.model.rowCount).first { work.model.commit(atRow: $0) == addNotes })
        let badge2 = try #require(work.model.rowContent(row2).badges.first)
        let entries2 = work.model.menuEntries(forRow: row2, badge: badge2) { _, _ in }
        #expect(titles(entries2).first == "Check out")
        #expect(!titles(entries2).contains("Check out from"))
    }

    @Test func aCommitOnHeadsLineHasNothingToCherryPick() async throws {
        let work = try await worktree()
        let row = try #require((0..<work.model.rowCount).first { work.model.commit(atRow: $0) == addTheApp })
        #expect(work.model.headContains(row: row) == true)
        #expect(!titles(work.model.menuEntries(forRow: row, badge: nil) { _, _ in }).contains("Cherry-pick into main"))
    }

    @Test func theRowForUncommittedChangesOffersToStashOrDiscardThem() async throws {
        let work = try await worktree()
        try write("mine\n", to: "README.md", in: work)
        await changedBehindItsBack(work)
        #expect(titles(work.model.menuEntries(forRow: try #require(work.model.workingTreeRow), badge: nil) { _, _ in }) == ["Stash changes", "Discard all changes…"])
    }

    @Test func aBranchInTheRefsCardHasTheSameRows() async throws {
        let work = try await worktree()
        let entries = work.model.menuEntries(
            forBranch: originFeature,
            tip: addNotes,
            delete: HistoryMenu.Delete(title: "Delete from remote…", isEnabled: true) {}
        ) { _, _ in }
        #expect(titles(entries).prefix(3) == ["Check out", "Merge origin/feature into main…", "Rebase main onto origin/feature…"])
        #expect(titles(entries).last == "Delete from remote…")
    }
}
