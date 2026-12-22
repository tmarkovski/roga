import AgentEngine
import DiffUI
import Foundation
import GitCore
import GitRunner
import Observation
import RepositoryEngine

/// A worktree's uncommitted changes while their row in history is selected,
/// and what the panel shows about them. As with a commit, the files that are
/// showing stay until the new ones arrive.
@Observable
final class SelectedChanges {
    enum Files: Equatable {
        case loading
        case loaded(WorktreeChanges)
        /// git couldn't list them. The message says why.
        case failed(String)
    }

    /// The groups in the order the panel lists them.
    static let groups: [WorktreeChanges.Group] = [.conflicted, .unstaged, .untracked, .staged]

    /// Whether the row is selected.
    private(set) var isSelected = false
    private(set) var files = Files.loading {
        didSet { revision += 1 }
    }
    /// Goes up whenever the files have been listed again or moved, even when the
    /// list says what it did, because a file's lines can change without it.
    private(set) var revision = 0
    /// How many times git has listed the files, which is when what's in them can
    /// be different.
    @ObservationIgnored private(set) var listings = 0
    /// The same one the selected commit uses, because they share the diff
    /// panel.
    let selectedFile: SelectedFile
    /// The same one the selected commit uses, because the panels take each
    /// other's place.
    let fileList: FileListModel
    /// Goes up when the user moves through the list of files, so that the list
    /// knows to scroll to the selected file.
    private(set) var fileSteps = 0

    /// Goes up when something asks for the keyboard to go to the list of files.
    private(set) var focusRequests = 0
    /// What's been thrown away and can still be brought back, oldest first.
    private(set) var discards: [Discard] = []
    /// A discard that's waiting for someone to agree to it.
    var pendingDiscard: PendingDiscard?
    /// A path waiting for someone to pick a rule for it and agree (decision 131).
    var pendingIgnore: PendingIgnore?

    /// Says what's uncommitted, whenever the files have been listed.
    @ObservationIgnored var onLoad: ((WorktreeChanges) -> Void)?
    /// Says what git refused, with a title for saying so.
    @ObservationIgnored var onFailure: ((_ title: String, _ error: any Error) -> Void)?
    /// Says that a discard is done, or that one came back, and whether it can be undone.
    @ObservationIgnored var onDiscard: ((_ words: String, _ canUndo: Bool) -> Void)?
    /// Says that a path is ignored now.
    @ObservationIgnored var onIgnore: ((_ words: String) -> Void)?
    /// Whether everything can go now, which it can't while something else is running
    /// or the worktree is stuck partway, since `git reset --hard` would end a merge.
    @ObservationIgnored var canDiscardEverything: () -> Bool = { true }
    /// Whether the worktree is a jj workspace, where nothing here writes git's
    /// index or its files: jj has no staging area, and keeps everything on disk
    /// in the working copy's change (decision 141). The lists only show what
    /// changed.
    @ObservationIgnored var isJJWorkspace = false
    /// The change a fix for a jj conflict goes into, as history shows its
    /// change ID, while the working copy is one (decision 145).
    @ObservationIgnored var jjFixTarget: () -> String? = { nil }
    /// Asks the worktree's model to look at what changed, for when the row isn't selected.
    @ObservationIgnored var lookAgain: () -> Void = {}
    /// Asks the worktree's model to select the row for uncommitted changes.
    @ObservationIgnored var showChanges: () -> Void = {}
    /// Says that what's kept in a conflicted file has changed, by its path.
    @ObservationIgnored var conflictsChanged: (String) -> Void = { _ in }
    /// Says in the title row which submodules staging left out, and why
    /// (decision 75).
    @ObservationIgnored var onLeftOut: (_ words: String) -> Void = { _ in }
    /// Asks the worktree's model to check out the commit that's recorded for a
    /// submodule, which runs as its other commands do, one at a time.
    @ObservationIgnored var runSubmoduleUpdate: (DiffFile) -> Void = { _ in }
    /// Reading what the rows of the submodules among the files say, which
    /// starts once the files are listed, and nil once they've been read.
    @ObservationIgnored private(set) var readingSubmodules: Task<Void, Never>?
    /// Counts those readings, so that one a newer list has replaced doesn't
    /// say the newer one is done.
    @ObservationIgnored private var submoduleReads = 0
    /// Staging that's waiting for the submodules to be read, because until
    /// then nothing says which of them it would take commits away from.
    @ObservationIgnored private(set) var waitingToStage: Task<Void, Never>?
    /// Finding out what's uncommitted before asking whether all of it should go.
    @ObservationIgnored private(set) var preparingDiscard: Task<Void, Never>?
    /// Finding out what ignoring a path would take, before asking.
    @ObservationIgnored private(set) var preparingIgnore: Task<Void, Never>?
    /// The patch that a hunk was last taken from, because its button stays until the
    /// new one is read, and the same hunk can't come out twice.
    @ObservationIgnored private var hunkTakenFrom: [UInt8]?
    /// What's waiting to go to git, oldest first.
    @ObservationIgnored private var indexChanges: [IndexChange] = []
    /// Whether the worktree is looked at again once those have gone to git,
    /// because one of them came from somewhere other than the lists of files.
    @ObservationIgnored private var looksAgainAfterIndexChanges = false
    /// The changes being sent to git. Only one git writes the index at a time, and
    /// nothing read in the meantime is up to date.
    @ObservationIgnored private(set) var applyingIndexChanges: Task<Void, Never>?
    /// The load in progress, which a newer one cancels.
    @ObservationIgnored private(set) var loading: Task<Void, Never>?
    @ObservationIgnored private var patience: Task<Void, any Error>?
    /// What's kept of each conflict in the conflicted files, which their cards
    /// show (decisions 60 and 203).
    @ObservationIgnored let conflicts = ConflictResolution()
    /// Whether a merge, a rebase or other work is still stopped here, while which
    /// what was kept of its conflicts can change.
    @ObservationIgnored var isPartway: () -> Bool = { false }
    /// Reading the conflicted files, for how many conflicts there are.
    @ObservationIgnored private(set) var readingConflicts: Task<Void, Never>?
    /// The conflict being written to its file, which the next one waits for, so
    /// that each starts from what the last one wrote.
    @ObservationIgnored private(set) var resolving: Task<Void, Never>?
    @ObservationIgnored private var resolves = 0
    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String

    init(session: RepositorySession, worktree: String, selectedFile: SelectedFile, fileList: FileListModel) {
        self.session = session
        self.worktree = worktree
        self.selectedFile = selectedFile
        self.fileList = fileList
        selectedFile.conflictResolution = conflicts
    }

    /// The path of the file to select once the files are listed, rather than
    /// the first, as while a file's history shows.
    var preferredPath: String?

    /// Selects the row, and selects the first file once they're listed.
    func select() {
        guard !isSelected else { return }
        isSelected = true
        selectedFile.cancelLoading()
        startLoading(selectingFirstFile: true)
    }

    /// Deselects the row, because something else is selected.
    func deselect() {
        guard isSelected else { return }
        isSelected = false
        loading?.cancel()
        loading = nil
        patience?.cancel()
    }

    /// Lists the files again, and reads the selected file again if it's still
    /// listed. Without it, the first file is selected.
    func refresh() {
        guard isSelected else { return }
        startLoading(selectingFirstFile: false)
    }

    /// Selects one of the files.
    func select(_ file: DiffFile, in group: WorktreeChanges.Group) {
        guard case .loaded(let changes) = files else { return }
        selectedFile.show(file, from: source(group, changes))
    }

    /// Selects the file `step` places from the selected one among the rows that
    /// show, going through the groups in order, and stops at the ends of the list.
    func selectFile(by step: Int) {
        if let stack = selectedFile.stack { return stack.selectFile(by: step) }
        guard case .loaded(let changes) = files else { return }
        select(rows(of: changes).file(step, from: selectedFile.file?.path, in: selectedFile.group), in: changes)
    }

    /// Selects the first file among the rows that show.
    func selectFirstFile() {
        if let stack = selectedFile.stack { return stack.selectFirstFile() }
        guard case .loaded(let changes) = files else { return }
        select(rows(of: changes).firstFile, in: changes)
    }

    private func select(_ row: FileRow?, in changes: WorktreeChanges) {
        guard let file = row?.file, let group = row?.group else { return }
        selectedFile.show(file, from: source(group, changes))
        fileSteps += 1
    }

    /// The rows that show of every group, in order.
    private func rows(of changes: WorktreeChanges) -> [FileRow] {
        Self.groups.flatMap { fileList.rows(of: changes[$0], in: $0) }
    }

    func askForFocus() {
        focusRequests += 1
    }

    // MARK: Staging

    /// What's loaded, if anything.
    var loaded: WorktreeChanges? {
        if case .loaded(let changes) = files { changes } else { nil }
    }

    /// Stages a file, or takes it back out if it's a staged one. A file whose
    /// conflicts were resolved here gets them back as it's taken out, and one with
    /// conflicts left can't be staged (decision 203).
    func toggle(_ file: DiffFile, in group: WorktreeChanges.Group) {
        guard canToggle(file, in: group) else { return }
        // The row as it's listed now, which has what's been read about a
        // submodule since the file was selected, for the row it moves to.
        let file = listed(file, in: group)
        if group == .staged, conflicts.isAnswered(file.path) {
            putConflictsBack(in: file)
        } else if group == .staged, conflicts.wasStagedHere(file.path) {
            apply(.unresolve([file]), from: group)
        } else {
            apply(group == .staged ? .unstage([file]) : .stage([file]), from: group)
        }
    }

