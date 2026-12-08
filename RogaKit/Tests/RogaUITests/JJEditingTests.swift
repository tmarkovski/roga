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
        #expect(pending.workspaces.map(\.name) == ["agent"])
        #expect(model.dialog?.id == "jjEdit")
        #expect(try await repository.jj("file", "list", "--ignore-working-copy", "--revision=@-").contains("new.txt") == false)
        // It says what happens to the agent's files, and shows what runs
        // there before and after the squash (decision 163).
        let dialog = model.jjEdits.dialog(for: pending)
        #expect(dialog.title == "Update agent's working copy?")
        #expect(dialog.message?.plain == "agent's working copy is on top of the change this rewrites, so jj will move it onto the new one. Edits made there are recorded first, and then its files are updated to match.")
        let agent = JJEdits.shownFolder(pending.workspaces[0].root)
        #expect(dialog.terminal == [
            .program(ProgramCommand("jj", ["-R", agent, "util", "snapshot"])),
            .program(ProgramCommand("jj", JJEdit.squash(.files(["new.txt"])).shownArguments)),
            .program(ProgramCommand("jj", ["-R", agent, "workspace", "update-stale"])),
        ])

        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.jjEdits.pending == nil)
        #expect(try await repository.jj("file", "list", "--ignore-working-copy", "--revision=@-").contains("new.txt"))
        #expect(try await repository.log("@-", "description") == "parent\n")
        // f.txt's edits stay in the working copy.
        #expect(try await repository.jj("file", "show", "--ignore-working-copy", "--revision=@", "f.txt") == JJRepository.editedLines)
        // The agent's files were updated too, so jj runs there.
        try await repository.jj("status", in: repository.agent)
        #expect(try String(contentsOfFile: repository.agent + "/new.txt", encoding: .utf8) == "brand new\n")
    }

    @Test func aFolderInACommandIsShownFromHomeUnlessItNeedsQuoting() {
        let home = NSHomeDirectory()
        #expect(JJEdits.shownFolder(home + "/src/app-agent") == "~/src/app-agent")
        #expect(JJEdits.shownFolder(home + "/My Repos/app") == home + "/My Repos/app")
        #expect(JJEdits.shownFolder("/opt/work/app") == "/opt/work/app")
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
        #expect(pending.workspaces.map(\.name) == ["agent"])
        #expect(pending.words.action == .rebasingOntoTrunk)
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("feature-", "commit_id") == pushed)
        #expect(model.jjPullChoice == nil)
    }

    /// Once the working copy's change merges into the trunk, as a pull
    /// request does, `↓` starts a new change on the trunk, since a rebase
    /// would move nothing and leave `↓` where it was (decision 148).
    @Test func pullingOntoATrunkThatHasTheWorkingCopyStartsANewChange() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("describe", "--message=work")
        let work = try await repository.log("@", "commit_id")
        _ = try await TestGit.make().run(GitCommand("push", "--quiet", "origin", work + ":refs/heads/work", in: repository.main))
        let merge = try await repository.mergeOnOrigin("work", message: "Merge work")
        // An agent fetches in its own workspace, which leaves this one's
        // working copy on the change that merged. A fetch here would have jj
        // start a new change on top of it.
        try await repository.jj("git", "fetch", "--remote", "origin", in: repository.agent)
        let model = try await model(in: repository.main)
        await model.refRelationsUpdate?.value
        #expect(try await repository.log("@", "commit_id") == work)

        let pull = try #require(model.jjPullChoice)
        #expect(pull.startsNewChange)
        #expect(pull.count == 1)
        #expect(pull.help == "Start a new change on main@origin, which already has the working copy\njj new main@origin")
        #expect(model.branch.pullHelp == pull.help)
        #expect(JJPullChoice.menuTitle(pull, inMenuBar: true) == "New Change on main@origin")
        #expect(JJPullChoice.menuTitle(pull, inMenuBar: false) == "New change on main@origin")

        model.branch.pull()
        await settled(model)
        #expect(model.jjEdits.pending == nil)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Started a new change on main@origin")
        #expect(try await repository.log("@-", "commit_id") == merge)
        #expect(try await repository.log("@", "empty") == "true")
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

    /// History's row for a commit.
    func row(of commit: String?, in model: RepositoryModel) throws -> Int {
        let id = try #require(commit.flatMap { ObjectID(hex: $0) })
        return try #require((0..<model.rowCount).first { model.commit(atRow: $0) == id })
    }

    /// The rows of a menu that can run now, by their titles.
    func enabledCommands(_ entries: [RefMenu.Entry]) -> [(title: String, action: () -> Void)] {
        entries.compactMap { entry in
            guard case .command(let title, _, let isEnabled, _, let action) = entry, isEnabled else { return nil }
            return (title.plain, action)
        }
    }

    /// Double-clicking a bookmark, on its badge or its row in the refs panel,
    /// starts a new change where it is, and the working copy's files stay in
    /// their change (decision 149).
    @Test func doubleClickingABookmarkStartsANewChangeThere() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let edited = try await repository.log("@", "change_id")

        model.checkOut(ref: "refs/heads/main") { _, _ in }
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Started a new change on main")
        #expect(try await repository.log("@-", "commit_id") == repository.commits["base"])
        #expect(try await repository.log("@", "empty") == "true")
        #expect(try String(contentsOfFile: repository.main + "/f.txt", encoding: .utf8) == JJRepository.baseLines)
        #expect(try await repository.log(edited, "empty") == "false")
        #expect(model.history?.jj?.visibleHeads.contains(try #require(ObjectID(hex: try await repository.log(edited, "commit_id")))) == true)
    }

    /// Double-clicking a row starts a new change on it, named by its
    /// bookmark, except on the change the working copy is on, and on another
    /// workspace's working copy (decision 149).
    @Test func doubleClickingARowStartsANewChangeOnIt() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let edited = try await repository.log("@", "commit_id")

        for commit in ["parent", "agent work"] {
            model.goToRow(try row(of: repository.commits[commit], in: model)) { _, _ in }
            await settled(model)
            #expect(try await repository.log("@", "commit_id") == edited, "\(commit)")
        }

        model.goToRow(try row(of: repository.commits["base"], in: model)) { _, _ in }
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Started a new change on main")
        #expect(try await repository.log("@-", "commit_id") == repository.commits["base"])
    }

    /// A change's menu offers a new change on it and editing it, only where
    /// jj lets it be rewritten, and neither on another workspace's working
    /// copy. Editing moves the working copy into it (decision 149).
    @Test func aChangesMenuStartsANewChangeOrEditsIt() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let edited = try await repository.log("@", "change_id")
        func titles(_ commit: String) throws -> [String] {
            let entries = model.menuEntries(forRow: try row(of: repository.commits[commit], in: model), badge: nil) { _, _ in }
            return enabledCommands(entries).map(\.title).filter { $0.hasPrefix("New change") || $0.hasPrefix("Edit") }
        }
        // main is on the trunk.
        #expect(try titles("base") == ["New change on main"])
        // The working copy is on the parent.
        #expect(try titles("parent") == ["Edit this change"])
        #expect(try titles("agent work").isEmpty)
        // A bookmark's row in the refs panel, as its badge.
        let parentID = try #require(repository.commits["parent"].flatMap { ObjectID(hex: $0) })
        let feature = model.menuEntries(forBranch: "refs/heads/feature", tip: parentID, delete: nil) { _, _ in }
        #expect(enabledCommands(feature).map(\.title).filter { $0.hasPrefix("New change") || $0.hasPrefix("Edit") } == ["Edit this change"])

        let entries = model.menuEntries(forRow: try row(of: repository.commits["parent"], in: model), badge: nil) { _, _ in }
        try #require(enabledCommands(entries).first { $0.title == "Edit this change" }).action()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished?.hasPrefix("Editing ") == true)
        #expect(try await repository.log("@", "commit_id") == repository.commits["parent"])
        #expect(try String(contentsOfFile: repository.main + "/p.txt", encoding: .utf8) == "from the parent\n")
        // The files that were in the working copy stay in their change, on top.
        #expect(try await repository.log(edited, "parents.map(|p| p.commit_id()).join(\",\")") == repository.commits["parent"])
        #expect(try await repository.log(edited, "empty") == "false")
    }

    /// A change's menu rebases what the working copy is on onto it, but not
    /// onto a change the working copy's parent has, the parent itself, or a
    /// workspace's working copy. It asks first when it moves another
    /// workspace's working copy (decision 151).
    @Test func aChangesMenuRebasesTheWorkingCopyOntoIt() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("new", "--no-edit", "main", "--message=other")
        let other = try await repository.log("description(exact:\"other\\n\")", "commit_id")
        try await repository.jj("bookmark", "create", "side", "--revision=" + other)
        let model = try await model(in: repository.main)
        func rebaseTitles(_ commit: String?) throws -> [String] {
            let entries = model.menuEntries(forRow: try row(of: commit, in: model), badge: nil) { _, _ in }
            return enabledCommands(entries).map(\.title).filter { $0.hasPrefix("Rebase") }
        }
        // main is under the parent, and the agent's working copy is on it.
        #expect(try rebaseTitles(repository.commits["base"]).isEmpty)
        #expect(try rebaseTitles(repository.commits["parent"]).isEmpty)
        #expect(try rebaseTitles(repository.commits["agent work"]).isEmpty)
        #expect(try rebaseTitles(other) == ["Rebase onto side"])

        // From the bookmark's row in the refs panel.
        let otherID = try #require(ObjectID(hex: other))
        let side = model.menuEntries(forBranch: "refs/heads/side", tip: otherID, delete: nil) { _, _ in }
        try #require(enabledCommands(side).first { $0.title == "Rebase onto side" }).action()
        await model.branch.running?.value
        // The agent's working copy is on the parent, which this moves.
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.workspaces.map(\.name) == ["agent"])
        #expect(pending.edits == [.rebase(onto: other)])
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Rebased onto side")
        #expect(try await repository.log("feature-", "commit_id") == other)
        // The working copy's files came along.
        #expect(try String(contentsOfFile: repository.main + "/new.txt", encoding: .utf8) == "brand new\n")
        #expect(try rebaseTitles(other).isEmpty)
    }

    /// With the working copy on the trunk's change, which jj won't rewrite,
    /// a rebase is only offered onto a change on top of it, which moves only
    /// the working copy (decision 151).
    @Test func aRebaseLeavesTheTrunkWhereItIs() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("bookmark", "track", "main", "--remote", "origin")
        let pushed = try #require(ObjectID(hex: try await repository.pushToOrigin("from elsewhere")))
        try await repository.jj("git", "fetch")
        try await repository.jj("new", "main")
        try await repository.jj("new", "--no-edit", "main", "--message=on top")
        let model = try await model(in: repository.main)
        #expect(model.history?.jj?.workspace(at: repository.main)?.immutableParents == [pushed])
        let onTop = try #require(ObjectID(hex: try await repository.log("description(exact:\"on top\\n\")", "commit_id")))
        let parent = try #require(repository.commits["parent"].flatMap { ObjectID(hex: $0) })
        // The parent is beside the trunk, so jj would have to move the trunk.
        #expect(!model.canRebase(onto: parent))
        #expect(model.canRebase(onto: onTop))
    }

    /// A change's menu makes a bookmark on it, the trunk's change too, from a
    /// popover that refuses a name that's taken, and moves a bookmark there
    /// from somewhere else, backwards too. Undo takes back each, and neither
    /// rewrites a change (decision 158).
    @Test func aChangesMenuMakesOrMovesABookmark() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let base = try #require(repository.commits["base"])
        let parent = try #require(repository.commits["parent"])
        func menu(_ commit: String) throws -> [RefMenu.Entry] {
            model.menuEntries(forRow: try row(of: commit, in: model), badge: nil) { _, _ in }
        }
        func moveRows(_ commit: String) throws -> [(title: String, action: () -> Void)] {
            for case let .submenu(title, _, true, rows) in try menu(commit) where title.plain == "Move bookmark here" {
                return enabledCommands(rows)
            }
            return []
        }

        // main is on the trunk's change, which jj won't rewrite.
        try #require(enabledCommands(try menu(base)).first { $0.title == "New bookmark here…" }).action()
        let start = try #require(model.branch.bookmarkHere)
        #expect(start.commit.hex == base)
        #expect(start.shownArguments(named: "release") == ["bookmark", "create", "release", "-r", String(base.prefix(12))])
        #expect(model.branch.createBookmarkHere(named: "feature") == "A bookmark named feature already exists.")
        #expect(model.branch.bookmarkHere != nil)
        #expect(model.branch.createBookmarkHere(named: "release") == nil)
        #expect(model.branch.bookmarkHere == nil)
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished?.hasPrefix("Created release on ") == true)
        #expect(try await repository.log("release", "commit_id") == base)
        #expect(try await repository.log("main", "commit_id") == base)

        let undoCreating = try #require(model.branch.undoFinished)
        #expect(undoCreating.help == "Delete release")
        undoCreating.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Deleted release")
        #expect(!(try await repository.jj("bookmark", "list")).contains("release"))

        // Every bookmark that's somewhere else can move there, the trunk's too.
        #expect(try moveRows(base).map(\.title) == ["feature"])
        #expect(try moveRows(parent).map(\.title) == ["main"])
        try #require(try moveRows(base).first).action()
        await settled(model)
        #expect(model.jjEdits.pending == nil)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished?.hasPrefix("Moved feature to ") == true)
        #expect(try await repository.log("feature", "commit_id") == base)
        // The parent's change stays where it was, and so does the agent's.
        #expect(try await repository.log(parent, "description") == "parent\n")
        #expect(try await repository.log("@-", "commit_id", in: repository.agent) == parent)

        let undoMoving = try #require(model.branch.undoFinished)
        #expect(undoMoving.help == "Move feature back")
        undoMoving.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Moved feature back")
        #expect(try await repository.log("feature", "commit_id") == parent)
    }

    /// A bookmark's menu deletes it, after asking, and pushes the deletion to
    /// the remote whose copy jj tracks. Its change stays, and the trunk's
    /// bookmark has no Delete (decision 151).
    @Test func deletingABookmarkDeletesItOnItsRemoteToo() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("git", "push", "--remote", "origin", "--bookmark", "exact:feature")
        try await repository.jj("bookmark", "create", "scratch", "--revision=main")
        let model = try await model(in: repository.main)
        let parent = try #require(repository.commits["parent"].flatMap { ObjectID(hex: $0) })
        let base = try #require(repository.commits["base"].flatMap { ObjectID(hex: $0) })
        func deleteRow(_ name: String, at tip: ObjectID) -> (() -> Void)? {
            let entries = model.menuEntries(forBranch: "refs/heads/" + name, tip: tip, delete: nil) { _, _ in }
            return enabledCommands(entries).first { $0.title == "Delete bookmark…" }?.action
        }
        #expect(deleteRow("main", at: base) == nil)

        let deleteFeature = try #require(deleteRow("feature", at: parent))
        deleteFeature()
        await model.branch.running?.value
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.edits == [.deleteBookmark("feature"), .push(bookmark: "feature", remote: "origin")])
        #expect(pending.words.question?.title == "Delete feature?")
        #expect(pending.words.action == .deletingFromRemote)
        #expect(model.jjEdits.dialog(for: pending).buttons.last?.kind == .destructive)
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Deleted feature")
        // The push can't be taken back (decision 154).
        #expect(model.branch.undoFinished == nil)
        let onOrigin = try await TestGit.make().text(GitCommand("for-each-ref", "refs/heads/feature", in: repository.origin))
        #expect(onOrigin.isEmpty)
        #expect(!(try await repository.jj("bookmark", "list", "--all-remotes")).contains("feature"))
        // Its change stays.
        #expect(try await repository.log(parent.hex, "description") == "parent\n")

        // One no remote has is only deleted here.
        let deleteScratch = try #require(deleteRow("scratch", at: base))
        deleteScratch()
        await model.branch.running?.value
        let local = try #require(model.jjEdits.pending)
        #expect(local.edits == [.deleteBookmark("scratch")])
        #expect(local.words.action == .deletingBookmark)
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(!(try await repository.jj("bookmark", "list")).contains("scratch"))

        let undo = try #require(model.branch.undoFinished)
        #expect(undo.help == "Restore scratch")
        undo.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Restored scratch")
        #expect(try await repository.jj("bookmark", "list").contains("scratch"))
    }

    /// Undo takes back what a squash recorded, and leaves the files that
    /// changed before it, which jj recorded first (decision 154).
    @Test func undoTakesBackASquashAndKeepsWhatChangedBefore() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        let parent = try #require(repository.commits["parent"])
        try repository.write("brand new, changed\n", to: "new.txt", in: repository.main)
        try repository.write("a file of its own\n", to: "other.txt", in: repository.main)
        await settled(model)

        let (file, group) = try file("new.txt", in: model)
        model.selectedChanges.jjSquash(file, in: group)
        await model.branch.running?.value
        // The agent's working copy is on the parent, which this rewrites.
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@-", "commit_id") != parent)
        let undo = try #require(model.branch.undoFinished)
        #expect(undo.help == "Undo the squash")

        undo.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Undid the squash")
        #expect(model.branch.undoFinished == nil)
        #expect(try await repository.log("@-", "commit_id") == parent)
        #expect(try String(contentsOfFile: repository.main + "/new.txt", encoding: .utf8) == "brand new, changed\n")
        #expect(try String(contentsOfFile: repository.main + "/other.txt", encoding: .utf8) == "a file of its own\n")
        #expect(try await repository.jj("diff", "--name-only").contains("new.txt"))
    }

    /// Undo of a describe brings the old description back. Something that
    /// ran in another workspace meanwhile stays, since Undo reverts only the
    /// edit's own operation (decision 154).
    @Test func undoTakesBackADescribeAndLeavesWhatRanElsewhere() async throws {
        let repository = try await JJRepository.makeForEditing()
        let model = try await model(in: repository.main)
        model.composer.message = "Described"
        model.composer.describe()
        await settled(model)
        let undo = try #require(model.branch.undoFinished)
        #expect(undo.help == "Undo the new description")

        try await repository.jj("describe", "--message=agent, later", in: repository.agent)
        undo.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished == "Undid the new description")
        #expect(try await repository.log("@", "description") == "")
        #expect(try await repository.log("@", "description", in: repository.agent) == "agent, later\n")
    }

    /// A change's menu abandons it where jj lets it be rewritten, but not a
    /// workspace's working copy. It asks first only when jj deletes the
    /// change's bookmarks too, or another workspace is on it, and Undo
    /// brings it back (decisions 154 and 155).
    @Test func aChangesMenuAbandonsItAndUndoBringsItBack() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("new", "main", "--no-edit", "--message=side idea")
        let sideIdea = #"description(exact:"side idea\n")"#
        let side = try await repository.log(sideIdea, "commit_id")
        let model = try await model(in: repository.main)
        func abandonRow(_ commit: String?) throws -> (title: String, action: () -> Void)? {
            let entries = model.menuEntries(forRow: try row(of: commit, in: model), badge: nil) { _, _ in }
            return enabledCommands(entries).first { $0.title.hasPrefix("Abandon") }
        }
        #expect(try abandonRow(repository.commits["base"]) == nil)
        #expect(try abandonRow(repository.commits["agent work"]) == nil)

        let abandonSide = try #require(try abandonRow(side))
        #expect(abandonSide.title == "Abandon this change")
        abandonSide.action()
        await settled(model)
        #expect(model.jjEdits.pending == nil)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished?.hasPrefix("Abandoned ") == true)
        #expect(try await repository.log(sideIdea, "commit_id") == "")
        let undo = try #require(model.branch.undoFinished)
        #expect(undo.help.hasPrefix("Restore "))
        undo.perform()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(model.branch.finished?.hasPrefix("Restored ") == true)
        #expect(try await repository.log(sideIdea, "commit_id") == side)

        let parent = try #require(repository.commits["parent"])
        let abandonParent = try #require(try abandonRow(parent))
        #expect(abandonParent.title == "Abandon this change…")
        abandonParent.action()
        await model.branch.running?.value
        let pending = try #require(model.jjEdits.pending)
        #expect(pending.edits == [.abandon(parent)])
        #expect(pending.words.question?.title.hasPrefix("Abandon ") == true)
        #expect(pending.workspaces.map(\.name) == ["agent"])
        #expect(model.jjEdits.dialog(for: pending).buttons.last?.kind == .destructive)
        model.jjEdits.confirm()
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@-", "commit_id") == repository.commits["base"])
        #expect(!(try await repository.jj("bookmark", "list")).contains("feature"))
        #expect(!FileManager.default.fileExists(atPath: repository.main + "/p.txt"))
        // The working copy's own files move with it.
        #expect(try String(contentsOfFile: repository.main + "/new.txt", encoding: .utf8) == "brand new\n")
    }

    /// What Abandon asks names the bookmarks jj deletes with the change.
    @Test func abandoningSaysWhichBookmarksGoToo() {
        #expect(JJEdits.Words.abandon("qtrsvwtz", bookmarks: []).question == nil)
        #expect(JJEdits.Words.abandon("qtrsvwtz", bookmarks: ["feature"]).question?.message.plain == "jj deletes its bookmark feature too.")
        #expect(JJEdits.Words.abandon("qtrsvwtz", bookmarks: ["a", "b"]).question?.message.plain == "jj deletes its bookmarks a and b too.")
        #expect(JJEdits.Words.abandon("qtrsvwtz", bookmarks: []).undo?.done == "Restored qtrsvwtz")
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
        // An agent has nothing to read in it (decision 157).
        #expect(model.composer.generator.readiness == .nothingChanged)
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
        // jj's first operation isn't listed, and has nothing to go back to.
        #expect(!operations.contains { $0.isRoot })
        let root = JJOperation(id: String(repeating: "0", count: 128), started: Date(timeIntervalSince1970: 0), ended: Date(timeIntervalSince1970: 0), description: "", command: nil, workspace: nil, isSnapshot: false)
        #expect(root.isRoot)
        #expect(!model.canRevert(root))

        model.revert(latest)
        #expect(model.operationLog == nil)
        await settled(model)
        #expect(model.branch.failure == nil)
        #expect(try await repository.log("@", "description") == "")
    }

    /// A squash in a terminal leaves the agent's workspace stale, which the
    /// agent's branch row says, with Update (decision 163).
    @Test func aStaleWorkspaceSaysSoAndUpdates() async throws {
        let repository = try await JJRepository.makeForEditing()
        try await repository.jj("squash")
        let main = try await model(in: repository.main)
        // This window sees it too, for the agent's tab, from the agent's git
        // HEAD, read through the relative gitdir jj's worktree has.
        let agentHead = try await TestGit.make().text(GitCommand("rev-parse", "HEAD", in: repository.agent))
        #expect(JJWorkspace.gitHead(inWorktree: repository.agent) == ObjectID(hex: agentHead))
        #expect(main.history?.jj?.workspace(at: repository.agent)?.isStale == true)
        #expect(main.history?.jj?.workspace(at: repository.main)?.isStale == false)
        #expect(!main.branch.jjIsStale())

        let agent = try await model(in: repository.agent)
        #expect(agent.workspaceIsStale)
        #expect(agent.branch.jjIsStale())
        #expect(agent.canUpdateStale)
        // jj would refuse anything else here.
        #expect(!agent.composer.action.isEnabled)
        #expect(!agent.selectedChanges.canRunJJEdit)
        #expect(agent.jjPushChoices.isEmpty)

        agent.branch.updateStaleWorkingCopy()
        await settled(agent)
        #expect(agent.branch.failure == nil)
        #expect(agent.branch.finished == "Updated the working copy")
        #expect(!agent.workspaceIsStale)
        #expect(!agent.branch.jjIsStale())
        // jj records an operation as it moves the agent's git HEAD, so this
        // window reads history again when it hears that refs moved on disk.
        main.refsChangedOnDisk(asNewAs: 1)
        await main.diskLook?.value
        await main.load()
        #expect(main.history?.jj?.workspace(at: repository.agent)?.isStale == false)
        // "agent work" is described, so it can be committed now.
        #expect(agent.composer.action.isEnabled)
    }

    /// A squash under the agent's working copy records the agent's files
    /// first and updates them after, so the agent's workspace doesn't go
    /// stale and a file jj hadn't recorded there stays on disk. Undo does the
    /// same as it moves the agent's working copy back (decision 163).
    @Test func aSquashUnderAnAgentKeepsItsWorkspaceUpToDate() async throws {
        let repository = try await JJRepository.makeForEditing()
        let main = try await model(in: repository.main)
        try repository.write("not recorded yet\n", to: "late.txt", in: repository.agent)
        main.jjEdits.run(.squashEverything, .squash)
        await main.branch.running?.value
        #expect(main.jjEdits.pending?.workspaces.map(\.name) == ["agent"])
        main.jjEdits.confirm()
        await settled(main)
        #expect(main.branch.failure == nil)
        #expect(main.history?.jj?.workspace(at: repository.agent)?.isStale == false)
        try await repository.jj("status", in: repository.agent)
        #expect(try String(contentsOfFile: repository.agent + "/late.txt", encoding: .utf8) == "not recorded yet\n")
        #expect(try String(contentsOfFile: repository.agent + "/new.txt", encoding: .utf8) == "brand new\n")
        #expect(try await repository.jj("log", "--no-graph", "--revisions=divergent()", "--template=change_id") == "")

        let undo = try #require(main.branch.undoFinished)
        undo.perform()
        await settled(main)
        #expect(main.branch.failure == nil)
        #expect(main.branch.finished == "Undid the squash")
        #expect(main.history?.jj?.workspace(at: repository.agent)?.isStale == false)
        try await repository.jj("status", in: repository.agent)
        #expect(!FileManager.default.fileExists(atPath: repository.agent + "/new.txt"))
        #expect(try String(contentsOfFile: repository.agent + "/late.txt", encoding: .utf8) == "not recorded yet\n")
        #expect(try await repository.jj("log", "--no-graph", "--revisions=divergent()", "--template=change_id") == "")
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
        #expect(agent.branch.jjIsStale())
        #expect(agent.canUpdateStale)
        // jj would refuse anything else here.
        #expect(!agent.composer.action.isEnabled)
        #expect(!agent.selectedChanges.canRunJJEdit)
        #expect(agent.jjPushChoices.isEmpty)
        // Reading history again changes nothing, since jj hasn't updated the
        // files.
        await agent.load()
        #expect(agent.workspaceIsStale)

        agent.branch.failure = nil
        agent.updateStaleWorkingCopy()
        await settled(agent)
        #expect(agent.branch.failure == nil)
        #expect(!agent.workspaceIsStale)
        #expect(!agent.branch.jjIsStale())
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
