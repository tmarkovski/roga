import Foundation
import GitCore
import GitRunner
import HistoryUI
import MenuUI
@testable import RepositoryEngine
import TestSupport
import Testing
@testable import RogaUI

/// Changing a jj workspace from the window, through jj: the Working Copy
/// panel's files, a diff's hunks, the message box, the push button and the
/// Operation Log (decision 142).
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJEditingTests {
    /// A window's model of the workspace at `folder`, with the row for the
    /// working copy selected and its files listed.
    func model(in folder: String) async throws -> RepositoryModel {
        let session = try await RepositorySession.open(containing: folder, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: folder, fetchesByItself: { false }, drafts: .none)
        await model.appear()
        model.selectRow(0)
        await model.selectedChanges.loading?.value
        return model
    }

    /// Waits for what the branch row runs, then reads history and the files
    /// again, as the window would once it noticed.
    func settled(_ model: RepositoryModel) async {
        await model.branch.running?.value
        await model.check?.value
        await model.load()
        model.selectedChanges.refresh()
        await model.selectedChanges.loading?.value
    }

    /// A file of the working copy, and the group it's listed in.
    func file(_ path: String, in model: RepositoryModel) throws -> (DiffFile, WorktreeChanges.Group) {
        let loaded = try #require(model.selectedChanges.loaded)
        let group = try #require(SelectedChanges.groups.first { group in loaded[group].contains { $0.path == path } })
        return (try #require(loaded[group].first { $0.path == path }), group)
    }

    func hunkHeaders(_ changes: SelectedChanges) throws -> [Int] {
        let patch = try #require(changes.selectedFile.shownPatch)
        return patch.lines.indices.filter { patch.lines[$0].kind == .hunkHeader }
    }

    @Test func squashingAFileAsksAboutTheAgentFirst() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let (file, group) = try file("new.txt", in: model)
        #expect(SelectedChanges.jjCanEdit(file, in: group))

        model.selectedChanges.jjSquash(file, in: group)
        await model.branch.running?.value
        // The agent's working copy is on the parent, which this rewrites.
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.workspaces == ["agent"])
        #expect(model.dialog?.id == "jjEdit")
        #expect(try await repository.jj("file", "list", "--ignore-working-copy", "--revision=@-").contains("new.txt") == false)

        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.jjEdits.pending == nil)
        #expect(try await repository.jj("file", "list", "--ignore-working-copy", "--revision=@-").contains("new.txt"))
        #expect(try await repository.log("@-", "description") == "parent\n")
        // f.txt's edits stay in the working copy.
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@", "f.txt") == JJRepository.editedLines)
    }

    @Test func cancellingTheQuestionChangesNothing() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let operations = try repository.operationCount()
        let (file, group) = try file("new.txt", in: model)
        model.selectedChanges.jjSquash(file, in: group)
        await model.branch.running?.value
        #expect(model.jjEdits.pending != nil)
        model.dialog?.dismiss()
        #expect(model.jjEdits.pending == nil)
        #expect(model.dialog == nil)
        #expect(try repository.operationCount() == operations)
    }

    @Test func splittingAHunkTakesTheBoxsMessage() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let changes = model.selectedChanges
        let (file, group) = try file("f.txt", in: model)
        changes.select(file, in: group)
        await changes.selectedFile.loading?.value
        let headers = try hunkHeaders(changes)
        #expect(headers.count == 2)
        #expect(changes.hunkStage == nil)
        #expect(changes.hunkUnstage == nil)
        #expect(changes.hunkSquash != nil)
        #expect(changes.hunkDiscard != nil)

        model.composer.message = "The first hunk"
        let split = try #require(changes.hunkSplit)
        split(headers[0])
        await settled(model)
        #expect(model.branch.failure == nil)
        // The hunk went into a change of its own, under the rest.
        #expect(try await repository.log("@-", "description") == "The first hunk\n")
        let firstHunk = JJRepository.baseLines.replacingOccurrences(of: "line 2\n", with: "line 2 changed\n")
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@-", "f.txt") == firstHunk)
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@", "f.txt") == JJRepository.editedLines)
        #expect(model.composer.message == "")
    }

    @Test func discardingAHunkTakesItOutOfTheFile() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let changes = model.selectedChanges
        let (file, group) = try file("f.txt", in: model)
        changes.select(file, in: group)
        await changes.selectedFile.loading?.value
        let discard = try #require(changes.hunkDiscard)
        discard(try hunkHeaders(changes)[1])
        await settled(model)
        #expect(model.branch.failure == nil)
        let firstHunk = JJRepository.baseLines.replacingOccurrences(of: "line 2\n", with: "line 2 changed\n")
        #expect(try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8) == firstHunk)
    }

    @Test func committingThenMovingTheBookmarkAndPushing() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let composer = model.composer
        // The working copy has no description, so Commit wants one.
        #expect(composer.placeholder == "Description")
        #expect(!composer.action.isEnabled)
        #expect(composer.canStartChange)
        #expect(composer.chip == nil)
        // feature is on the parent, and origin doesn't have it.
        #expect(model.jjPushChoices.map(\.title) == ["Push feature"])

        composer.message = "Edit f and add new"
        #expect(composer.action == CommitComposer.Action(title: "Commit", isEnabled: true))
        composer.commit()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(composer.message == "")
        #expect(try await repository.log("@-", "description") == "Edit f and add new\n")
        #expect(try await repository.log("@", "empty") == "true")

        let committed = try await repository.log("@-", "commit_id")
        let choices = model.jjPushChoices
        #expect(choices.map { $0.push.move?.commit.hex } == [nil, committed])
        #expect(choices.last?.title.hasPrefix("Move feature to ") == true)
        model.branch.push(try #require(choices.last).push)
        await settled(model)
        #expect(model.branch.failure == nil)
        let pushed = try await TestGit.make().text(GitCommand("rev-parse", "refs/heads/feature", in: repository.origin))
        #expect(pushed == committed)
        // There's nothing left to push.
        #expect(model.jjPushChoices.isEmpty)
    }

    /// `↑` offers a new bookmark for a parent no bookmark is on, and the
    /// popover refuses a name that's taken before jj does (decision 146).
    @Test func pushingTheParentUnderANewBookmark() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        // feature is already on the parent.
        #expect(model.jjNewBookmark == nil)

        model.composer.message = "Edit f and add new"
        model.composer.commit()
        await settled(model)
        #expect(model.branch.failure == nil)
        let committed = try await repository.log("@-", "commit_id")
        let offer = try #require(model.jjNewBookmark)
        #expect(offer.commit.hex == committed)
        #expect(offer.remote == "origin")
        #expect(offer.taken.isSuperset(of: ["feature", "main"]))

        model.branch.startNewBookmark()
        #expect(model.branch.newBookmark == offer)
        #expect(model.branch.pushNewBookmark(named: "feature") == "A bookmark named feature already exists.")
        #expect(model.branch.newBookmark == offer)
        #expect(model.branch.pushNewBookmark(named: "review") == nil)
        #expect(model.branch.newBookmark == nil)
        await settled(model)
        #expect(model.branch.failure == nil)
        let pushed = try await TestGit.make().text(GitCommand("rev-parse", "refs/heads/review", in: repository.origin))
        #expect(pushed == committed)
        #expect(try await repository.log("review", "commit_id") == committed)
        // feature stays where it was.
        #expect(try await repository.log("feature", "commit_id") == repository.commits["parent"])
        #expect(model.jjNewBookmark == nil)
    }

    /// A fetch that moves a tracked `main` past the working copy's parent
    /// leaves no bookmark there, but the parent is on the trunk, which jj
    /// won't rewrite, so `↑` doesn't offer to push it under a new bookmark
    /// (decision 148).
    @Test func aParentTheTrunkMovedPastGetsNoNewBookmark() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("bookmark", "track", "main", "--remote", "origin")
        try await repository.jj("new", "main")
        let model = try await model(in: repository.main)
        await model.refRelationsUpdate?.value
        let base = try #require(repository.commits["base"])
        let baseID = try #require(ObjectID(hex: base))
        #expect(model.history?.jj?.workspace(at: repository.main)?.immutableParents == [baseID])
        // main is on the parent.
        #expect(model.jjNewBookmark == nil)

        try await repository.pushToOrigin("from elsewhere")
        model.branch.fetch()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.jjPullChoice?.count == 1)
        #expect(try await repository.log("main", "commit_id") != base)
        #expect(model.jjNewBookmark == nil)
    }

    /// Fetch works in a jj workspace, which is never on a branch, and `↓`
    /// then rebases the working copy onto what came in (decision 148).
    @Test func fetchingThenRebasingOntoTheTrunk() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        await model.refRelationsUpdate?.value
        #expect(model.branch.status == nil)
        #expect(model.branch.fetchRemote == "origin")
        #expect(model.branch.fetchHelp().hasSuffix("jj git fetch --remote origin"))
        #expect(model.jjPullChoice == nil)

        let pushed = try await repository.pushToOrigin("from elsewhere")
        model.branch.fetch()
        await settled(model)
        #expect(model.branch.failure == nil)
        let pull = try #require(model.jjPullChoice)
        #expect(pull.count == 1)
        #expect(pull.name == "main@origin")
        #expect(pull.help == "Rebase onto main@origin, which has 1 change the working copy doesn't\njj rebase --branch @ --destination main@origin")
        #expect(model.branch.pullHelp == pull.help)
        #expect(JJPullChoice.menuTitle(pull, inMenuBar: true) == "Rebase onto main@origin")
        #expect(JJPullChoice.menuTitle(nil, inMenuBar: true) == "Rebase onto Trunk")
        #expect(JJPullChoice.menuTitle(nil, inMenuBar: false) == "Rebase onto trunk")

        model.branch.pull()
        await model.branch.running?.value
        // The agent's working copy is on the parent, which this moves.
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.workspaces == ["agent"])
        #expect(pending.words.action == .rebasingOntoTrunk)
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("feature-", "commit_id") == pushed)
        #expect(model.jjPullChoice == nil)
    }

    /// A bookmark whose remote copy jj doesn't track offers to track it, in
    /// its menu, and tracking moves it up to that copy (decision 148).
    @Test func aBookmarksMenuTracksItsRemoteCopy() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let pushed = try await repository.pushToOrigin("from elsewhere")
        model.branch.fetch()
        await settled(model)
        let baseHex = try #require(repository.commits["base"])
        let base = try #require(ObjectID(hex: baseHex))

        let entries = model.menuEntries(forBranch: "refs/heads/main", tip: base, delete: nil, showWorktree: { _, _ in })
        let track = entries.compactMap { entry -> (String, () -> Void)? in
            guard case .command(let title, _, let isEnabled, _, let action) = entry, isEnabled else { return nil }
            return title.plain.hasPrefix("Track") ? (title.plain, action) : nil
        }
        #expect(track.map(\.0) == ["Track main@origin"])
        // The remote's copy offers the same, on its own badge or row.
        #expect(model.trackChoices(for: "refs/remotes/origin/main").map(\.title) == ["main@origin"])
        // A bookmark no remote has has nothing to track.
        #expect(model.trackChoices(for: "refs/heads/feature").isEmpty)

        try #require(track.first).1()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("main", "commit_id") == pushed)
        #expect(model.trackChoices(for: "refs/heads/main").isEmpty)
    }

    @Test func anEmptyWorkingCopyKeepsItsRowToBeDescribed() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        model.composer.message = "Edit f and add new"
        model.composer.commit()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "empty") == "true")

        // The new working copy still has its row, which stays selected, so
        // the box is there to describe it.
        #expect(model.showsWorkingTreeRow)
        #expect(model.rowContent(0).subject == "No changed files")
        #expect(model.selectedChanges.isSelected)
        #expect(model.composer.message == "")
        // There's nothing in it to move or take back.
        #expect(!model.selectedChanges.canDiscardEverything())
        let enabled = model.menuEntries(forRow: 0, badge: nil, showWorktree: { _, _ in }).compactMap { entry -> String? in
            guard case .command(let title, _, let isEnabled, _, _) = entry, isEnabled else { return nil }
            return title.plain
        }
        #expect(enabled == ["New change"])

        model.composer.message = "Plan the next step"
        #expect(model.composer.canDescribe)
        model.composer.describe()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "description") == "Plan the next step\n")
        #expect(model.rowContent(0).subject == "Plan the next step")
        #expect(model.rowContent(0).body == "· no changed files")
        // Committing it would only make an empty change, but a new one can
        // start on top of it.
        #expect(!model.composer.action.isEnabled)
        #expect(model.composer.canStartChange)
    }

    @Test func revertingFromTheOperationLogTakesADescribeBack() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        model.composer.message = "Described"
        #expect(model.composer.canDescribe)
        model.composer.describe()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "description") == "Described\n")
        #expect(model.composer.message == "")
        #expect(model.composer.placeholder == "Described")

        model.showOperationLog()
        await model.readingOperationLog?.value
        guard case .loaded(let operations) = model.operationLog, let latest = operations.first(where: { !$0.isSnapshot }) else {
            Issue.record("The log didn't load: \(String(describing: model.operationLog))")
            return
        }
        // Roga's own options aren't shown.
        let command = try #require(latest.command.map(JJOperation.shownCommand))
        #expect(command.contains("describe"))
        #expect(!command.contains("--no-pager"))
        #expect(!command.contains("--color"))
        #expect(model.canRevert(latest))
        #expect(!model.canRevert(try #require(operations.last)))

        model.revert(latest)
        #expect(model.operationLog == nil)
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "description") == "")
    }

    @Test func aStaleWorkspaceSaysSoAndUpdates() async throws {
        let repository = try await JJRepository.makeForEditing()
        let main = try await model(in: repository.main)
        main.jjEdits.run(.squashEverything, .squash)
        await main.branch.running?.value
        #expect(main.jjEdits.pending?.workspaces == ["agent"])
        main.jjEdits.confirm()
        await settled(main)
        #expect(main.branch.failure == nil)
        // This window sees it too, for the agent's tab, from the agent's git
        // HEAD, read through the relative gitdir jj's worktree has.
        let agentHead = try await TestGit.make().text(GitCommand("rev-parse", "HEAD", in: repository.agent))
        #expect(JJWorkspace.gitHead(inWorktree: repository.agent) == ObjectID(hex: agentHead))
        #expect(main.history?.jj?.workspace(at: repository.agent)?.isStale == true)
        #expect(main.history?.jj?.workspace(at: repository.main)?.isStale == false)

        let agent = try await model(in: repository.agent)
        #expect(agent.workspaceIsStale)
        #expect(agent.composer.isStale)
        #expect(agent.composer.canUpdateStale)
        // jj would refuse anything else here.
        #expect(!agent.composer.action.isEnabled)
        #expect(!agent.selectedChanges.canRunJJEdit)
        #expect(agent.jjPushChoices.isEmpty)

        agent.composer.updateStaleWorkingCopy()
        await settled(agent)
        #expect(agent.branch.failure == nil)
        #expect(!agent.workspaceIsStale)
        #expect(!agent.composer.isStale)
        // jj records an operation as it moves the agent's git HEAD, so this
        // window reads history again when it hears that refs moved on disk.
        main.refsChangedOnDisk(asNewAs: 1)
        await main.diskLook?.value
        await main.load()
        #expect(main.history?.jj?.workspace(at: repository.agent)?.isStale == false)
        // "agent work" is described, so it can be committed now.
        #expect(agent.composer.action.isEnabled)
    }

    /// Abandoning the agent's working copy from the first workspace gives the
    /// agent a new one on the same parent, so git's `HEAD` there stays as it
    /// was and Roga can't tell it's stale. Once jj refuses there, the window
    /// goes by that until the files are updated (decision 152).
    @Test func jjsRefusalSaysAWorkspaceIsStaleWhereRogaCouldntTell() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("abandon", "agent@")
        try repository.write("not recorded yet\n", to: "late.txt", in: repository.agent)
        let agent = try await model(in: repository.agent)
        #expect(!agent.workspaceIsStale)

        agent.jjEdits.run(.describe("agent work, again"), .describe)
        await settled(agent)
        let failure = try #require(agent.branch.failure)
        #expect(failure.title == "Can't describe the change")
        #expect(failure.summary == BranchModel.staleSummary)
        #expect(failure.message.contains("The working copy is stale"))
        #expect(agent.workspaceIsStale)
        #expect(agent.composer.isStale)
        #expect(agent.composer.canUpdateStale)
        // jj would refuse anything else here.
        #expect(!agent.composer.action.isEnabled)
        #expect(!agent.selectedChanges.canRunJJEdit)
        #expect(agent.jjPushChoices.isEmpty)
        // Reading history again changes nothing, since jj hasn't updated the
        // files.
        await agent.load()
        #expect(agent.workspaceIsStale)

        agent.branch.failure = nil
        agent.composer.updateStaleWorkingCopy()
        await settled(agent)
        #expect(agent.branch.failure == nil)
        #expect(!agent.workspaceIsStale)
        #expect(!agent.composer.isStale)
        // Updating kept the file jj hadn't recorded, in the change the agent
        // was working on, which comes back with it.
        #expect(try await repository.log(#"files("late.txt")"#, "description") == "agent work\n")
        #expect(!FileManager.default.fileExists(atPath: repository.agent + "/late.txt"))
    }

    /// Updating the files anywhere else, as in a terminal, rewrites jj's
    /// record of them, which the window sees the next time it reads history
    /// (decision 152).
    @Test func updatingTheFilesElsewhereEndsWhatJJsRefusalSaid() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("abandon", "agent@")
        let agent = try await model(in: repository.agent)
        agent.jjEdits.run(.new, .new)
        await settled(agent)
        #expect(agent.workspaceIsStale)

        try await repository.jj("workspace", "update-stale", in: repository.agent)
        // As the window hears from the session once the files change.
        agent.filesChangedOnDisk(asNewAs: 1)
        #expect(!agent.workspaceIsStale)
    }

    @Test func rogasOwnOptionsArentShownInTheLog() {
        let config = "/var/folders/x/T/roga-jj-1/config.toml"
        #expect(JJOperation.shownCommand("jj --no-pager --color=never --config-file \(config) squash --tool roga --keep-emptied") == "jj squash --keep-emptied")
        #expect(JJOperation.shownCommand("jj --no-pager --color=never --config-file '\(config)' split --tool roga -m 'a b'") == "jj split -m 'a b'")
        // As jj records them, quoted.
        #expect(JJOperation.shownCommand("jj --no-pager '--color=never' --config-file \(config) diffedit --revision @ --tool roga") == "jj diffedit --revision @")
        // The git a push runs, which jj quotes as it records it.
        #expect(JJOperation.shownCommand(#"jj --no-pager '--color=never' --config 'git.executable-path="/opt/homebrew/bin/git"' git push --remote origin --bookmark 'exact:feature'"#) == "jj git push --remote origin --bookmark 'exact:feature'")
        #expect(JJOperation.shownCommand("jj describe -m x") == "jj describe -m x")
    }

    /// Roga names a file by `root-file:"…"`, so jj reads it exactly, and the
    /// log shows its path as someone would type it.
    @Test func theLogShowsFilesByTheirPaths() {
        // As jj 0.48 records them.
        #expect(JJOperation.shownCommand(#"jj --no-pager '--color=never' restore 'root-file:"plain.txt"'"#) == "jj restore plain.txt")
        #expect(JJOperation.shownCommand(#"jj --no-pager '--color=never' restore 'root-file:"a b.txt"'"#) == "jj restore 'a b.txt'")
        #expect(JJOperation.shownCommand(#"jj --no-pager '--color=never' restore 'root-file:"it\'s.txt"'"#) == #"jj restore 'it'\''s.txt'"#)
        #expect(JJOperation.shownCommand(#"jj split -m x 'root-file:"src/a.swift"' 'root-file:"src/b.swift"'"#) == "jj split -m x src/a.swift src/b.swift")
        // What Roga escapes in a name.
        #expect(JJOperation.filesetPath(#"say \"hi\\there\x09.txt"#) == "say \"hi\\there\t.txt")
        let tricky = "a \"b\"\\c\u{1}.txt"
        let fileset = JJWriter.fileset(tricky)
        #expect(JJOperation.filesetPath(String(fileset.dropFirst("root-file:\"".count).dropLast())) == tricky)
    }
}