    /// Whether a file can be staged, or taken back out: any but one that still has
    /// conflicts to resolve.
    func canToggle(_ file: DiffFile, in group: WorktreeChanges.Group) -> Bool {
        group != .conflicted || file.isSubmodule || conflicts.hasNothingLeft(in: file.path)
    }

    /// What staging a file or taking it back out is called.
    func toggleTitle(_ file: DiffFile, in group: WorktreeChanges.Group) -> String {
        group == .staged && conflicts.isAnswered(file.path) ? "Put the Conflicts Back" : group.stageTitle
    }

    /// Stages or takes back out the file selected, the way Space and the menu do.
    /// A submodule's row does nothing unless staging it records new commits,
    /// because Space is pressed down a list without reading each row, and its
    /// own buttons say what's right for it (decision 75).
    func toggleSelectedFile() {
        guard let file = selectedFile.file, let group = selectedFile.group else { return }
        if group == .unstaged, let staging = listed(file, in: group).submoduleStaging, staging != .recordsNewCommits { return }
        toggle(file, in: group)
        // In one scroll a file stays where it is as it's checked, so going on to
        // the next one is what lets someone press Space down the files.
        selectedFile.stack?.selectNextFile()
    }

    /// The file as the list has it now, which says more about a submodule than
    /// the file did when it was selected, once the submodule has been read.
    func listed(_ file: DiffFile, in group: WorktreeChanges.Group) -> DiffFile {
        loaded?[group].first { $0.path == file.path } ?? file
    }

    /// Stages or takes back out every file in a group that the filter leaves.
    func toggleAll(in group: WorktreeChanges.Group) {
        toggle(in: group) { [fileList, conflicts] changes in
            fileList.matching(changes[group], in: group).filter { group != .staged || !conflicts.wasStagedHere($0.path) }
        }
    }

    /// Stages every file that isn't, untracked ones too, or takes every
    /// staged one back out, whatever a filter hides, since the message box's
    /// count is of all of them (decision 180).
    func stageEverything() {
        toggle(in: .unstaged) { $0.unstaged }
        toggle(in: .untracked) { $0.untracked }
    }

    /// The files whose conflicts were resolved here stay, since taking them out
    /// would put the conflicts back.
    func unstageEverything() {
        toggle(in: .staged) { [conflicts] in $0.staged.filter { !conflicts.wasStagedHere($0.path) } }
    }

    /// Stages or takes back out every file under a folder of a group.
    func toggleFolder(_ path: String, in group: WorktreeChanges.Group) {
        toggle(in: group) { changes in changes[group].filter { $0.path.hasPrefix(path + "/") } }
    }

    /// Stages several files of a group, or takes them back out.
    ///
    /// Staging leaves out a submodule that it would take commits away from, and
    /// the title row says which and why, because nobody staging everything has
    /// looked at each row, and recording a checkout that's behind is how a
    /// branch loses an update someone else made (decision 75). It also leaves
    /// out a submodule with nothing of its own to stage. While the submodules
    /// are still being read, which takes a moment after the list shows, it
    /// waits for that.
    ///
    /// - Parameter pick: Picks the files from the list, which is the newer
    ///   one after a wait.
    private func toggle(in group: WorktreeChanges.Group, afterReading: Bool = false, _ pick: @escaping (WorktreeChanges) -> [DiffFile]) {
        guard let loaded else { return }
        let files = pick(loaded)
        guard group == .unstaged else {
            if !files.isEmpty { apply(group == .staged ? .unstage(files) : .stage(files), from: group) }
            return
        }
        // A row can still say what was read the time before, which a newer
        // reading may be about to change, so this waits for one that's running.
        let hasSubmoduleToRead = files.contains { file in file.submoduleStaging.map { $0 != .nothingToStage } ?? false }
        if !afterReading, let reading = readingSubmodules, hasSubmoduleToRead {
            waitingToStage = Task {
                await reading.value
                toggle(in: group, afterReading: true, pick)
            }
            return
        }
        let staged = files.filter { $0.submoduleStaging.map { $0 == .recordsNewCommits } ?? true }
        if !staged.isEmpty { apply(.stage(staged), from: group) }
        if let words = SubmoduleWords.leftOutSentence(files.filter { $0.submoduleStaging?.isLeftOutOfStagingAll == true }) {
            onLeftOut(words)
        }
    }

    /// Checks out the commit that's recorded for a submodule, which is what's
    /// wanted for one that's behind (decision 75).
    func updateSubmodule(_ file: DiffFile) {
        runSubmoduleUpdate(file)
    }

    /// Records the commit that's checked out in a submodule that the refs
    /// panel lists (decision 75). The lists of files aren't showing then, and
    /// may never have been read, so nothing moves between them. The change
    /// goes to git behind whatever is waiting, so that it can't overtake a
    /// press of Space, and the worktree is looked at again once git is done.
    func stageSubmodule(_ file: DiffFile) {
        looksAgainAfterIndexChanges = true
        indexChanges.append(.stage([file]))
        startApplyingIndexChanges()
    }

    // MARK: Resolving conflicts

    /// How many conflicts are left in all of the files, which is what Commit waits
    /// for.
    var conflictsLeft: Int {
        (loaded?.conflicted ?? []).reduce(0) { $0 + conflicts.left(in: $1.path, hasIndex: !isJJWorkspace) }
    }

    /// Whether there are conflicts, or were some that have an answer now.
    var hasConflicts: Bool {
        guard let loaded else { return false }
        return !loaded.conflicted.isEmpty || loaded.staged.contains { conflicts.isAnswered($0.path) }
    }

    /// The conflict that someone last pointed at, answered or went to.
    private(set) var pointedConflict: ConflictResolution.Place?

    /// The conflict in a file that the keys act on: the last one someone did
    /// something with, or the first that's left.
    func currentConflict(in path: String) -> Int? {
        guard selectedFile.file?.path == path, let cards = conflicts.progress(of: path)?.cards else { return nil }
        if let pointedConflict, pointedConflict.path == path, cards.indices.contains(pointedConflict.index) { return pointedConflict.index }
        return cards.firstIndex { !$0.isResolved } ?? 0
    }

    func point(at conflict: ConflictResolution.Place) {
        if pointedConflict != conflict { pointedConflict = conflict }
    }

    /// What someone does about the selected file's conflicts, when it's showing
    /// some that can be resolved.
    func conflictResolve(asking agent: GenerationSetup?) -> ((ConflictRequest) -> Void)? {
        guard selectedFile.shown?.conflicts?.total ?? 0 > 0, case .worktree(_, let group, _) = selectedFile.shown?.source,
              group == .conflicted || group == .staged else { return nil }
        return { [weak self] request in self?.resolve(request, asking: agent) }
    }

    /// Does what someone asked for on one of a file's cards, and writes the file
    /// when that changes what it keeps.
    ///
    /// - Parameters:
    ///   - shown: What's showing the file, when it isn't the diff panel.
    ///   - agent: The agent to ask, for the button that does.
    func resolve(_ request: ConflictRequest, in shown: SelectedFile? = nil, asking agent: GenerationSetup? = nil) {
        let shown = shown ?? selectedFile
        guard let file = shown.file else { return }
        let index = request.conflict
        point(at: ConflictResolution.Place(path: file.path, index: index))
        if case .askAgent = request { return askAgent(agent, about: index, in: shown) }
        if case .stopAgent = request { return stopAgent(for: file.path, conflict: index) }
        if case .makeCurrent = request { return }
        update(file, failure: "Can't resolve the conflict in \(file.name)") { progress in
            guard progress.cards.indices.contains(index) else { return }
            switch request {
            case .toggle(_, let version): progress.cards[index].toggle(version)
            case .keepBoth: progress.cards[index].kept = .both
            case .swap: progress.cards[index].swap()
            case .edit:
                guard progress.cards[index].draft == nil else { return }
                let draft = ConflictDraft(Self.draft(for: index, of: progress))
                progress.cards[index].draft = draft
                progress.cards[index].draftLines = draft.lineCount
            case .resizeDraft: progress.cards[index].draftLines = progress.cards[index].draft?.lineCount ?? 0
            case .keepDraft:
                guard let draft = progress.cards[index].draft else { return }
                progress.cards[index].own = progress.original.lines(typed: draft.text)
                progress.cards[index].kept = .own
                progress.cards[index].draft = nil
            case .cancelDraft: progress.cards[index].draft = nil
            case .askAgent, .stopAgent, .makeCurrent: break
            }
        }
    }

    /// What writing lines starts from: the ones written before, or what's kept, or
    /// both sides. They end with a newline alone, as what someone types does, and
    /// get the file's own line endings back once they're kept.
    private static func draft(for index: Int, of progress: ConflictResolution.Progress) -> String {
        let card = progress.cards[index]
        let conflict = progress.original.conflicts[index]
        let lines = switch card.kept {
        case nil: card.own ?? progress.original.lines(.both, for: conflict)
        default: card.choice.map { progress.original.lines($0, for: conflict) } ?? []
        }
        var text = String(decoding: lines, as: UTF8.self)
        if progress.original.hasWindowsLineEndings { text = text.replacing("\r\n", with: "\n") }
        return text.hasSuffix("\n") ? String(text.dropLast()) : text
    }

