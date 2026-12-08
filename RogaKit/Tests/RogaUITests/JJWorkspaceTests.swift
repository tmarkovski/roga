import AppKit
import DiffUI
import Foundation
import GitCore
import GitRunner
import MenuUI
import RepositoryEngine
import TestSupport
import Testing
@testable import HistoryUI
@testable import RogaUI

/// A jj workspace in the window: what history, the branch row and the Changes
/// panel say, and git's writes that are off there (decision 141).
@Suite(.enabled(if: JJRepository.isAvailable), .timeLimit(.minutes(1)))
struct JJWorkspaceTests {
    /// A window's model of the workspace at `folder`, with history loaded and
    /// every row's text read.
    func model(in folder: String) async throws -> RepositoryModel {
        let session = try await RepositorySession.open(containing: folder, git: try await TestGit.make())
        let model = RepositoryModel(session: session, worktree: folder, fetchesByItself: { false }, drafts: .none)
        await model.appear()
        _ = await model.loadText(for: 0..<model.rowCount)
        return model
    }

    /// Each row's content, by its commit, and the row for uncommitted changes
    /// under nil.
    func rows(_ model: RepositoryModel) -> [ObjectID?: CommitRowContent] {
        var rows: [ObjectID?: CommitRowContent] = [:]
        for row in 0..<model.rowCount {
            rows[model.commit(atRow: row)] = model.rowContent(row)
        }
        return rows
    }

    func changeID(_ description: String, in repository: JJRepository) async throws -> String {
        try await repository.jj("log", "--ignore-working-copy", "--no-graph", "--revisions=" + (repository.commits[description] ?? ""), "--template=change_id")
    }

    @Test func historyShowsChangeIDsConflictsAndWorkspaces() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let rows = rows(model)
        let row = { (description: String) in rows[ObjectID(hex: repository.commits[description]!)] }

        // Change IDs where the hashes were, stressed for the changes jj log shows.
        let agentWork = try #require(row("agent work"))
        #expect(agentWork.shortID == String(try await changeID("agent work", in: repository).prefix(8)))
        #expect(agentWork.shortIDStress > 0)
        #expect(try #require(row("base")).shortID == String(try await changeID("base", in: repository).prefix(8)))
        // Every change ID's prefix is stressed, whether jj log shows the
        // change by default or not, and what jj won't rewrite is a diamond,
        // as jj log draws ◆ (decision 159).
        for (id, content) in rows where id != nil {
            #expect(content.shortIDStress > 0)
        }
        #expect(row("base")?.isImmutable == true)
        #expect(row("left")?.isImmutable == false)
        #expect(row("agent work")?.isImmutable == false)
        #expect(rows[nil]?.isImmutable == false)

        #expect(row("above right")?.isConflicted == true)
        #expect(row("right")?.isConflicted == true)
        #expect(row("left")?.isConflicted == false)
        #expect(row("base")?.isConflicted == false)