    /// Does what a key does to the current conflict of a file, and says whether it
    /// did anything: 1 and 2 check a side, 3 checks both, E writes lines and C asks
    /// the agent (decision 203).
    func pressConflictKey(_ key: String?, in shown: SelectedFile, asking agent: GenerationSetup?) -> Bool {
        guard let path = shown.file?.path, let index = currentConflict(in: path), shown.shown?.conflicts?.total ?? 0 > 0,
              let card = conflicts.progress(of: path)?.cards[index], card.draft == nil
        else { return false }
        let request: ConflictRequest? = switch key?.lowercased() {
        case "1": .toggle(index, .ours)
        case "2": .toggle(index, .theirs)
        case "3" where !card.isWholeFile: .keepBoth(index)
        case "e" where !card.isWholeFile: .edit(index)
        case "c" where !card.isWholeFile && agent != nil: .askAgent(index)
        default: nil
        }
        guard let request else { return false }
        resolve(request, in: shown, asking: agent)
        return true
    }

    /// Changes what's kept in a conflicted file, writes the file when that changes
    /// what it has, and shows it again. Each change waits for the one before, so
    /// that it starts from what that one wrote.
    ///
    /// The file is staged once every conflict has an answer, which is how git hears
    /// that they're resolved, and taken back out of the index when one hasn't any
    /// more (decision 203).
    private func update(_ file: DiffFile, failure: String, _ change: @escaping (inout ConflictResolution.Progress) -> Void) {
        let path = file.path
        inTurn { [self] in
            guard let before = conflicts.progress(of: path) else { return }
            var progress = before
            change(&progress)
            guard progress != before else { return }
            if progress.versions == nil {
                do {
                    if progress.current != before.current {
                        try await session.write(progress.current, replacing: before.current, at: path, in: worktree)
                    }
                    conflicts.remember(progress, for: path)
                    stageAnswers(file, before: before, after: progress)
                } catch {
                    onFailure?(failure, error)
                }
            } else {
                conflicts.remember(progress, for: path)
                stageAnswers(file, before: before, after: progress)
            }
            await showConflictsAgain(in: path)
        }
    }

    /// Runs something that writes a conflicted file once whatever was asked for
    /// before it is done.
    private func inTurn(_ work: @escaping () async -> Void) {
        let previous = resolving
        resolves += 1
        let number = resolves
        resolving = Task {
            await previous?.value
            await work()
            if number == resolves { resolving = nil }
        }
    }

    /// Tells git what a file's answers come to, when they've changed that.
    private func stageAnswers(_ file: DiffFile, before: ConflictResolution.Progress, after: ConflictResolution.Progress) {
        let wasAnswered = before.left == 0, isAnswered = after.left == 0
        guard wasAnswered || isAnswered, !isJJWorkspace else { return }
        let from: WorktreeChanges.Group = wasAnswered ? .staged : .conflicted
        let file = listed(file, in: from)
        if after.versions != nil {
            guard before.keptSide != after.keptSide else { return }
            apply(after.keptSide.map { .keep($0, of: file, isAgain: wasAnswered) } ?? .putBack(file), from: from)
        } else if wasAnswered != isAnswered {
            apply(isAnswered ? .stage([file]) : .unresolve([file]), from: from)
        } else if before.current != after.current {
            apply(.stageAgain(file), from: from)
        }
    }

    /// Shows a conflicted file with what's kept of it now, wherever it shows.
    private func showConflictsAgain(in path: String) async {
        conflictsChanged(path)
        guard selectedFile.stack == nil, let file = selectedFile.file, file.path == path, let source = selectedFile.source else { return }
        selectedFile.refresh(file, from: source)
        await selectedFile.loading?.value
    }

    /// Reads each conflicted file, for how many conflicts are left and which files
    /// have nothing left to choose.
    private func readConflicts(in changes: WorktreeChanges) {
        readingConflicts?.cancel()
        let paths = changes.conflicted.filter { !$0.isSubmodule }.map(\.path)
            + changes.staged.map(\.path).filter(conflicts.isAnswered)
        guard !paths.isEmpty else {
            readingConflicts = nil
            return
        }
        readingConflicts = Task { [session, worktree] in
            let before = paths.map(conflicts.hasNothingLeft)
            for path in paths {
                _ = try? await conflicts.read(path, in: worktree, from: session, needsBases: false, hasIndex: !isJJWorkspace)
                if Task.isCancelled { return }
            }
            // Whether a file can be staged is on its row.
            if paths.map(conflicts.hasNothingLeft) != before { revision += 1 }
        }
    }

    // MARK: Asking an agent

    /// An agent reading some of a file's conflicts (decisions 60 and 203).
    struct AgentWork: Equatable {
        var id: Int
        var path: String
        var conflicts: Set<Int>
        var agent: NamedAgent
    }

    /// What agents are reading now.
    private(set) var agentWork: [AgentWork] = []
    /// The agents running, by their work's number, which Stop cancels.
    @ObservationIgnored private var agentRuns: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var agentsAsked = 0
    /// Runs an agent's command with its standard input, which tests replace.
    @ObservationIgnored var runAgent: (@Sendable (ProgramCommand, [UInt8]) async throws -> ProgramResult)?

    /// How many lines on each side of a conflict go to the agent with it.
    static let agentContextLines = 8

    /// Whether a conflicted file can go to an agent. In a jj workspace that's
    /// only while the working copy is a fix for the conflict, since otherwise
    /// the file is in a change that carries the conflict, which isn't where
    /// it gets resolved (decision 153).
    var canAskAgentAboutConflicts: Bool {
        !isJJWorkspace || jjFixTarget() != nil
    }

    /// The agent reading a file's conflicts, by its name, while one is.
    var agentAtWork: String? { agentWork.first?.agent.name }

    /// The conflicts in a file that an agent could still say something about, and
    /// that none is reading.
    func conflictsToAskAbout(in path: String) -> [Int] {
        guard canAskAgentAboutConflicts, let progress = conflicts.progress(of: path) else { return [] }
        let read = agentWork.filter { $0.path == path }.reduce(into: Set<Int>()) { $0.formUnion($1.conflicts) }
        return progress.unasked.filter { !read.contains($0) }
    }

    /// Asks the agent Describe runs what it would keep of a file's conflicts, and
    /// adds its answers to their cards. It never checks them itself, so nothing it
    /// says is in the file until someone checks it (decision 203). It's the default
    /// agent from Settings › Agents (decision 89), and it runs as Describe does
    /// (decision 41).
    ///
    /// - Parameters:
    ///   - conflict: The one to ask about, or nil for all that are left.
    ///   - shown: What's showing the file, when it isn't the diff panel.
    func askAgent(_ setup: GenerationSetup?, about conflict: Int? = nil, in shown: SelectedFile? = nil) {
        let shown = shown ?? selectedFile
        guard let setup, let file = shown.file, let sides = shown.shown?.conflicts?.sides, let progress = conflicts.progress(of: file.path) else { return }
        let path = file.path
        let asked = conflictsToAskAbout(in: path).filter { conflict == nil || $0 == conflict }
        guard !asked.isEmpty else { return }
        let agent = setup.named
        let request = ConflictResolutionRequest(
            worktree: worktree,
            path: path,
            ours: .init(name: sides.ours.name, detail: sides.ours.detail),
            theirs: .init(name: sides.theirs.name, detail: sides.theirs.detail),
            conflicts: asked.map { Self.agentConflict($0, of: progress.original, base: progress.cards[$0].base) }
        )
        /// Puts what came of it on the cards, as long as they're for the same file.
        func answer(_ change: @escaping (inout ConflictResolution.Progress, _ position: Int, _ index: Int) -> Void) {
            update(file, failure: "Can't show what \(agent.name) said about \(file.name)") { [original = progress.original] progress in
                guard progress.original == original else { return }
                for (position, index) in asked.enumerated() { change(&progress, position, index) }
            }
        }
        func fail(_ words: String) {
            answer { progress, _, index in progress.notes[index] = .init(words: words, icon: agent.icon, isFailure: true) }
        }
        guard request.fits else { return fail("Too big to send to \(agent.name)") }
        let run = runAgent ?? { [programs = setup.programs] command, input in
            try await programs.run(command, input: input)
        }
        agentsAsked += 1
        let id = agentsAsked
        agentWork.append(AgentWork(id: id, path: path, conflicts: Set(asked), agent: agent))
        agentRuns[id] = Task {
            do {
                let resolution = try await ConflictResolutionWriter.resolve(request, with: setup.agent, run: run)
                try Task.checkCancellation()
                answer { progress, position, index in
                    guard let said = resolution.answers[position] else {
                        progress.notes[index] = .init(words: "\(agent.name) left this one out", icon: agent.icon, isFailure: true)
                        return
                    }
                    guard let lines = said.lines else {
                        progress.notes[index] = .init(words: said.reason, icon: agent.icon, isFailure: false)
                        return
                    }
                    progress.notes[index] = nil
                    progress.cards[index].suggestion = ConflictCard.Suggestion(
                        lines: progress.original.lines(typed: lines), name: "Suggested by \(agent.name)", reason: said.reason,
                        keepTitle: "Keep \(agent.name)'s", keptTitle: "Kept \(agent.name)'s"
                    )
                }
            } catch is CancellationError {
            } catch {
                let output = (error as? CommitMessageError)?.output
                fail([String(describing: error), output].compactMap(\.self).joined(separator: "\n"))
            }
            if !Task.isCancelled { await resolving?.value }
            agentWork.removeAll { $0.id == id }
            agentRuns[id] = nil
        }
    }

    /// Stops the agent reading a file's conflicts, or one of them, which changes
    /// nothing.
    func stopAgent(for path: String, conflict: Int? = nil) {
        for work in agentWork where work.path == path && (conflict.map(work.conflicts.contains) ?? true) { stop(work.id) }
    }

    /// Stops every agent reading conflicts here, as when a jj fix is squashed or
    /// abandoned, which takes away the files they're about (decision 153).
    func forgetAgents() {
        for work in agentWork { stop(work.id) }
    }

    private func stop(_ id: Int) {
        agentRuns.removeValue(forKey: id)?.cancel()
        agentWork.removeAll { $0.id == id }
    }

    /// What a file's cards show beside what they keep.
    ///
    /// - Parameter agent: The agent that can be asked.
    func conflictStatus(of path: String, asking agent: GenerationSetup?) -> ConflictStatus {
        var status = ConflictStatus()
        status.current = currentConflict(in: path)
        if canAskAgentAboutConflicts, let agent {
            status.agent = ConflictStatus.Agent(
                title: "Ask \(agent.named.shortName)", icon: agent.named.icon, help: DiffPanel.agentHelp(agent, worktree: worktree, left: 1, shortcut: "C")
            )
        }
        for work in agentWork where work.path == path {
            for conflict in work.conflicts { status.working[conflict] = "\(work.agent.name) is reading both sides…" }
        }
        for (conflict, note) in conflicts.progress(of: path)?.notes ?? [:] {
            status.notes[conflict] = ConflictStatus.Note(words: note.words, icon: note.icon, canAskAgain: note.isFailure)
        }
        return status
    }

    /// What the cards in view show that can change without their text changing.
    struct ConflictLook: Equatable {
        var selected: String?
        var pointed: ConflictResolution.Place?
        var work: [AgentWork]
        var notes: [String: [Int: ConflictResolution.Note]]
    }

    var conflictLook: ConflictLook {
        let paths = ((loaded?.conflicted ?? []) + (loaded?.staged ?? [])).map(\.path)
        return ConflictLook(
            selected: selectedFile.file?.path, pointed: pointedConflict, work: agentWork,
            notes: Dictionary(paths.compactMap { path in conflicts.progress(of: path).map { (path, $0.notes) } }) { first, _ in first }
        )
    }

    /// A conflict as an agent is sent it, with a few of the file's lines on each
    /// side, but never into the conflicts next to it.
    static func agentConflict(_ index: Int, of file: ConflictedFile, base: [UInt8]? = nil) -> ConflictResolutionRequest.Conflict {
        let conflict = file.conflicts[index]
        let floor = index > 0 ? file.conflicts[index - 1].range.upperBound : 0
        let ceiling = index + 1 < file.conflicts.count ? file.conflicts[index + 1].range.lowerBound : file.bytes.count
        func text(_ bytes: ArraySlice<UInt8>) -> String { String(decoding: bytes, as: UTF8.self) }
        // The lines before end at the conflict's first marker, which starts a line.
        var start = conflict.range.lowerBound
        var lines = 0
        while start > floor, lines <= agentContextLines {
            start -= 1
            if file.bytes[start] == 0x0A { lines += 1 }
        }
        if start > floor || lines > agentContextLines { start += 1 }
        var end = conflict.range.upperBound
        lines = 0
        while end < ceiling, lines < agentContextLines {
            if file.bytes[end] == 0x0A { lines += 1 }
            end += 1
        }
        return ConflictResolutionRequest.Conflict(
            before: text(file.bytes[start..<conflict.range.lowerBound]),
            ours: text(file.bytes[conflict.ours]),
            base: (conflict.base.map { file.bytes[$0] } ?? base?[...]).map(text),
            theirs: text(file.bytes[conflict.theirs]),
            after: text(file.bytes[conflict.range.upperBound..<end])
        )
    }

    /// Puts a file's conflicts back: as Roga first read them when some have an
    /// answer from here, or as git first wrote them otherwise, such as after an
    /// editor or an agent resolved them outside Roga. The lines that someone or an
    /// agent wrote stay on the cards, unchecked.
    func putConflictsBack(in file: DiffFile) {
        let failure = "Can't put the conflicts back in \(file.name)"
        if let progress = conflicts.progress(of: file.path), progress.cards.contains(where: { $0.isResolved || $0.draft != nil }) {
            update(file, failure: failure) { progress in
                for index in progress.cards.indices {
                    progress.cards[index].kept = nil
                    progress.cards[index].draft = nil
                }
            }
            return
        }
        // git writes the conflicts again from its index, which nothing here
        // writes to in a jj workspace (decision 141).
        guard !isJJWorkspace else { return }
        write(file, failure: failure) { [session, worktree] in try await session.putConflictsBack(in: file.path, in: worktree) }
    }

    /// Takes one side's whole version of a conflicted file, which stages it. The
    /// parts that merged cleanly go too, so this is for a file such as a lockfile.
    func keep(_ side: ConflictSide, of file: DiffFile) {
        let version: ConflictVersionID = side == .ours ? .ours : .theirs
        let progress = conflicts.progress(of: file.path)
        // Its card has the two versions, and is where this is taken back.
        if progress?.versions != nil {
            guard progress?.cards[0].keeps(version) == false else { return }
            update(file, failure: "Can't keep a version of \(file.name)") { $0.cards[0].toggle(version) }
            return
        }
        let isStaged = progress?.left == 0
        write(file, failure: "Can't keep a version of \(file.name)") { [self] in
            if isStaged { try await session.unresolve(file.path, in: worktree) }
            try await session.keep(side, of: file.path, in: worktree)
            conflicts.stagedHere([file.path])
        }
    }

    /// Has git write a conflicted file, whatever was kept of it here, and lists the
    /// files again.
    private func write(_ file: DiffFile, failure: String, _ run: @escaping () async throws -> Void) {
        inTurn { [self] in
            await applyingIndexChanges?.value
            conflicts.forget(file.path)
            do {
                try await run()
            } catch {
                onFailure?(failure, error)
            }
            refresh()
            lookAgain()
        }
    }

    // MARK: jj

    /// Changes the working copy through jj, in a jj workspace (decision 142).
    @ObservationIgnored var jjEdits: JJEdits?
    /// The description Split gives what it splits out: what's in the message
    /// box, or the working copy's own description when the box is empty,
    /// which is where jj's editor would start.
    @ObservationIgnored var jjMessage: () -> String = { "" }
    /// Empties the message box once Split has used what was in it, unless
    /// it's been changed since.
    @ObservationIgnored var jjMessageUsed: (String) -> Void = { _ in }
    /// Whether the working copy is stale, so that jj refuses to run until it's
    /// updated.
    @ObservationIgnored var jjWorkspaceIsStale: () -> Bool = { false }

    /// Whether a file of a group in a jj workspace can be squashed, split or
    /// discarded by itself. A conflict waits for conflict stacks, and jj has
    /// a submodule's commit but not its files.
    static func jjCanEdit(_ file: DiffFile, in group: WorktreeChanges.Group) -> Bool {
        group != .conflicted && group != .staged && !file.isSubmodule
    }

    /// Whether a jj edit can start now.
    var canRunJJEdit: Bool {
        isJJWorkspace && jjEdits?.canRun == true && !jjWorkspaceIsStale()
    }

    /// Moves a file into the working copy's parent.
    func jjSquash(_ file: DiffFile, in group: WorktreeChanges.Group) {
        guard canRunJJEdit, Self.jjCanEdit(file, in: group) else { return }
        jjEdits?.run(.squash(.files([file.path])), .squash)
    }

    /// Moves a file into a change of its own, under what's left.
    func jjSplit(_ file: DiffFile, in group: WorktreeChanges.Group) {
        guard canRunJJEdit, Self.jjCanEdit(file, in: group) else { return }
        let message = jjMessage()
        jjEdits?.run(.split(.files([file.path]), message: message), .split) { [weak self] in self?.jjMessageUsed(message) }
    }

    /// Takes a file back to how it is in the working copy's parent.
    func jjDiscard(_ file: DiffFile, in group: WorktreeChanges.Group) {
        guard canRunJJEdit, Self.jjCanEdit(file, in: group) else { return }
        jjEdits?.run(.discard(.files([file.path])), .discard)
    }

    /// What squashes a hunk of the working copy's diff into its parent, by the
    /// index of its header among the patch's lines, or nil when the hunks
    /// showing can't go on their own.
    var hunkSquash: ((Int) -> Void)? {
        guard showsJJHunks else { return nil }
        return { [weak self] header in self?.squashHunk(at: header) }
    }

    /// What splits a hunk into a change of its own, or nil when the hunks
    /// showing can't go on their own.
    var hunkSplit: ((Int) -> Void)? {
        guard showsJJHunks else { return nil }
        return { [weak self] header in self?.splitHunk(at: header) }
    }

    private func squashHunk(at header: Int, of hunks: ShownHunks? = nil) {
        jjHunk(at: header, of: hunks, placedOn: .old, words: .squash) { .squash(.hunk($0)) }
    }

    private func splitHunk(at header: Int, of hunks: ShownHunks? = nil) {
        let message = jjMessage()
        jjHunk(at: header, of: hunks, placedOn: .old, words: .split, then: { [weak self] in self?.jjMessageUsed(message) }) {
            .split(.hunk($0), message: message)
        }
    }