        // The other workspace's badge is on its working copy, outlined.
        #expect(agentWork.badges.map(\.title) == ["agent@"])
        #expect(agentWork.badges.first?.kind == .workspace)
        // HEAD is always detached in jj, so it has no badge, and this
        // workspace's badge says where you are instead.
        let all = rows.values.flatMap(\.badges)
        #expect(!all.contains { $0.kind == .detachedHead })
        #expect(all.filter { $0.kind == .currentWorkspace }.map(\.title) == ["default@"])
        // The working copy always has a row in a jj workspace (decision 142),
        // and the badge is on it.
        #expect(model.showsWorkingTreeRow)
        let current = try #require(rows.first { $0.value.badges.contains { $0.kind == .currentWorkspace } })
        #expect(current.key == nil)
        #expect(current.value.isCurrent)
    }

    @Test func aChangeWithNoDescriptionSaysSo() async throws {
        let repository = try await JJRepository.make()
        try await repository.jj("new", "main", "--no-edit")
        let undescribed = try await repository.log("description(exact:\"\") & main+", "commit_id")
        let model = try await model(in: repository.main)
        let rows = rows(model)

        // In gray, where `jj log` says (no description set) (decision 142).
        let row = try #require(rows[try #require(ObjectID(hex: undescribed))])
        #expect(row.subject == "No description")
        #expect(row.isUndescribed)
        let described = try #require(rows[ObjectID(hex: repository.commits["side idea"]!)])
        #expect(described.subject == "side idea")
        #expect(!described.isUndescribed)
        #expect(model.noMessage == "This change has no description.")
    }

    @Test func conflictedAndDeletedBookmarksAreMarked() async throws {
        let repository = try await JJRepository.make()
        // feature moves to two changes at once, as two agents might move it.
        let before = try await repository.jj("op", "log", "--no-graph", "--limit=1", "--template=id")
        try await repository.jj("bookmark", "set", "feature", "--allow-backwards", "--revision=" + repository.commits["left"]!)
        try await repository.jj("--at-op=" + before, "bookmark", "set", "feature", "--allow-backwards", "--revision=" + repository.commits["side idea"]!)
        // other is tracked, then deleted here while origin still has it.
        try await repository.jj("bookmark", "track", "other", "--remote=origin")
        try await repository.jj("bookmark", "delete", "other")
        let model = try await model(in: repository.main)
        let rows = rows(model)
        let badges = { (description: String) in rows[ObjectID(hex: repository.commits[description]!)]?.badges ?? [] }

        // On each change it's on, as feature?? in jj log, and gone from where
        // it was.
        for description in ["left", "side idea"] {
            let feature = badges(description).filter { $0.title.hasPrefix("feature") }
            #expect(feature.map(\.title) == ["feature??"], "\(description)")
            #expect(feature.first?.jjBookmark == .conflicted)
            #expect(feature.first?.canCheckOut == false)
            #expect(feature.first?.spokenTitle == "feature, conflicted: jj has it on more than one change")
        }
        #expect(!badges("above right").contains { $0.title.hasPrefix("feature") })

        // origin's other is struck through, and main isn't marked.
        let other = try #require(badges("base").first { $0.cloudRefs.contains("refs/remotes/origin/other") })
        #expect(other.jjBookmark == .deletedHere)
        #expect(other.spokenTitle == "other@origin, deleted here, so jj git push --deleted deletes it there")
        #expect(badges("base").filter { $0.jjBookmark != nil }.count == 1)
    }

    @Test func theBranchRowNamesTheChangeAndItsBookmark() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let line = try #require(model.jjBranchLine)
        #expect(line.change?.letters == String(try await changeID("on top", in: repository).prefix(8)))
        #expect(line.change?.stressed ?? 0 > 0)
        #expect(line.description == "on top")
        // feature is on the working copy's parent.
        #expect(line.words == "1 past feature")
        #expect(model.workingCopyChange == line.change)

        let agent = try await self.model(in: repository.agent)
        // main is on the agent's working copy's parent too.
        #expect(agent.jjBranchLine?.description == "agent work")
        #expect(agent.jjBranchLine?.words == "1 past main")
    }

    @Test func gitsWritesAreOff() async throws {
        let repository = try await JJRepository.make()
        try repository.write("changed\n", to: "g.txt", in: repository.main)
        let model = try await model(in: repository.main)
        #expect(model.isJJWorkspace)
        #expect(model.showsWorkingTreeRow)
        model.selectRow(0)
        await model.selectedChanges.loading?.value
        let changes = model.selectedChanges
        let file = try #require(changes.loaded?.unstaged.first { $0.path == "g.txt" })

        #expect(!model.canStash)
        #expect(!model.canChangeHistory)
        // Commit runs `jj commit`, and this working copy is described already
        // (decision 142).
        #expect(model.composer.action == CommitComposer.Action(title: "Commit", isEnabled: true))
        #expect(!model.composer.canAmend)
        #expect(!model.composer.canUndoLastCommit)
        // Discarding everything goes through jj too.
        #expect(changes.canDiscardEverything())
        #expect(!changes.canIgnoreSelectedFile)
        #expect(changes.hunkStage == nil)
        #expect(changes.hunkDiscard == nil)
        // The working copy's row has jj's own commands instead (decision 142).
        let titles = model.menuEntries(forRow: 0, badge: nil, showWorktree: { _, _ in }).compactMap { entry -> String? in
            guard case .command(let title, _, _, _, _) = entry else { return nil }
            return title.plain
        }
        #expect(titles == ["Squash into parent", "New change", "Discard all changes…"])

        // Staging does nothing, so git's index is as jj left it.
        let index = try await TestGit.make().text(GitCommand("diff", "--cached", "--name-only", in: repository.main))
        changes.toggle(file, in: .unstaged)
        changes.toggleAll(in: .unstaged)
        await changes.applyingIndexChanges?.value
        #expect(try await TestGit.make().text(GitCommand("diff", "--cached", "--name-only", in: repository.main)) == index)
        #expect(try String(contentsOfFile: repository.main + "/g.txt", encoding: .utf8) == "changed\n")
    }

    /// What a menu says: each row's title, and a submenu's rows after its
    /// own, indented.
    func titles(_ entries: [RefMenu.Entry], indent: String = "") -> [String] {
        entries.flatMap { entry -> [String] in
            switch entry {
            case .header(let title): ["# " + title.plain]
            case .command(let title, _, _, _, _): [indent + title.plain]
            case .submenu(let title, _, _, let rows): [indent + title.plain] + titles(rows, indent: indent + "  ")
            case .divider: [indent + "—"]
            case .option, .choice: []
            }
        }
    }

    @Test func blameNamesChangesAndTheWorkingCopy() throws {
        let id = try #require(ObjectID(hex: String(repeating: "a", count: 40)))
        let progress = BlameProgress(
            ranges: [
                BlameRange(commit: id, line: 1, count: 2, sourceLine: 1, path: "a.txt"),
                BlameRange(commit: nil, line: 3, count: 1, sourceLine: 3, path: "a.txt"),
            ],
            commits: [id: BlameCommit(id: id, summary: "Add a"), nil: BlameCommit(id: nil)],
            isComplete: true
        )
        let jj = FileBlame.blocks(from: progress, rows: 3, now: .now, shortID: { _ in "zpqtqpus" }, isJJ: true)
        #expect(jj.map(\.shortID) == ["zpqtqpus", ""])
        #expect(jj.last?.subject == "In the working copy")
        let git = FileBlame.blocks(from: progress, rows: 3, now: .now)
        #expect(git.map(\.shortID) == ["aaaaaaaa", ""])
        #expect(git.last?.subject == "Not committed yet")
    }

    @Test func aChangesMenuIsInJJsWordsWithNoGitCommands() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        let commit = try #require(ObjectID(hex: repository.commits["above right"]!))
        let row = try #require((0..<model.rowCount).first { model.commit(atRow: $0) == commit })
        let change = String(try await changeID("above right", in: repository).prefix(8))

        // feature is on it, so the menu is about the bookmark, with nothing
        // that checks out, merges, resets or deletes through git (decision 143).
        // The working copy is on it, so it has no new change, but it can be
        // edited (decision 149), and the bookmark can be deleted through jj
        // (decision 151). Abandoning the change deletes feature too, so it
        // asks first (decision 155). Another bookmark can go on it, and main
        // can move there (decision 158).
        #expect(titles(model.menuEntries(forRow: row, badge: nil, showWorktree: { _, _ in })) == [
            "# feature",
            "Edit this change",
            "—",
            "New bookmark here…",
            "Move bookmark here",
            "  main",
            "—",
            "Copy",
            "  Change ID",
            "  Commit ID",
            "  Subject",
            "  Bookmark name",
            "Review against main",
            "—",
            "Replay history",
            "—",
            "Abandon this change…",
            "Delete bookmark…",
        ])
        // Copying the change ID copies the letters the row shows.
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("roga.test.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let entries = model.menuEntries(forRow: row, badge: nil, pasteboard: pasteboard, showWorktree: { _, _ in })
        let copyMenu = entries.first { if case .submenu(let title, _, _, _) = $0 { title.plain == "Copy" } else { false } }
        guard case .submenu(_, _, _, let copy)? = copyMenu, case .command(_, _, _, _, let copyChange) = copy[0] else {
            Issue.record("No Copy submenu")
            return
        }
        copyChange()
        #expect(pasteboard.string(forType: .string) == change)
        // A remote's bookmark is named as jj names it, in menus and tooltips.
        #expect(Ref.jjName("refs/remotes/origin/tm/fix") == "tm/fix@origin")
        #expect(Ref.jjName("refs/heads/tm/fix") == "tm/fix")
        let remoteCopy = "refs/remotes/origin/tm/fix"
        let badge = CommitRowContent.Badge(title: "origin/tm/fix", kind: .remoteBranch, refName: remoteCopy, tracked: [remoteCopy], isJJ: true)
        #expect(badge.spokenTitle == "tm/fix@origin, tracked by a bookmark here")
    }

    @Test func aWorktreeGitAloneMadeIsntAJJWorkspace() async throws {
        let repository = try await JJRepository.make()
        let plain = repository.root + "/plain"
        _ = try await TestGit.make().run(GitCommand("worktree", "add", "--quiet", "--detach", plain, "main", in: repository.main))
        let model = try await model(in: plain)
        #expect(!model.isJJWorkspace)
        #expect(model.jjBranchLine == nil)
        // jj doesn't run there, so it looks as it would without jj.
        let base = try #require(rows(model)[ObjectID(hex: repository.commits["base"]!)])
        #expect(base.shortID == String(repository.commits["base"]!.prefix(8)))
        #expect(base.shortIDStress == 0)
        #expect(!base.isImmutable)
        #expect(model.noMessage == "This commit has no message.")
        // Git's writes stay on there.
        #expect(model.canChangeHistory)
    }

    @Test func theOperationLogReadsJJsOperations() async throws {
        let repository = try await JJRepository.make()
        let model = try await model(in: repository.main)
        #expect(model.isJJRepository)
        model.showOperationLog()
        await model.readingOperationLog?.value
        guard case .loaded(let operations) = model.operationLog else {
            Issue.record("The log didn't load: \(String(describing: model.operationLog))")
            return
        }
        #expect(operations.first?.workspace == "agent")
        #expect(operations.contains { $0.description.contains("add workspace") })
        // Not jj's first operation, whose time is 1970.
        #expect(!operations.contains { $0.isRoot })
        #expect(model.dialog.map(\.id) == "operationLog")
        model.dialog?.dismiss()
        #expect(model.operationLog == nil)
    }

    @Test func theBranchRowHasTheOperationLogInNewBranchsPlace() async throws {
        let repository = try await JJRepository.make()
        let workspace = try await model(in: repository.main)
        #expect(workspace.branch.isJJWorkspace)
        #expect(OperationLogButton.help == "Operation Log\nEverything jj has done in this repository\njj op log")
        // A worktree git alone made keeps New Branch, and the View menu
        // still has the log.
        let plain = repository.root + "/plain"
        _ = try await TestGit.make().run(GitCommand("worktree", "add", "--quiet", "--detach", plain, "main", in: repository.main))
        let worktree = try await model(in: plain)
        #expect(!worktree.branch.isJJWorkspace)
        #expect(worktree.isJJRepository)
    }
}