    /// Whether the diff showing is the working copy's hunks, in a jj
    /// workspace, which can each go on their own. As with staging, the only
    /// hunk of a file that's new or gone is the whole file (decision 74).
    private var showsJJHunks: Bool {
        shownHunks.map(canEditJJHunks) ?? false
    }

    private func canEditJJHunks(_ hunks: ShownHunks) -> Bool {
        isJJWorkspace && hunks.group == .unstaged && hunks.file.status == .modified && !hunks.file.isSubmodule
    }

    /// Cuts a hunk out of the patch showing and runs a jj edit with it. Squash
    /// and split place it on the parent's version, which is what git's index
    /// has in a jj workspace, and discarding places it on the file on disk.
    private func jjHunk(
        at header: Int,
        of hunks: ShownHunks? = nil,
        placedOn side: HunkPatch.Side,
        words: JJEdits.Words,
        then: @escaping () -> Void = {},
        edit: (HunkPatch) -> JJEdit
    ) {
        guard canRunJJEdit, let hunks = hunks ?? shownHunks, canEditJJHunks(hunks), let taken = takeHunk(at: header, of: hunks, placedOn: side) else { return }
        // Reading the files again lets the patch's hunks go again, whatever jj
        // said, and shows what it did.
        jjEdits?.run(edit(taken.hunk), words, then: then) { [weak self] in self?.refresh() }
    }

    // MARK: Discarding

    /// Something thrown away that can still be brought back (decision 39).
    struct Discard {
        let changes: DiscardedChanges
        let broughtBackWords: String
    }

    /// A discard of more than one file, or of everything, which asks first.
    enum PendingDiscard {
        /// Where the files are, which the dialog says.
        enum Place: Equatable {
            case folder(String)
            case heading
            case matchingFilter
        }

        case files([DiffFile], from: WorktreeChanges.Group, place: Place)
        case everything(WorktreeChanges)
    }

    /// How many discards can be brought back, one at a time, and how much memory their
    /// patches can take. It's for slips rather than a history, so the oldest go first.
    static let discardLimit = 20
    static let discardedBytesLimit = 128 << 20

    /// Takes back a file's changes, without asking, since Undo brings them back.
    func discard(_ file: DiffFile, in group: WorktreeChanges.Group) {
        guard group.discarding(file) != nil else { return }
        apply(.discard([file], from: group), from: group)
    }

    /// Whether the file selected has something to discard.
    var canDiscardSelectedFile: Bool {
        guard let file = selectedFile.file, let group = selectedFile.group else { return false }
        if isJJWorkspace { return canRunJJEdit && Self.jjCanEdit(file, in: group) }
        return group.discarding(file) != nil
    }

    func discardSelectedFile() {
        guard let file = selectedFile.file, let group = selectedFile.group else { return }
        if isJJWorkspace { return jjDiscard(file, in: group) }
        discard(file, in: group)
    }

    /// Asks whether every file in a group that the filter leaves should go.
    func askToDiscardAll(in group: WorktreeChanges.Group) {
        guard let loaded else { return }
        ask(toDiscard: fileList.matching(loaded[group], in: group), from: group, place: fileList.filter.isEmpty ? .heading : .matchingFilter)
    }

    /// Asks whether every file under a folder of a group should go.
    func askToDiscardFolder(_ path: String, in group: WorktreeChanges.Group) {
        guard let loaded else { return }
        ask(toDiscard: loaded[group].filter { $0.path.hasPrefix(path + "/") }, from: group, place: .folder(path))
    }

    /// One file doesn't ask, wherever it's asked from, because it's the same as
    /// discarding it from its own row.
    private func ask(toDiscard files: [DiffFile], from group: WorktreeChanges.Group, place: PendingDiscard.Place) {
        let files = files.filter { group.discarding($0) != nil }
        if files.count == 1 {
            discard(files[0], in: group)
        } else if !files.isEmpty {
            pendingDiscard = .files(files, from: group, place: place)
        }
    }

    /// Asks whether everything uncommitted should go, from what git says now, because
    /// the row can be right-clicked while its files aren't loaded.
    func askToDiscardEverything() {
        guard canDiscardEverything() else { return }
        // jj asks its own question, and the Operation Log brings it all back.
        if isJJWorkspace { return jjEdits?.run(.discardEverything, .discardEverything) ?? () }
        preparingDiscard = Task {
            do {
                let changes = try await session.status(in: worktree)
                guard changes.hasSomethingToDiscard else { return }
                pendingDiscard = .everything(changes)
            } catch {
                onFailure?("Can't discard the changes", error)
            }
        }
    }

    /// Goes ahead with what's been asked.
    func confirmDiscard() {
        guard let pending = pendingDiscard else { return }
        pendingDiscard = nil
        switch pending {
        case .files(let files, let group, _):
            apply(.discard(files, from: group), from: group)
        case .everything(let changes):
            guard canDiscardEverything() else { return }
            let change = IndexChange.discardEverything(trashing: changes.trashedWhenDiscardingEverything)
            if isSelected, let loaded {
                let changed = change.applied(to: loaded)
                files = .loaded(changed)
                onLoad?(changed)
            }
            indexChanges.append(change)
            startApplyingIndexChanges()
        }
    }

    // MARK: Ignoring

    /// Whether a file of a group can be ignored from its row (decision 131). A
    /// conflict has to be resolved first, and taking a submodule out of the
    /// index would leave its entry in `.gitmodules` behind.
    static func canIgnore(_ file: DiffFile, in group: WorktreeChanges.Group) -> Bool {
        group != .conflicted && !file.isSubmodule
    }

    /// Whether the file selected can be ignored.
    var canIgnoreSelectedFile: Bool {
        guard !isJJWorkspace, isSelected, let file = selectedFile.file, let group = selectedFile.group else { return false }
        return Self.canIgnore(file, in: group)
    }

    func ignoreSelectedFile() {
        guard canIgnoreSelectedFile, let file = selectedFile.file else { return }
        // A repository inside the worktree is listed as a folder, ending with a slash.
        askToIgnore(file.path, isFolder: file.path.hasSuffix("/"))
    }

    /// Finds out what ignoring a path would take, from what git says now, and asks.
    ///
    /// - Parameter path: A file's or a folder's, from the top of the worktree.
    func askToIgnore(_ path: String, isFolder: Bool) {
        // An answer for an earlier path mustn't open its dialog after this one.
        preparingIgnore?.cancel()
        preparingIgnore = Task {
            do {
                let ignoring = try await session.prepareToIgnore(path, isFolder: isFolder, in: worktree)
                try Task.checkCancellation()
                pendingIgnore = PendingIgnore(ignoring)
            } catch is CancellationError {
            } catch {
                let name = path.split(separator: "/").last.map(String.init) ?? path
                onFailure?("Can't ignore \(name)", error)
            }
        }
    }

    /// Goes ahead with the rule that's picked. It goes to git behind the other
    /// changes to the index, since it takes files out of it, and the list
    /// changes when git's new one comes.
    func confirmIgnore() {
        guard let pending = pendingIgnore, pending.pattern != nil || pending.ignoring.existingRule != nil else { return }
        pendingIgnore = nil
        indexChanges.append(.ignore(pending))
        startApplyingIndexChanges()
    }

    /// What takes a hunk of the diff out of the file, by the index of its header among
    /// the patch's lines, or nil when the hunks showing can't be taken out on their own.
    var hunkDiscard: ((Int) -> Void)? {
        if isJJWorkspace {
            guard showsJJHunks else { return nil }
            return { [weak self] header in self?.discardHunk(at: header) }
        }
        guard showsHunks(under: .unstaged) else { return nil }
        return { [weak self] header in self?.discardHunk(at: header) }
    }

    /// What puts a hunk of an unstaged diff into the index, or nil when the hunks
    /// showing can't be staged on their own.
    var hunkStage: ((Int) -> Void)? {
        guard showsHunks(under: .unstaged) else { return nil }
        return { [weak self] header in self?.stageHunk(at: header) }
    }

    /// What takes a hunk of a staged diff back out of the index, or nil when the
    /// hunks showing can't be unstaged on their own.
    var hunkUnstage: ((Int) -> Void)? {
        guard showsHunks(under: .staged) else { return nil }
        return { [weak self] header in self?.unstageHunk(at: header) }
    }

    /// A file's hunks as something shows them.
    struct ShownHunks {
        let file: DiffFile
        let group: WorktreeChanges.Group
        /// The patch that the hunks' headers are places in.
        let patch: FilePatch
    }

    /// The hunks in the diff panel, unless it shows the whole file, which has none
    /// (decision 74).
    private var shownHunks: ShownHunks? {
        guard let shown = selectedFile.shown, case .worktree(_, let group, _) = shown.source, let patch = selectedFile.shownPatch,
              case .patch(let document) = shown.content, document.layout == .hunks
        else { return nil }
        return ShownHunks(file: shown.file, group: group, patch: patch)
    }

    /// What can be done to the hunks of one file, each by the index of its header
    /// among the patch's lines, or nil for what can't.
    struct HunkCommands {
        var discard: ((Int) -> Void)?
        var stage: ((Int) -> Void)?
        var unstage: ((Int) -> Void)?
        var squash: ((Int) -> Void)?
        var split: ((Int) -> Void)?

        var isEmpty: Bool { discard == nil && stage == nil && unstage == nil && squash == nil && split == nil }
    }

    /// What can be done to the hunks of a file that shows somewhere other than the
    /// diff panel.
    ///
    /// - Parameter shown: The hunks as they show when a button is pressed, or nil
    ///   while they don't.
    func hunkCommands(of file: DiffFile, in group: WorktreeChanges.Group, shown: @escaping () -> ShownHunks?) -> HunkCommands {
        func command(_ perform: @escaping (SelectedChanges, Int, ShownHunks) -> Void) -> (Int) -> Void {
            { [weak self] header in
                guard let self, let hunks = shown() else { return }
                perform(self, header, hunks)
            }
        }
        guard file.status == .modified, !file.isSubmodule else { return HunkCommands() }
        if isJJWorkspace {
            guard group == .unstaged else { return HunkCommands() }
            return HunkCommands(
                discard: command { $0.discardHunk(at: $1, of: $2) }, squash: command { $0.squashHunk(at: $1, of: $2) }, split: command { $0.splitHunk(at: $1, of: $2) }
            )
        }
        switch group {
        case .unstaged: return HunkCommands(discard: command { $0.discardHunk(at: $1, of: $2) }, stage: command { $0.stageHunk(at: $1, of: $2) })
        case .staged: return HunkCommands(unstage: command { $0.unstageHunk(at: $1, of: $2) })
        case .untracked, .conflicted: return HunkCommands()
        }
    }

    func discardHunk(at header: Int, of hunks: ShownHunks? = nil) {
        if isJJWorkspace { return jjHunk(at: header, of: hunks, placedOn: .new, words: .discard) { .discard(.hunk($0)) } }
        guard let taken = takeHunk(at: header, of: hunks, from: .unstaged, placedOn: .new) else { return }
        apply(.discardHunk(taken.hunk, of: taken.file, isLast: taken.isLast), from: .unstaged)
    }

    func stageHunk(at header: Int, of hunks: ShownHunks? = nil) {
        guard let taken = takeHunk(at: header, of: hunks, from: .unstaged, placedOn: .old) else { return }
        apply(.stageHunk(taken.hunk, of: taken.file, isLast: taken.isLast), from: .unstaged)
    }

    func unstageHunk(at header: Int, of hunks: ShownHunks? = nil) {
        guard let taken = takeHunk(at: header, of: hunks, from: .staged, placedOn: .new) else { return }
        apply(.unstageHunk(taken.hunk, of: taken.file, isLast: taken.isLast), from: .staged)
    }

    /// Whether the diff showing is a group's hunks that can each go on their own.
    private func showsHunks(under group: WorktreeChanges.Group) -> Bool {
        shownHunks.map { canTake($0, from: group) } ?? false
    }

    /// The only hunk of a file that's new or gone is the whole file.
    private func canTake(_ hunks: ShownHunks, from group: WorktreeChanges.Group) -> Bool {
        !isJJWorkspace && hunks.group == group && hunks.file.status == .modified
    }

    private func takeHunk(
        at header: Int, of hunks: ShownHunks?, from group: WorktreeChanges.Group, placedOn side: HunkPatch.Side
    ) -> (hunk: HunkPatch, file: DiffFile, isLast: Bool)? {
        guard let hunks = hunks ?? shownHunks, canTake(hunks, from: group) else { return nil }
        return takeHunk(at: header, of: hunks, placedOn: side)
    }

    /// Cuts a hunk out of a patch, once for each patch, because its button stays
    /// until the next patch is read, and by then its header is another hunk's.
    private func takeHunk(at header: Int, of hunks: ShownHunks, placedOn side: HunkPatch.Side) -> (hunk: HunkPatch, file: DiffFile, isLast: Bool)? {
        guard loaded != nil, hunks.patch.bytes != hunkTakenFrom, let hunk = hunks.patch.hunk(at: header, placedOn: side) else { return nil }
        hunkTakenFrom = hunks.patch.bytes
        return (hunk, hunks.file, hunks.patch.hunkCount == 1)
    }

    /// Lets a patch's hunks be taken again, once the files' patches have been read
    /// since the last one was: the file can come back to exactly this patch.
    func patchesAreCurrent() {
        guard applyingIndexChanges == nil, indexChanges.isEmpty else { return }
        hunkTakenFrom = nil
    }

    /// Brings back the latest discard, whichever that is, so that one key goes back
    /// through a few slips in a row.
    func undoDiscard() {
        guard let last = discards.popLast() else { return }
        indexChanges.append(.bringBack(last))
        startApplyingIndexChanges()
    }

    private func remember(_ changes: DiscardedChanges, words: (discarded: String, broughtBack: String)) {
        guard changes.canBeBroughtBack else {
            onDiscard?(words.discarded, false)
            return
        }
        discards.append(Discard(changes: changes, broughtBackWords: words.broughtBack))
        while discards.count > Self.discardLimit || discards.reduce(0, { $0 + $1.changes.keptBytes }) > Self.discardedBytesLimit, discards.count > 1 {
            discards.removeFirst()
        }
        onDiscard?(words.discarded, true)
    }

    /// Moves files straight away, and sends the change to git behind that, because
    /// on a large repository, waiting for git and then for a new list after each
    /// press of Space would feel slow. A new list follows and corrects the counts.
    private func apply(_ change: IndexChange, from group: WorktreeChanges.Group) {
        // Everything that stages, unstages, discards or ignores comes here.
        guard !isJJWorkspace, let loaded else { return }
        let before = rows(of: loaded).filter { $0.file != nil }
        let path = selectedFile.file?.path
        let isMovingSelection = selectedFile.group == group && path.map { path in change.files.contains { $0.path == path } } == true
        let place = isMovingSelection ? before.firstIndex { $0.group == group && $0.file?.path == path } : nil

        let changed = change.applied(to: loaded)
        if group == .conflicted { conflicts.stagedHere(change.files.map(\.path)) }
        if let path = change.keptVersion { conflicts.isWriting(path, true) }
        files = .loaded(changed)
        onLoad?(changed)
        if isMovingSelection, selectedFile.stack == nil, let path, change.keepsSelection || conflicts.isAnswered(path),
           let (group, file) = changed.place(of: path, startingWith: group) {
            // A file's cards stay in view as the last one gets an answer.
            selectedFile.refresh(file, from: source(group, changed))
        } else if isMovingSelection, selectedFile.stack != nil, let path {
            // In one scroll a checked file stays where it is, and one that's gone
            // leaves the selection to the file after it.
            if let (group, file) = changed.place(of: path, startingWith: group) {
                selectedFile.show(file, from: source(group, changed))
            } else {
                selectedFile.stack?.selectFile(by: 1)
            }
        } else if let place {
            // What took its place, so that going down a list is one key per file.
            let after = rows(of: changed).filter { $0.file != nil }
            if after.isEmpty {
                selectedFile.show(nil, from: nil)
            } else {
                select(after[min(place, after.count - 1)], in: changed)
            }
        }
        indexChanges.append(change)
        startApplyingIndexChanges()
    }

    private func startApplyingIndexChanges() {
        guard applyingIndexChanges == nil else { return }
        applyingIndexChanges = Task {
            var hasDiscarded = false
            while let next = takeIndexChanges() {
                hasDiscarded = hasDiscarded || next.isDiscard
                do {
                    try await send(next)
                } catch is CancellationError {
                } catch {
                    // Whatever was waiting was based on this working. The new list
                    // shows how things really are. What didn't come back stays ready,
                    // because its patch is the only copy.
                    discards += ([next] + indexChanges).reversed().compactMap(\.broughtBack)
                    for path in indexChanges.compactMap(\.keptVersion) { conflicts.isWriting(path, false) }
                    indexChanges = []
                    hunkTakenFrom = nil
                    // Its card would say that it's kept.
                    if let path = next.keptVersion { conflicts.forget(path) }
                    onFailure?(next.failureTitle, error)
                }
                if let path = next.keptVersion { conflicts.isWriting(path, false) }
            }
            applyingIndexChanges = nil
            let looksAgain = looksAgainAfterIndexChanges
            looksAgainAfterIndexChanges = false
            // Looking again lists the files again too, if they're showing.
            if looksAgain || (hasDiscarded && !isSelected) {
                lookAgain()
            } else {
                refresh()
            }
        }
    }

    /// The oldest change, along with the ones right after it of the same kind, so
    /// that several presses in a row go to one git.
    private func takeIndexChanges() -> IndexChange? {
        guard var change = indexChanges.first else { return nil }
        var taken = 1
        for next in indexChanges.dropFirst() {
            guard let merged = change.merging(next) else { break }
            change = merged
            taken += 1
        }
        indexChanges.removeFirst(taken)
        return change
    }

    private func send(_ change: IndexChange) async throws {
        switch change {
        case .stage(let files): try await session.stage(files, in: worktree)
        case .unstage(let files): try await session.unstage(files, in: worktree)
        case .stageAgain(let file): try await session.stage([file], in: worktree)
        case .unresolve(let files):
            for file in files { try await session.unresolve(file.path, in: worktree) }
        case .keep(let side, let file, let isAgain):
            if isAgain { try await session.unresolve(file.path, in: worktree) }
            try await session.keep(side, of: file.path, in: worktree)
        case .putBack(let file): try await session.putConflictsBack(in: file.path, in: worktree)
        case .stageHunk(let hunk, _, _): try await session.stage(hunk, in: worktree)
        case .unstageHunk(let hunk, _, _): try await session.unstage(hunk, in: worktree)
        case .discard(let files, let group):
            remember(try await session.discard(files, from: group, in: worktree), words: IndexChange.words(discarding: files, from: group))
        case .discardHunk(let hunk, let file, _):
            remember(try await session.discard(hunk, in: worktree), words: ("Discarded a hunk of \(file.name)", "Restored discarded hunk in \(file.name)"))
        case .discardEverything(let files):
            remember(try await session.discardEverything(trashing: files, in: worktree), words: ("Discarded all changes", "Restored discarded changes"))
        case .bringBack(let discard):
            try await session.bringBack(discard.changes, in: worktree)
            hunkTakenFrom = nil
            onDiscard?(discard.broughtBackWords, false)
            showChanges()
        case .ignore(let pending):
            let ignoring = pending.ignoring
            try await session.ignore(ignoring, with: pending.pattern, writingTo: pending.destination, in: worktree)
            onIgnore?(ignoring.tracked.isEmpty ? "Ignored \(ignoring.name)" : "Stopped tracking and ignored \(ignoring.name)")
        }
    }

    func source(_ group: WorktreeChanges.Group, _ changes: WorktreeChanges) -> PatchSource {
        .worktree(path: worktree, group: group, head: changes.head)
    }

    private func startLoading(selectingFirstFile: Bool) {
        loading?.cancel()
        patience?.cancel()
        patience = Task {
            try await Task.sleep(for: SelectedFile.patience)
            try Task.checkCancellation()
            // Looking at the files again leaves the list as it is meanwhile.
            if case .loaded = files, !selectingFirstFile { return }
            files = .loading
        }
        loading = Task { await load(selectingFirstFile: selectingFirstFile) }
    }

    private func load(selectingFirstFile: Bool) async {
        do {
            var changes = try await session.changes(in: worktree)
            try Task.checkCancellation()
            patience?.cancel()
            // It's out of date already. A new list follows once git has them all.
            guard applyingIndexChanges == nil, indexChanges.isEmpty else { return }
            // What was read about a submodule stays on its row until it's been
            // read again, so that the row doesn't lose its words on every look.
            if let loaded { changes.keepSubmodules(readIn: loaded) }
            listings += 1
            onLoad?(changes)
            conflicts.follow(changes, isPartway: isPartway())
            if !isJJWorkspace { changes.addAnswered(conflicts) }
            files = .loaded(changes)
            readSubmodules(in: changes)
            readConflicts(in: changes)
            if selectedFile.stack != nil {
                selectInStack(of: changes, selectingFirstFile: selectingFirstFile)
                return
            }

            if !selectingFirstFile, let group = selectedFile.group, let path = selectedFile.file?.path,
               let file = changes[group].first(where: { $0.path == path })
            {
                selectedFile.refresh(file, from: source(group, changes))
                // The patch showing is as new as it gets, so the guard against taking
                // the same hunk twice has done its job. The file could come back to
                // exactly this patch later.
                await selectedFile.loading?.value
                hunkTakenFrom = nil
                return
            }
            if selectingFirstFile, let preferredPath,
               let group = Self.groups.first(where: { group in changes[group].contains { $0.path == preferredPath } }),
               let file = changes[group].first(where: { $0.path == preferredPath })
            {
                selectedFile.show(file, from: source(group, changes))
                return
            }
            // A filter that leaves none of them leaves the diff panel the first
            // of all.
            let first = rows(of: changes).firstFile.flatMap { row in row.file.flatMap { file in row.group.map { ($0, file) } } }
                ?? Self.groups.lazy.compactMap { group in changes[group].first.map { (group, $0) } }.first
            selectedFile.show(first?.1, from: first.map { source($0.0, changes) })
        } catch is CancellationError {
        } catch {
            patience?.cancel()
            files = .failed(String(describing: error))
            selectedFile.show(nil, from: nil)
        }
    }

    /// Keeps the selection on the same file while the files are in one scroll,
    /// whichever list it's in now, or starts with the first.
    private func selectInStack(of changes: WorktreeChanges, selectingFirstFile: Bool) {
        let wanted = selectingFirstFile ? preferredPath : selectedFile.file?.path
        if let wanted, let (group, file) = changes.place(of: wanted, startingWith: selectedFile.group ?? .unstaged) {
            if selectingFirstFile { selectedFile.show(file, from: source(group, changes)) } else { selectedFile.refresh(file, from: source(group, changes)) }
            return
        }
        let first = StackedFiles.files(of: changes, isJJ: isJJWorkspace, answered: conflicts.answered).first
        selectedFile.show(first?.file, from: first.map { source($0.group, changes) })
    }

    /// Reads what the rows of the submodules among the files say, such as how
    /// far a checkout is behind what's recorded, and adds that to the rows
    /// (decision 75). It reads each submodule's own repository, so it starts
    /// once the list shows, and listing a worktree's files takes no longer than
    /// it did. A row that has changed since it was listed keeps what it has.
    private func readSubmodules(in changes: WorktreeChanges) {
        readingSubmodules?.cancel()
        let groups: [WorktreeChanges.Group] = [.unstaged, .staged]
        guard groups.contains(where: { changes[$0].contains { $0.isSubmodule } }) else {
            readingSubmodules = nil
            return
        }
        submoduleReads += 1
        let number = submoduleReads
        readingSubmodules = Task { [session, worktree] in
            for group in groups {
                let submodules = changes[group].filter(\.isSubmodule)
                guard !submodules.isEmpty,
                      let read = try? await session.submoduleChanges(of: submodules, from: source(group, changes), in: worktree),
                      !Task.isCancelled, var current = loaded
                else { continue }
                current.setSubmodules(read, in: group, asListed: submodules)
                if current != loaded { files = .loaded(current) }
            }
            // Nothing is being read any more, unless a newer list has started
            // reading its own.
            if number == submoduleReads { readingSubmodules = nil }
        }
    }
}

/// One change to a worktree's index that someone asked for.
private enum IndexChange {
    case stage([DiffFile])
    case unstage([DiffFile])
    /// Stages a file that's staged already, after one of its conflicts got another
    /// answer.
    case stageAgain(DiffFile)
    /// Takes files whose conflicts were resolved here back out of the index, so that
    /// git counts them as conflicted again.
    case unresolve([DiffFile])
    /// Takes one side's version of a file that has no conflict markers.
    case keep(ConflictSide, of: DiffFile, isAgain: Bool)
    /// Puts back the conflict of a file that has no markers.
    case putBack(DiffFile)
    case discard([DiffFile], from: WorktreeChanges.Group)
    /// `isLast`, here and in the two below, says that it's the file's only hunk, so
    /// the file leaves its list too.
    case discardHunk(HunkPatch, of: DiffFile, isLast: Bool)
    /// A hunk from `hunk(at:placedOn: .old)`, so that it goes into the index.
    case stageHunk(HunkPatch, of: DiffFile, isLast: Bool)
    case unstageHunk(HunkPatch, of: DiffFile, isLast: Bool)
    case discardEverything(trashing: [DiffFile])
    case bringBack(SelectedChanges.Discard)
    /// Takes a path's tracked files out of the index and adds a rule for it
    /// (decision 131).
    case ignore(PendingIgnore)

    /// The files that leave their list, which the selection can't stay on.
    var files: [DiffFile] {
        switch self {
        case .stage(let files), .unstage(let files), .unresolve(let files), .discard(let files, _): files
        case .stageAgain(let file), .keep(_, let file, _), .putBack(let file): [file]
        case .discardHunk(_, let file, let isLast), .stageHunk(_, let file, let isLast), .unstageHunk(_, let file, let isLast):
            isLast ? [file] : []
        case .discardEverything, .bringBack, .ignore: []
        }
    }

    var isDiscard: Bool {
        switch self {
        case .stage, .unstage, .stageAgain, .unresolve, .keep, .putBack, .stageHunk, .unstageHunk, .ignore: false
        case .discard, .discardHunk, .discardEverything, .bringBack: true
        }
    }

    /// Whether the selected file stays selected in the list it moves to, since it's
    /// still being resolved.
    var keepsSelection: Bool {
        switch self {
        case .stageAgain, .unresolve, .keep, .putBack: true
        default: false
        }
    }

    /// The path of the file that a card says one side's version of is kept.
    var keptVersion: String? {
        switch self {
        case .keep(_, let file, _), .putBack(let file): file.path
        default: nil
        }
    }

    var broughtBack: SelectedChanges.Discard? {
        if case .bringBack(let discard) = self { discard } else { nil }
    }

    var failureTitle: String {
        switch self {
        case .stage(let files): files.count == 1 ? "Can't stage \(files[0].name)" : "Can't stage the files"
        case .unstage(let files): files.count == 1 ? "Can't unstage \(files[0].name)" : "Can't unstage the files"
        case .stageAgain(let file): "Can't stage \(file.name)"
        case .unresolve(let files): files.count == 1 ? "Can't put the conflicts back in \(files[0].name)" : "Can't put the conflicts back"
        case .keep(_, let file, _): "Can't keep a version of \(file.name)"
        case .putBack(let file): "Can't put the conflicts back in \(file.name)"
        case .discard(let files, _): files.count == 1 ? "Can't discard \(files[0].name)" : "Can't discard the files"
        case .discardHunk(_, let file, _): "Can't discard the hunk of \(file.name)"
        case .stageHunk(_, let file, _): "Can't stage the hunk of \(file.name)"
        case .unstageHunk(_, let file, _): "Can't unstage the hunk of \(file.name)"
        case .discardEverything: "Can't discard the changes"
        case .bringBack: "Can't undo the discard"
        case .ignore(let pending): "Can't ignore \(pending.ignoring.name)"
        }
    }

    /// What the title row says about discarding some files, and bringing them back.
    static func words(discarding files: [DiffFile], from group: WorktreeChanges.Group) -> (discarded: String, broughtBack: String) {
        let isOne = files.count == 1
        let named = isOne ? files[0].name : "\(files.count.formatted()) files"
        let goToTrash = files.allSatisfy { group.discarding($0) == .trash }
        return (goToTrash ? "Moved \(named) to the Trash" : "Discarded \(named)", "Restored \(named)")
    }

    /// This and the next one as one, if they're the same kind.
    func merging(_ next: IndexChange) -> IndexChange? {
        switch (self, next) {
        case (.stage(let files), .stage(let more)): .stage(files + more)
        case (.unstage(let files), .unstage(let more)): .unstage(files + more)
        default: nil
        }
    }

    func applied(to changes: WorktreeChanges) -> WorktreeChanges {
        switch self {
        case .stage(let files): changes.staging(files)
        case .unstage(let files): changes.unstaging(files)
        case .stageAgain: changes
        case .keep(_, let file, let isAgain): isAgain ? changes : changes.staging([file])
        case .unresolve(let files): changes.unresolving(files)
        case .putBack(let file): changes.unresolving([file])
        case .discard(let files, _): changes.discarding(files)
        case .discardHunk(_, let file, let isLast): isLast ? changes.discarding([file]) : changes
        // A file's other hunks stay where they are, and the next list says where
        // the moved one went.
        case .stageHunk(_, let file, let isLast): isLast ? changes.staging([file]) : changes
        case .unstageHunk(_, let file, let isLast): isLast ? changes.unstaging([file]) : changes
        // Ignoring nearly always leaves .gitignore changed, so the list waits for
        // git's. Taking the path's files out first could leave it empty, which
        // would take away the row for uncommitted changes until then.
        case .discardEverything: changes.discardingEverything()
        case .bringBack, .ignore: changes
        }
    }
}

extension WorktreeChanges {
    /// How the lists will look once git has staged these files, until git says for
    /// itself. A file with changes on both sides adds up its counts.
    func staging(_ moved: [DiffFile]) -> WorktreeChanges {
        var changes = self
        let paths = Set(moved.map(\.path))
        changes.unstaged.removeAll { paths.contains($0.path) }
        changes.untracked.removeAll { paths.contains($0.path) }
        changes.conflicted.removeAll { paths.contains($0.path) }
        for var file in moved {
            switch file.status {
            case .untracked: file.status = .added
            case .conflicted: file.status = .modified
            default: break
            }
            if let checkout = file.submodule?.checkout {
                // A submodule's uncommitted files stay behind under Unstaged,
                // since staging records only its commit (decision 75).
                if checkout.hasFilesInside, file.newMode == DiffFile.submoduleMode {
                    var left = file
                    left.submodule = SubmoduleChange(
                        checkout: checkout.subtracting(.commitChanged), distance: .counted(ahead: 0, behind: 0), filesInside: file.submodule?.filesInside
                    )
                    changes.unstaged.append(left)
                }
                // Under Staged, both of its commits are recorded ones.
                file.submodule?.checkout = nil
                file.submodule?.filesInside = nil
            }
            Self.add(file, to: &changes.staged)
        }
        changes.staged.sort { $0.path < $1.path }
        changes.unstaged.sort { $0.path < $1.path }
        return changes
    }

    /// How the lists will look once these files are conflicted again, until git says
    /// for itself.
    func unresolving(_ moved: [DiffFile]) -> WorktreeChanges {
        var changes = self
        let paths = Set(moved.map(\.path))
        changes.staged.removeAll { paths.contains($0.path) }
        changes.unstaged.removeAll { paths.contains($0.path) }
        changes.conflicted.removeAll { paths.contains($0.path) }
        for var file in moved {
            file.status = .conflicted
            changes.conflicted.append(file)
        }
        changes.conflicted.sort { $0.path < $1.path }
        return changes
    }

    /// Adds the files whose conflicts have answers that make them what they are in
    /// `HEAD`, which git doesn't list, so that their answers can still be changed.
    mutating func addAnswered(_ conflicts: ConflictResolution) {
        let missing = conflicts.answered.subtracting((conflicted + staged).map(\.path))
        guard !missing.isEmpty else { return }
        staged += missing.map { path in
            var file = DiffFile(status: .modified, path: path, oldMode: 0o100644, newMode: 0o100644)
            file.lines = DiffFile.LineCounts(added: 0, removed: 0)
            return file
        }
        staged.sort { $0.path < $1.path }
    }

    /// How the lists will look once git has taken these files back out of the
    /// index, until git says for itself.
    func unstaging(_ moved: [DiffFile]) -> WorktreeChanges {
        var changes = self
        let paths = Set(moved.map(\.path))
        changes.staged.removeAll { paths.contains($0.path) }
        for var file in moved {
            switch file.status {
            case .added, .copied:
                file.status = .untracked
                file.oldPath = nil
                changes.untracked.append(file)
            case .renamed:
                // The new path isn't tracked, and the old one is gone from the disk.
                var old = file
                old.status = .deleted
                old.path = file.oldPath ?? file.path
                old.oldPath = nil
                Self.add(old, to: &changes.unstaged)
                file.status = .untracked
                file.oldPath = nil
                changes.untracked.append(file)
            default:
                // A submodule's row under Unstaged compares what's recorded
                // with its checkout, which is on the commit that was staged.
                if file.submodule != nil, file.newMode == DiffFile.submoduleMode { file.submodule?.checkout = [.commitChanged] }
                Self.add(file, to: &changes.unstaged)
            }
        }
        changes.unstaged.sort { $0.path < $1.path }
        changes.untracked.sort { $0.path < $1.path }
        return changes
    }

    /// How the lists will look once these files have gone. One that's staged too is
    /// still uncommitted, so it still counts.
    func discarding(_ files: [DiffFile]) -> WorktreeChanges {
        var changes = self
        let paths = Set(files.map(\.path))
        changes.unstaged.removeAll { paths.contains($0.path) }
        changes.untracked.removeAll { paths.contains($0.path) }
        changes.fileCount -= paths.subtracting(changes.staged.map(\.path)).count
        return changes
    }

    /// How the lists will look once everything Roga can discard has gone.
    func discardingEverything() -> WorktreeChanges {
        var changes = self
        changes.staged = []
        changes.unstaged = unstaged.filter { Group.unstaged.discarding($0) == nil }
        changes.untracked = untracked.filter { Group.untracked.discarding($0) == nil }
        changes.fileCount = changes.conflicted.count + changes.unstaged.count + changes.untracked.count
        return changes
    }

    /// Whether going back to `HEAD` would do anything, because a repository inside the
    /// worktree or a submodule can be all there is, and those stay.
    var hasSomethingToDiscard: Bool {
        !staged.isEmpty
            || unstaged.contains { Group.unstaged.discarding($0) != nil }
            || untracked.contains { Group.untracked.discarding($0) != nil }
    }

    /// Gives each submodule's row what was read about it when it was last
    /// listed, as long as the row is the same: its commits, and what status says
    /// about its checkout. A newer reading replaces it.
    mutating func keepSubmodules(readIn previous: WorktreeChanges) {
        for group in [Group.unstaged, .staged] {
            let read = previous[group].filter { $0.submodule?.distance != nil }
            guard !read.isEmpty else { continue }
            update(group) { files in
                for index in files.indices where files[index].isSubmodule {
                    let file = files[index]
                    guard let before = read.first(where: { $0.path == file.path }), before.isSameRow(as: file) else { continue }
                    files[index].submodule = before.submodule
                }
            }
        }
    }

    /// Adds what was read about some submodules to their rows in a group, for
    /// the rows that are still as they were listed.
    mutating func setSubmodules(_ read: [String: SubmoduleChange], in group: Group, asListed listed: [DiffFile]) {
        update(group) { files in
            for index in files.indices where files[index].isSubmodule {
                let file = files[index]
                guard let change = read[file.path], let before = listed.first(where: { $0.path == file.path }), before.isSameRow(as: file) else { continue }
                files[index].submodule = change
            }
        }
    }

    private mutating func update(_ group: Group, _ change: (inout [DiffFile]) -> Void) {
        switch group {
        case .conflicted: change(&conflicted)
        case .unstaged: change(&unstaged)
        case .untracked: change(&untracked)
        case .staged: change(&staged)
        }
    }
}

private extension DiffFile {
    /// Whether another listing's row is this one unchanged, as far as a list
    /// of files can tell: the same change between the same two objects, and for
    /// a submodule, the same said about its checkout.
    func isSameRow(as other: DiffFile) -> Bool {
        status == other.status && oldMode == other.oldMode && newMode == other.newMode && oldID == other.oldID && newID == other.newID
            && submodule?.checkout == other.submodule?.checkout
    }
}

extension WorktreeChanges {

    private static func add(_ file: DiffFile, to list: inout [DiffFile]) {
        guard let index = list.firstIndex(where: { $0.path == file.path }) else {
            list.append(file)
            return
        }
        if let lines = file.lines, let others = list[index].lines {
            list[index].lines = DiffFile.LineCounts(added: lines.added + others.added, removed: lines.removed + others.removed)
        }
    }
}
