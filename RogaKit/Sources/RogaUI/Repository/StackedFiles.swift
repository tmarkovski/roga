import AppKit
import DiffUI
import Foundation
import GitCore
import IconUI
import Observation
import RepositoryEngine
import SwiftUI
import ThemeUI

/// Every file of what's selected in history, in one scroll, each with its diff
/// under its row (decision 189): a worktree's uncommitted changes, a commit's, a
/// comparison's or a stash's.
///
/// `SelectedChanges` and `SelectedCommit` list the files, as they do for the
/// panels under history, and stage and discard them. This reads the files'
/// patches, says which are open and what each row has, and hands
/// `DiffStackController` what it needs to place them.
@Observable
final class StackedFiles {
    /// What the files belong to, which says when the scroll starts over.
    enum Subject: Equatable {
        case changes(worktree: String)
        case commit(SelectedCommit.Subject)
    }

    /// A row's file. A partly staged one has two rows: what's left to stage, and
    /// under it what's staged.
    struct Key: Hashable, Sendable {
        enum Part: Hashable, Sendable {
            case file
            case staged
            /// One list of a stash, which can have a file in more than one.
            case group(WorktreeChanges.Group?)
        }

        var path: String
        var part = Part.file
    }

    /// What the check on a file's row says, which is what git's index has of it.
    enum Check: Equatable {
        case off
        case on
        /// Some of the file is staged.
        case partly
        /// There's nothing to check: it has conflicts left, or it's a submodule whose
        /// own buttons say what's right for it (decision 75).
        case unavailable
    }

    struct Row: Identifiable, Equatable {
        var key: Key
        var file: DiffFile
        var group: WorktreeChanges.Group?
        var source: PatchSource
        /// Nil for a file that can't be staged, as a commit's.
        var check: Check?
        /// Whether it shows its conflicts as cards, which it goes on doing once each
        /// of them has an answer (decision 203).
        var isConflict = false

        var id: Key { key }
        /// Whether this is what's staged of a file that has more to stage.
        var isStagedPart: Bool { key.part == .staged }
        /// What its check says as far as folding goes. Resolving a file's last
        /// conflict checks it, and its cards stay open for a change of mind.
        fileprivate var checkForFolding: Check? { isConflict ? .unavailable : check }
    }

    /// Files with more changed lines than this start out folded.
    static let longest = 500
    /// A file is built while scrolling when it has no more rows than this, rather
    /// than showing empty for a moment.
    static let buildsAtOnce = 200
    /// How tall a file's row is.
    static let rowHeight: CGFloat = 36
    /// How tall what's under a row is until it's been measured.
    private static let noteHeight: CGFloat = 48

    private(set) var subject: Subject?
    /// Every file, in the order they're in.
    private(set) var rows: [Row] = []
    @ObservationIgnored private var indexes: [Key: Int] = [:]
    /// The files that someone folded or opened, and what their check said then:
    /// checking a file folds it, whatever it was before.
    private var folds: [Key: (isOpen: Bool, check: Check?)] = [:]
    /// Whether every file starts folded, as they do until someone presses Open
    /// Every File, and again once they press Fold Every File. It's read as
    /// something else is selected, so that a press in one window doesn't fold
    /// what's being read in another.
    private var startsFolded = true
    @ObservationIgnored var defaults = UserDefaults.standard
    /// The files that show whole, rather than as the setting has it.
    private(set) var wholeFiles: Set<Key> = []

    /// The row the keys and the menu commands act on.
    var selectedKey: Key? {
        guard let path = selectedFile.file?.path else { return nil }
        let group = selectedFile.group
        return (rows.first { $0.file.path == path && $0.group == group } ?? rows.first { $0.file.path == path })?.key
    }

    /// Where everything is placed. The window shows its scroll view.
    @ObservationIgnored let stack = DiffStackController()
    /// The environment around the scroll, which the views inside it are drawn in,
    /// since they're in AppKit ones and don't get it from around them.
    var environment = EnvironmentValues()
    /// Whether the keyboard goes to the files, rather than to one's text, which is
    /// when the selected one looks it.
    private(set) var hasKeyboard = false

    /// What's been read of each file.
    private enum Content {
        case patch(DiffStackPatch, version: Int)
        /// There's nothing to show of it, for the reason in `notes`.
        case nothing
    }

    /// What there is to say about a file that has no lines to show.
    struct Note: Equatable {
        var text: String
        var isFailure = false
    }

    private var notes: [Key: Note] = [:]

    @ObservationIgnored private var contents: [Key: Content] = [:]
    /// The files whose patches are on their way from the one git that reads many.
    @ObservationIgnored private var expected: Set<Key> = []
    /// The files that git has no one command for, which were read one at a time.
    @ObservationIgnored private var readAlone: Set<Key> = []
    @ObservationIgnored private(set) var reading: Task<Void, Never>?
    @ObservationIgnored private var readingAgain: Task<Void, Never>?
    /// The gaps between hunks that someone opened, by the hunk each comes before,
    /// and the whole files that their lines come from.
    @ObservationIgnored private var openGaps: [Key: Set<Int>] = [:]
    @ObservationIgnored private var wholePatches: [Key: FilePatch] = [:]

    /// Conflicted files and submodules, which show something other than a patch,
    /// are each read as the diff panel reads its one file.
    @ObservationIgnored private var readers: [Key: SelectedFile] = [:]
    @ObservationIgnored private var following: [Key: Task<Void, Never>] = [:]
    @ObservationIgnored private var readerVersions: [Key: (document: ObjectIdentifier, version: Int)] = [:]
    /// How tall the notes are, and what a row has under its own line.
    @ObservationIgnored private var heights: [Key: CGFloat] = [:]
    @ObservationIgnored private var extraHeights: [Key: CGFloat] = [:]

    @ObservationIgnored private var lastVersion = 0
    /// The version of the files that haven't been read, which changes when it's
    /// time to ask for them again.
    @ObservationIgnored private var unreadVersion = 0

    /// Whether the two sides are beside each other, and how much of each file
    /// shows, as Settings keeps them.
    @ObservationIgnored private(set) var isSideBySide = false
    @ObservationIgnored private(set) var layout = DiffLayout.stored()

    /// Whether the message has scrolled away, which puts Commit in the bar.
    private(set) var isBarHeld = false

    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String
    @ObservationIgnored let changes: SelectedChanges
    @ObservationIgnored let commit: SelectedCommit
    @ObservationIgnored var isJJWorkspace = false
    /// What the buttons on a submodule's row run.
    @ObservationIgnored var submoduleCommands: SubmoduleCommands?
    /// Names the sides of a file's conflicts.
    @ObservationIgnored var nameConflicts: (_ labels: (ours: String, theirs: String, base: String?)?) async -> ConflictSides = { _ in ConflictNaming().sides(oursLabel: "HEAD", theirsLabel: "") }

    private var selectedFile: SelectedFile { commit.selectedFile }

    init(session: RepositorySession, worktree: String, changes: SelectedChanges, commit: SelectedCommit) {
        self.session = session
        self.worktree = worktree
        self.changes = changes
        self.commit = commit
        stack.source = self
        stack.focusChanged = { [weak self] in self?.hasKeyboard = $0 }
        // By then half of the message's Commit button has gone.
        stack.leadFoot = BoxRow.height / 2
        stack.barHeldChanged = { [weak self] in self?.isBarHeld = $0 }
        stack.keyPressed = { [weak self] in
            self?.stack.stopRepeatingClicks()
            return self?.handle($0) ?? false
        }
        changes.conflictsChanged = { [weak self] path in self?.readConflictsAgain(of: path) }
    }

    isolated deinit {
        reading?.cancel()
        readingAgain?.cancel()
    }

    // MARK: What it shows

    /// One file of a worktree's changes, whichever lists it's in: its own row's,
    /// and what's staged of it when that's only some.
    struct ListedFile {
        var file: DiffFile
        var group: WorktreeChanges.Group
        var stagedPart: DiffFile?
        var isConflict = false
    }

    /// The files of a worktree's changes in one list, by their paths, with the
    /// conflicts first. Where a file is doesn't depend on what's staged of it, so
    /// checking one moves nothing.
    ///
    /// - Parameter answered: The files whose conflicts all have an answer, which
    ///   stay with the conflicts though they're staged.
    static func files(of changes: WorktreeChanges, isJJ: Bool, answered: Set<String> = []) -> [ListedFile] {
        var staged = Dictionary(changes.staged.map { ($0.path, $0) }) { first, _ in first }
        var conflicts = changes.conflicted.map { ListedFile(file: $0, group: .conflicted, isConflict: !$0.isSubmodule) }
        let conflicted = Set(changes.conflicted.map(\.path))
        for path in answered.subtracting(conflicted) {
            if let file = staged.removeValue(forKey: path) { conflicts.append(ListedFile(file: file, group: .staged, isConflict: true)) }
        }
        conflicts.sort { $0.file.path.utf8.lexicographicallyPrecedes($1.file.path.utf8) }
        var files: [ListedFile] = []
        for group in [WorktreeChanges.Group.unstaged, .untracked] {
            for file in changes[group] {
                files.append(ListedFile(file: file, group: group, stagedPart: staged.removeValue(forKey: file.path)))
            }
        }
        files += staged.values.map { ListedFile(file: $0, group: .staged) }
        files.sort { $0.file.path.utf8.lexicographicallyPrecedes($1.file.path.utf8) }
        return conflicts + files
    }

    private func check(_ file: ListedFile) -> Check {
        switch file.group {
        case .conflicted: return changes.canToggle(file.file, in: .conflicted) ? .off : .unavailable
        case .staged: return .on
        case .unstaged, .untracked:
            if let staging = file.file.submoduleStaging, staging != .recordsNewCommits { return .unavailable }
            return file.stagedPart == nil ? .off : .partly
        }
    }

    /// Which list of uncommitted files the patches were read for.
    @ObservationIgnored private var listingRead: Int?

    /// Shows what `SelectedChanges` and `SelectedCommit` list now. Until a commit's
    /// files are listed, the ones before stay.
    func follow() {
        if changes.isSelected {
            guard case .loaded(let changed) = changes.files else { return clear() }
            show(changed)
            return
        }
        guard case .loaded(let groups) = commit.files, let listed = commit.listed else { return clear() }
        if case .submodule(let submodule) = listed {
            show([Row(key: Key(path: submodule.path), file: submodule.file, source: .submodule(worktree: worktree))], of: .commit(listed))
        } else {
            show(groups, of: listed)
        }
    }

    /// Shows what's uncommitted, or a newer list of it.
    func show(_ changed: WorktreeChanges) {
        var rows: [Row] = []
        for listed in Self.files(of: changed, isJJ: isJJWorkspace, answered: changes.conflicts.answered) {
            rows.append(Row(
                key: Key(path: listed.file.path), file: listed.file, group: listed.group, source: changes.source(listed.group, changed),
                check: isJJWorkspace ? nil : check(listed), isConflict: listed.isConflict
            ))
            if let staged = listed.stagedPart, !isJJWorkspace {
                rows.append(Row(
                    key: Key(path: staged.path, part: .staged), file: staged, group: .staged, source: changes.source(.staged, changed), check: .on
                ))
            }
        }
        // Staging a file moves it from one list to another before git has been
        // asked to, so its patch is read once git has listed the files again.
        let isNewListing = changes.listings != listingRead
        listingRead = changes.listings
        show(rows, of: .changes(worktree: worktree), readsAgain: isNewListing)
    }

    /// Shows the files of what's selected in history.
    func show(_ groups: [SelectedCommit.FileGroup], of subject: SelectedCommit.Subject) {
        show(groups.flatMap { group in
            group.files.map { file in
                Row(
                    key: Key(path: file.path, part: groups.count > 1 ? .group(group.group) : .file), file: file, group: group.group, source: group.source,
                    isConflict: group.group == .conflicted && !file.isSubmodule
                )
            }
        }, of: .commit(subject))
    }

    /// Shows nothing, while something else is being listed.
    private func clear() {
        guard subject != nil else { return }
        show([], of: nil)
    }

    /// - Parameter readsAgain: Whether the files may have changed since their
    ///   patches were read, which a commit's can't.
    private func show(_ newRows: [Row], of subject: Subject?, readsAgain: Bool = false) {
        let isNew = subject != self.subject
        if isNew {
            self.subject = subject
            contents = [:]
            notes = [:]
            originals = [:]
            readAlone = []
            openGaps = [:]
            wholePatches = [:]
            folds = [:]
            startsFolded = Self.startsFolded(in: defaults)
            wholeFiles = []
            heights = [:]
            extraHeights = [:]
            readers = [:]
            readerVersions = [:]
            following.values.forEach { $0.cancel() }
            following = [:]
        }
        let old = rows
        if rows != newRows {
            rows = newRows
            indexes = Dictionary(newRows.enumerated().map { ($1.key, $0) }) { first, _ in first }
        }
        let keys = Set(indexes.keys)
        if !isNew {
            // A file that moved to another list still shows what it did until git
            // has said what it has there.
            contents = contents.filter { keys.contains($0.key) }
            originals = originals.filter { keys.contains($0.key) }
            // One whose conflicts were taken care of somewhere else shows its patch.
            let read = Set(rows.lazy.filter(isRead).map(\.key))
            for key in Set(old.map(\.key)).subtracting(read) {
                readers[key] = nil
                following.removeValue(forKey: key)?.cancel()
            }
        }
        // The file whose history this is from opens however the others start.
        let followedKey = isNew ? selectedKey.flatMap { key in
            key.path == (changes.isSelected ? changes.preferredPath : commit.preferredPath) ? key : nil
        } : nil
        if startsFolded, let followedKey, let row = row(followedKey) { folds[followedKey] = (isOpenUnlessFolded(row), row.checkForFolding) }
        if isNew || readsAgain { read() }
        place(fromStart: isNew)
        stack.prepareAgain()
        // Rows that say something else about the same file.
        stack.refill()
        if let followedKey { stack.scroll(to: followedKey) }
        if !selectedFile.findText.isEmpty { search(for: selectedFile.findText, keepsPlace: !isNew) }
    }

    func row(_ key: Key) -> Row? {
        // Read even when there's no such file, so that a view that asked for
        // one hears when it's back.
        let rows = rows
        return indexes[key].flatMap { rows.indices.contains($0) && rows[$0].key == key ? rows[$0] : nil }
    }

    /// Whether a file's diff shows under its row.
    func isOpen(_ row: Row) -> Bool {
        if let fold = folds[row.key], fold.check == row.checkForFolding { return fold.isOpen }
        // A conflict is what's left to do, so it's open from the start.
        if row.isConflict, case .changes = subject { return true }
        return !startsFolded && isOpenUnlessFolded(row)
    }

    /// Whether a file starts open while they don't all start folded. What's staged
    /// is done with, so it's folded, and so are files that are gone and the longest
    /// ones.
    private func isOpenUnlessFolded(_ row: Row) -> Bool {
        if row.check == .on || row.file.status == .deleted { return false }
        return row.file.changedLines <= Self.longest
    }

    func toggleOpen(_ key: Key) {
        guard let row = row(key) else { return }
        folds[key] = (!isOpen(row), row.checkForFolding)
        update(key)
    }

    var areAllOpen: Bool { rows.allSatisfy(isOpen) }

    /// Whether every file starts folded, which they do for someone who hasn't
    /// pressed Fold Every File or Open Every File yet.
    static func startsFolded(in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: DiffSettings.startsFolded) as? Bool ?? true
    }

    /// Folds or opens every file, and has the files of whatever is selected next
    /// start that way. Opening them all opens the longest ones only here.
    func setAllOpen(_ isOpen: Bool) {
        startsFolded = !isOpen
        defaults.set(startsFolded, forKey: DiffSettings.startsFolded)
        for row in rows { folds[row.key] = (isOpen, row.checkForFolding) }
        place()
    }

    /// Follows Settings, the View menu and the bar's own buttons.
    func follow(layout: DiffLayout, isSideBySide: Bool, wrapsLines: Bool = false, font: CodeFont) {
        stack.wrapsLines = wrapsLines
        let hasNewLayout = layout != self.layout
        guard hasNewLayout || isSideBySide != self.isSideBySide || font != stack.font else { return }
        self.layout = layout
        self.isSideBySide = isSideBySide
        if hasNewLayout { wholeFiles = [] }
        for (key, content) in contents {
            if case .patch(let shown, _) = content, shown.layout == self.layout(of: key) { set(shown.opened, of: key, layout: shown.layout) }
        }
        for key in readers.keys { readerVersions[key] = nil }
        stack.font = font
        // git prints another patch for the whole file, and until it has, each
        // file shows the one it has.
        if hasNewLayout { read() }
        place()
        readers.values.forEach { $0.followCodeFont() }
        readers.keys.forEach(followReader)
    }

    /// Shows all of a file's lines, or goes back to its hunks.
    func toggleWholeFile(_ key: Key) {
        if wholeFiles.remove(key) == nil { wholeFiles.insert(key) }
        guard let row = row(key) else { return }
        if !isOpen(row) { folds[key] = (true, row.checkForFolding) }
        update(key)
        Task { await read(row) }
    }

    func showsWholeFile(_ key: Key) -> Bool { layout(of: key) == .inline }

    private func layout(of key: Key) -> DiffLayout {
        wholeFiles.contains(key) ? (layout == .inline ? .hunks : .inline) : layout
    }

    // MARK: Reading patches

    private func nextVersion() -> Int {
        lastVersion += 1
        return lastVersion
    }

    /// Whether a file shows something other than a patch.
    private func isRead(byReader row: Row) -> Bool { row.file.isSubmodule || row.isConflict }

    /// Reads every file's patch, with one git for each place they come from. What's
    /// showing stays until what's new is there.
    private func read() {
        reading?.cancel()
        readingAgain?.cancel()
        unreadVersion = nextVersion()
        var sources: [(source: PatchSource, rows: [Row])] = []
        for row in rows where !isRead(byReader: row) && SelectedFile.note(for: row.file) == nil {
            // Those that show whole when the rest don't are read on their own.
            guard !wholeFiles.contains(row.key), row.group != .untracked else { continue }
            if let index = sources.firstIndex(where: { $0.source == row.source }) {
                sources[index].rows.append(row)
            } else {
                sources.append((row.source, [row]))
            }
        }
        expected = Set(sources.flatMap(\.rows).map(\.key))
        let isWhole = layout == .inline
        let layout = layout
        reading = Task {
            for (source, rows) in sources {
                let keys = Dictionary(rows.map { ($0.file.path, $0.key) }) { first, _ in first }
                do {
                    for try await batch in session.patches(of: rows.map(\.file), from: source, wholeFile: isWhole) {
                        try Task.checkCancellation()
                        for (path, patch) in batch {
                            guard let key = keys[path] else { continue }
                            expected.remove(key)
                            readAlone.remove(key)
                            store(patch, of: key, layout: layout)
                        }
                        place()
                    }
                } catch is CancellationError {
                    return
                } catch {
                    // Reading a file on its own says what's wrong with it.
                }
                guard !Task.isCancelled else { return }
                // What git left out is read as it comes into view.
                expected.subtract(keys.values)
                let left = keys.values.filter { contents[$0] == nil || isStale($0, in: layout) }
                if !left.isEmpty {
                    unreadVersion = nextVersion()
                    place()
                }
            }
            readingAgain = Task { await readAgain() }
            await readingAgain?.value
            guard !Task.isCancelled else { return }
            changes.patchesAreCurrent()
            if !selectedFile.findText.isEmpty { search(for: selectedFile.findText, keepsPlace: true) }
        }
        for (key, reader) in readers {
            guard let row = row(key) else { continue }
            reader.refresh(row.file, from: row.source)
            followReader(key)
        }
    }

    /// Whether what's been read of a file is in a layout that isn't chosen any
    /// more.
    private func isStale(_ key: Key, in layout: DiffLayout) -> Bool {
        if case .patch(let patch, _) = contents[key] { patch.layout != layout } else { false }
    }

    /// Reads the files again that were read on their own: they may have changed,
    /// and nothing else says so.
    private func readAgain() async {
        for key in readAlone {
            guard let row = row(key), !Task.isCancelled else { continue }
            await read(row)
        }
    }

    /// Reads one file's patch on its own, as the diff panel reads its file.
    private func read(_ row: Row) async {
        let layout = layout(of: row.key)
        do {
            let patch = try await session.patch(of: row.file, from: row.source, wholeFile: layout == .inline)
            try Task.checkCancellation()
            guard self.row(row.key)?.source == row.source, layout == self.layout(of: row.key) else { return }
            readAlone.insert(row.key)
            store(patch, of: row.key, layout: layout)
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            contents[row.key] = .nothing
            notes[row.key] = Note(text: String(describing: error), isFailure: true)
        }
        update(row.key)
    }

    /// Keeps a file's patch, unless it says what the one showing does.
    private func store(_ patch: FilePatch, of key: Key, layout: DiffLayout) {
        guard let row = row(key) else { return }
        guard !patch.lines.isEmpty else {
            contents[key] = .nothing
            originals[key] = nil
            notes[key] = Note(text: SelectedFile.note(for: patch, of: row.file, from: row.source, isJJ: isJJWorkspace))
            return
        }
        if case .patch(let shown, _) = contents[key], shown.layout == layout, originals[key]?.hasSameLines(as: patch) == true,
           shown.keepsFirstGap == keepsFirstGap(row), shown.isSideBySide == isSideBySide {
            // The headers can differ, and taking a hunk goes by the newer ones.
            originals[key] = patch
            return
        }
        let gaps = openGaps[key]
        let hadHunks = originals[key]?.hunkCount
        originals[key] = patch
        wholePatches[key] = nil
        set(OpenedPatch(patch), of: key, layout: layout)
        // What someone opened between the hunks opens again once its lines have
        // been read, unless the file has other hunks now.
        openGaps[key] = nil
        if layout == .hunks, let gaps, hadHunks == patch.hunkCount {
            Task { await setGaps(gaps, of: key) }
        }
    }

    /// The patches as git printed them, which taking a hunk cuts from.
    @ObservationIgnored private var originals: [Key: FilePatch] = [:]

    private func set(_ opened: OpenedPatch, of key: Key, layout: DiffLayout) {
        guard let row = row(key) else { return }
        let patch = DiffStackPatch(opened, layout: layout, isSideBySide: isSideBySide, keepsFirstGap: keepsFirstGap(row))
        contents[key] = .patch(patch, version: nextVersion())
    }

    /// The first hunk needs a band when it has buttons, even at the top of a file.
    private func keepsFirstGap(_ row: Row) -> Bool { !hunkCommands(row).isEmpty }

    /// Shows or hides the lines before a hunk.
    private func toggleGap(_ hunk: Int, of key: Key) {
        var gaps = openGaps[key] ?? []
        if gaps.remove(hunk) == nil { gaps.insert(hunk) }
        Task { await setGaps(gaps, of: key) }
    }

    private func setGaps(_ gaps: Set<Int>, of key: Key) async {
        guard let row = row(key), let patch = originals[key] else { return }
        do {
            if !gaps.isEmpty, wholePatches[key] == nil {
                let whole = try await session.patch(of: row.file, from: row.source, wholeFile: true)
                // The file can have been read again meanwhile.
                guard originals[key]?.bytes == patch.bytes else { return }
                wholePatches[key] = whole
            }
            openGaps[key] = gaps.isEmpty ? nil : gaps
            set(wholePatches[key].map { OpenedPatch(patch, opening: gaps, from: $0) } ?? OpenedPatch(patch), of: key, layout: .hunks)
            update(key)
        } catch {
            changes.onFailure?("Can't show more of \(row.file.name)", error)
        }
    }

    // MARK: Conflicts and submodules

    /// What reads a conflicted file or a submodule, which starts as it comes into
    /// view.
    func reader(_ key: Key) -> SelectedFile? { readers[key] }

    private func startReader(_ row: Row) {
        guard readers[row.key] == nil else { return }
        let reader = SelectedFile(session: session, worktree: worktree)
        reader.isJJWorkspace = isJJWorkspace
        reader.conflictResolution = changes.conflicts
        reader.nameConflicts = nameConflicts
        reader.layout = { .hunks }
        readers[row.key] = reader
        reader.show(row.file, from: row.source)
        followReader(row.key)
    }

    /// Places a file again once its reader has something else to show.
    private func followReader(_ key: Key) {
        following[key]?.cancel()
        guard let reader = readers[key] else { return }
        following[key] = Task {
            await reader.loading?.value
            guard !Task.isCancelled else { return }
            update(key)
            if let wanted = wantedConflict, wanted.path == key.path { reveal(wanted, in: key) }
        }
    }

    private func readConflictsAgain(of path: String) {
        for row in rows where row.file.path == path && row.isConflict {
            guard let reader = readers[row.key] else { continue }
            reader.refresh(row.file, from: row.source)
            followReader(row.key)
        }
    }

    /// Whether any file has conflicts to resolve here, or had some that have an
    /// answer now.
    var hasConflicts: Bool {
        guard case .changes = subject else { return false }
        return rows.contains(where: \.isConflict)
    }

    /// The conflict to bring into view once its file has been read.
    @ObservationIgnored private var wantedConflict: ConflictResolution.Place?

    /// Goes to the next conflict or the one before from the bar's arrows. The pane
    /// can scroll a card under the pointer then, and a second click is for the arrow.
    func clickArrow(by step: Int) {
        goToConflict(by: step)
        stack.repeatClick { [weak self] in self?.goToConflict(by: step) }
    }

    /// Goes to the next conflict that's left, or the one before, around at either
    /// end. Once none are left it goes through all of them.
    func goToConflict(by step: Int) {
        var places: [(place: ConflictResolution.Place, isLeft: Bool)] = []
        for row in rows where row.isConflict {
            // One with nothing left to choose has no card, and still has to be
            // staged.
            let cards = changes.conflicts.progress(of: row.file.path)?.cards.map(\.isResolved) ?? [row.group != .conflicted]
            places += cards.enumerated().map { (ConflictResolution.Place(path: row.file.path, index: $0), !$1) }
        }
        let current = places.firstIndex { place, _ in
            selectedKey?.path == place.path && place.index == (changes.currentConflict(in: place.path) ?? 0)
        } ?? (step > 0 ? -1 : places.count)
        let any = !places.contains(where: \.isLeft)
        // From the one after the current one, around to the current one itself.
        for distance in 1...max(places.count, 1) {
            let index = ((current + step * distance) % places.count + places.count) % places.count
            if any || places[index].isLeft { return go(to: places[index].place) }
        }
    }

    /// Goes to one of the conflicts, and makes it the one the keys act on.
    func go(to conflict: ConflictResolution.Place) {
        guard let row = rows.first(where: { $0.isConflict && $0.file.path == conflict.path }) else { return }
        select(row.key, takesKeyboard: true)
        changes.point(at: conflict)
        if !isOpen(row) { toggleOpen(row.key) }
        reveal(conflict, in: row.key)
    }

    private func reveal(_ conflict: ConflictResolution.Place, in key: Key) {
        guard let row = readers[key]?.document?.row(ofConflict: conflict.index) else {
            // Its text is read as it comes into view.
            let isWaiting = readers[key]?.shown == nil
            wantedConflict = isWaiting ? conflict : nil
            stack.scroll(to: key)
            return
        }
        wantedConflict = nil
        stack.reveal(textRow: row, of: key)
    }

    /// Goes one conflict up or down in the selected file, and says whether there was
    /// one to go to.
    private func stepConflict(by step: Int) -> Bool {
        guard case .changes = subject, let key = selectedKey, let row = row(key), row.isConflict, isOpen(row),
              let current = changes.currentConflict(in: key.path), let cards = changes.conflicts.progress(of: key.path)?.cards,
              cards.indices.contains(current + step)
        else { return false }
        go(to: ConflictResolution.Place(path: key.path, index: current + step))
        return true
    }

    /// Goes to the conflict or the file above or below. The conflicts of an open file
    /// come one at a time, and then the file after it (decision 203).
    private func move(by step: Int) {
        guard !stepConflict(by: step) else { return }
        let before = selectedKey
        selectFile(by: step)
        guard selectedKey != before, let key = selectedKey, let row = row(key), row.isConflict, isOpen(row),
              let count = changes.conflicts.progress(of: key.path)?.cards.count, count > 0
        else { return }
        go(to: ConflictResolution.Place(path: key.path, index: step > 0 ? 0 : count - 1))
    }

    /// Does what a key does to the selected file's conflicts, and says whether it did
    /// anything.
    private func pressConflictKey(_ event: NSEvent) -> Bool {
        guard case .changes = subject, let key = selectedKey, let row = row(key), row.isConflict, isOpen(row), let reader = readers[key],
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        else { return false }
        return changes.pressConflictKey(event.charactersIgnoringModifiers, in: reader, asking: agent)
    }

    /// The agent that can be asked about conflicts.
    private var agent: GenerationSetup? { environment[AgentProvider.self]?.generation() }

    // MARK: Placing

    private func place(fromStart: Bool = false) {
        stack.show(rows.map(item), fromStart: fromStart)
    }

    private func update(_ key: Key) {
        guard let row = row(key) else { return }
        stack.update(item(row))
    }

    private func item(_ row: Row) -> DiffStackItem {
        let (content, version) = isOpen(row) ? content(of: row) : (.none, 0)
        return DiffStackItem(id: row.key, rowHeight: Self.rowHeight + (extraHeights[row.key] ?? 0), content: content, version: version)
    }

    private func content(of row: Row) -> (DiffStackItem.Content, version: Int) {
        let note = (DiffStackItem.Content.view(height: heights[row.key] ?? Self.noteHeight), version: 0)
        if isRead(byReader: row) {
            guard let document = readers[row.key]?.document else { return note }
            let id = ObjectIdentifier(document)
            if readerVersions[row.key]?.document != id { readerVersions[row.key] = (id, nextVersion()) }
            return (.text(rows: document.rowCount), readerVersions[row.key]!.version)
        }
        if SelectedFile.note(for: row.file) != nil { return note }
        switch contents[row.key] {
        case .patch(let patch, let version): return (.text(rows: patch.rowCount), version)
        case .nothing: return note
        case nil: return (.text(rows: estimatedRows(row)), unreadVersion)
        }
    }

    /// About how many rows a file that hasn't been read takes, from how many of its
    /// lines changed.
    private func estimatedRows(_ row: Row) -> Int {
        let lines = row.file.changedLines
        switch row.file.status {
        case .added, .deleted, .untracked: return max(1, lines)
        default: return lines + 6 + 2
        }
    }

    /// What there is to say about a file that has no lines to show, or nil while
    /// it's on its way.
    func note(_ key: Key) -> Note? {
        guard let row = row(key) else { return nil }
        if isRead(byReader: row) {
            switch readers[key]?.shown?.content {
            case .note(let text): return Note(text: text)
            case .failed(let message): return Note(text: message, isFailure: true)
            case .patch, .submodule, nil: return nil
            }
        }
        return SelectedFile.note(for: row.file).map { Note(text: $0) } ?? notes[key]
    }

    /// Whether a file can show whole, or only its hunks.
    func canShowWholeFile(_ row: Row) -> Bool {
        guard !isRead(byReader: row), SelectedFile.note(for: row.file) == nil else { return false }
        if case .nothing = contents[row.key] { return false }
        return true
    }

    func setHeight(_ height: CGFloat, ofNote key: Key) {
        guard height > 0, heights[key] != height else { return }
        heights[key] = height
        update(key)
    }

    func setExtraHeight(_ height: CGFloat, of key: Key) {
        guard extraHeights[key] ?? 0 != height else { return }
        extraHeights[key] = height == 0 ? nil : height
        update(key)
    }

    // MARK: The selected file

    /// Selects a file, for the keys and the menus.
    func select(_ key: Key, takesKeyboard: Bool = false) {
        guard let row = row(key) else { return }
        if selectedKey != key || selectedFile.source != row.source { selectedFile.show(row.file, from: row.source) }
        if takesKeyboard { takeKeyboard() }
    }

    func takeKeyboard() {
        stack.keyView.window?.makeFirstResponder(stack.keyView)
    }

    /// Selects the file some rows down, and brings it into view.
    func selectFile(by step: Int) {
        guard !rows.isEmpty else { return }
        let index = selectedKey.flatMap { indexes[$0] }
        let next = index.map { min(max(0, $0 + step), rows.count - 1) } ?? 0
        select(rows[next].key)
        stack.reveal(rows[next].key)
    }

    /// Selects the next file, past what's staged of the selected one.
    func selectNextFile() {
        guard let key = selectedKey, let index = indexes[key],
              let next = rows[index...].first(where: { $0.file.path != key.path })
        else { return }
        select(next.key)
        stack.reveal(next.key)
    }

    func selectFirstFile() {
        guard let first = rows.first else { return }
        select(first.key)
        stack.reveal(first.key)
    }

    /// Goes to a file from the list of them, with its row at the top, and opens it.
    func go(to key: Key) {
        guard let row = row(key) else { return }
        select(key, takesKeyboard: true)
        if !isOpen(row) { toggleOpen(key) }
        stack.scroll(to: key)
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.specialKey {
        case .downArrow?: move(by: 1)
        case .upArrow?: move(by: -1)
        case .leftArrow?, .rightArrow?:
            guard let key = selectedKey, let row = row(key) else { return false }
            if isOpen(row) != (event.specialKey == .rightArrow) { toggleOpen(key) }
        case .pageDown?: stack.scrollView.pageDown(nil)
        case .pageUp?: stack.scrollView.pageUp(nil)
        default:
            if pressConflictKey(event) { return true }
            guard event.charactersIgnoringModifiers == " ", changes.isSelected, !isJJWorkspace else { return false }
            changes.toggleSelectedFile()
        }
        return true
    }

    // MARK: Staging

    /// Stages what's left of a file, or takes it back out.
    func toggleCheck(_ key: Key) {
        guard let row = row(key), let group = row.group else { return }
        select(key)
        switch row.check {
        case .off, .partly, .on: changes.toggle(row.file, in: group)
        case .unavailable, nil: break
        }
    }

    /// What the check over all the files says: they're staged, or aren't, or some
    /// are. With everything else staged, a file that can't be, as while it has
    /// conflicts, keeps it from saying that all of them are.
    var checkOfAll: Check? {
        let checks = rows.filter { !$0.isStagedPart }.compactMap(\.check)
        guard !checks.isEmpty else { return nil }
        let usable = checks.filter { $0 != .unavailable }
        if usable.isEmpty { return .unavailable }
        if usable.allSatisfy({ $0 == .off }) { return .off }
        return checks.allSatisfy { $0 == .on } ? .on : .partly
    }

    /// Whether every file that can be staged is, so that the check takes them all
    /// out again.
    var isEverythingStaged: Bool {
        rows.contains { $0.check == .on && !$0.isStagedPart } && rows.allSatisfy { $0.isStagedPart || [.on, .unavailable].contains($0.check) }
    }

    func toggleAll() {
        if isEverythingStaged { changes.unstageEverything() } else { changes.stageEverything() }
    }

    private func hunkCommands(_ row: Row) -> SelectedChanges.HunkCommands {
        guard let group = row.group, !row.isConflict, case .changes = subject, layout(of: row.key) == .hunks else { return SelectedChanges.HunkCommands() }
        return changes.hunkCommands(of: row.file, in: group) { [weak self] in
            guard let self, let patch = originals[row.key], let now = self.row(row.key), let group = now.group else { return nil }
            return SelectedChanges.ShownHunks(file: now.file, group: group, patch: patch)
        }
    }

    // MARK: Finding text

    struct Match: Equatable {
        var key: Key
        var place: PatchMatch
    }

    private(set) var matches: [Match] = []
    /// Which match the search is at.
    private(set) var currentMatch: Int?
    @ObservationIgnored private(set) var searching: Task<Void, Never>?
    @ObservationIgnored private var query = ""

    var matchesNote: String? {
        guard !selectedFile.findText.isEmpty else { return nil }
        guard let currentMatch else { return "No matches" }
        return "\((currentMatch + 1).formatted()) of \(matches.count.formatted())"
    }

    /// Looks through every file's patch, and goes to the first match from the
    /// files in view on.
    ///
    /// - Parameter keepsPlace: Whether the files are the same ones, read again, so
    ///   that nothing should scroll.
    func search(for text: String, keepsPlace: Bool = false) {
        searching?.cancel()
        query = text
        guard !text.isEmpty else {
            matches = []
            currentMatch = nil
            markMatches()
            return
        }
        let patches = rows.compactMap { row in originals[row.key].map { (row.key, $0) } }
        let place = currentMatch.map { matches[$0] }
        let firstInView = (stack.idsInView.first?.base as? Key).flatMap { indexes[$0] } ?? 0
        searching = Task {
            let found = await Self.find(text, in: patches)
            guard !Task.isCancelled else { return }
            matches = found
            currentMatch = place.flatMap { place in found.firstIndex(of: place) }
                ?? found.firstIndex { (indexes[$0.key] ?? 0) >= firstInView }
                ?? (found.isEmpty ? nil : 0)
            if !keepsPlace { showCurrentMatch() }
            markMatches()
        }
    }

    @concurrent
    private nonisolated static func find(_ text: String, in patches: [(Key, FilePatch)]) async -> [Match] {
        var matches: [Match] = []
        for (key, patch) in patches where !Task.isCancelled {
            matches += PatchMatch.find(text, in: patch).map { Match(key: key, place: $0) }
        }
        return matches
    }

    /// Goes to another match, around at either end.
    func findStep(by step: Int) {
        guard !matches.isEmpty else { return }
        let current = currentMatch ?? (step > 0 ? -1 : 0)
        currentMatch = (current + step + matches.count) % matches.count
        showCurrentMatch()
        markMatches()
    }

    private func showCurrentMatch() {
        guard let currentMatch, let row = row(matches[currentMatch].key), case .patch(let patch, _) = contents[row.key] else { return }
        if !isOpen(row) { toggleOpen(row.key) }
        guard let textRow = patch.row(ofLineAt: matches[currentMatch].place.line) else { return }
        stack.reveal(textRow: textRow, of: row.key)
    }

    private func markMatches() {
        for id in stack.idsInView {
            for controller in stack.controllers(for: id) { markMatches(in: controller, for: id) }
        }
    }

    private func markMatches(in controller: DiffTextController, for id: AnyHashable) {
        guard let document = controller.document else { return }
        guard !query.isEmpty, let key = id.base as? Key else { return controller.showMatches([], current: nil) }
        let query = query
        Task {
            let ranges = await document.matches(of: query)
            guard query == self.query, controller.document === document else { return }
            let current = currentMatch.map { matches[$0] }.flatMap { match in
                match.key == key ? document.index(ofMatch: match.place.number, inLineAt: match.place.line, among: ranges) : nil
            }
            controller.showMatches(ranges, current: current)
            if current != nil { controller.scrollToCurrentMatch() }
        }
    }

    /// Selects the match the search was at, as the box closes.
    func endFind() {
        guard let currentMatch else { return takeKeyboard() }
        stack.controllers(for: matches[currentMatch].key).last?.endFind()
    }
}

// MARK: - What the stack asks for

extension StackedFiles: DiffStackSource {
    func makeRow() -> NSView { HostedView(StackedFileRow.Hosted(key: nil, files: self)) }

    func fill(_ row: NSView, with id: AnyHashable) {
        (row as? HostedView<StackedFileRow.Hosted>)?.rootView = StackedFileRow.Hosted(key: id.base as? Key, files: self)
    }

    func view(for id: AnyHashable) -> NSView {
        let key = id.base as? Key
        if let key, let row = row(key), isRead(byReader: row) { startReader(row) }
        return HostedView(StackedFileNote.Hosted(key: key, files: self))
    }

    func shortText(for id: AnyHashable) -> DiffStackText? {
        guard let key = id.base as? Key, let row = row(key) else { return nil }
        if isRead(byReader: row) {
            guard let document = readers[key]?.document else { return nil }
            guard let width = stack.wrapWidth else { return .one(document) }
            return document.rowCount <= Self.buildsAtOnce ? .one(document.wrapped(to: width)) : nil
        }
        guard case .patch(let patch, _) = contents[key], patch.rowCount <= Self.buildsAtOnce else { return nil }
        return patch.text(in: stack.font, wrapWidth: stack.wrapWidth)
    }

    func text(for id: AnyHashable) async -> DiffStackText? {
        guard let key = id.base as? Key, let row = row(key) else { return nil }
        if isRead(byReader: row) {
            guard let document = readers[key]?.document else { return nil }
            guard let width = stack.wrapWidth else { return .one(document) }
            return .one(await document.wrapping(to: width))
        }
        if case .patch(let patch, _) = contents[key] { return await patch.built(in: stack.font, wrapWidth: stack.wrapWidth) }
        // It's asked for again once there's a patch.
        if !expected.contains(key) { await read(row) }
        return nil
    }

    func estimatedLines(for id: AnyHashable) -> Int? {
        guard let key = id.base as? Key, let row = row(key), let width = stack.wrapWidth else { return nil }
        if isRead(byReader: row) { return readers[key]?.document?.estimatedLines(wrappedTo: width) }
        guard case .patch(let patch, _) = contents[key] else { return nil }
        return patch.estimatedLines(wrappedTo: width, in: stack.font)
    }

    func prepare(_ controller: DiffTextController, for id: AnyHashable) {
        guard let key = id.base as? Key, let row = row(key) else { return }
        let commands = hunkCommands(row)
        controller.discardHunk = commands.discard
        controller.stageHunk = commands.stage
        controller.unstageHunk = commands.unstage
        controller.squashHunk = commands.squash
        controller.splitHunk = commands.split
        controller.toggleGap = layout(of: key) == .hunks && !isRead(byReader: row) ? { [weak self] in self?.toggleGap($0, of: key) } : nil
        if row.isConflict, case .changes = subject {
            controller.makeConflictOutline = { AgentOutlineView.aroundWork(cornerRadius: DiffTextController.conflictCornerRadius) }
            controller.makeAgentMark = { [weak self] in HostedView(AnyView(AgentMark(state: .working).environment(\.self, self?.environment ?? EnvironmentValues()))) }
            controller.conflictStatus = changes.conflictStatus(of: key.path, asking: agent)
            controller.resolveConflict = { [weak self] request in
                guard let self else { return }
                select(key)
                changes.resolve(request, in: readers[key], asking: agent)
            }
            controller.keyPressed = { [weak self] event in
                guard let self else { return false }
                stack.stopRepeatingClicks()
                switch event.specialKey {
                case .downArrow?, .upArrow?:
                    guard event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
                    move(by: event.specialKey == .downArrow ? 1 : -1)
                    return true
                default: return pressConflictKey(event)
                }
            }
        } else {
            controller.resolveConflict = nil
            controller.keyPressed = nil
            controller.conflictStatus = ConflictStatus()
        }
        controller.focused = { [weak self] in self?.select(key) }
    }

    func showed(_ controller: DiffTextController, for id: AnyHashable) {
        if !query.isEmpty { markMatches(in: controller, for: id) }
    }
}

/// A SwiftUI view in an AppKit one, at the size it's given.
final class HostedView<Content: View>: NSHostingView<Content> {
    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
    }

    convenience init(_ rootView: Content) {
        self.init(rootView: rootView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension DiffFile {
    /// How many lines the diff adds and removes.
    var changedLines: Int { (lines?.added ?? 0) + (lines?.removed ?? 0) }
}

extension FilePatch {
    /// Whether another patch has the same lines at the same places, whatever it
    /// says about the file before them.
    fileprivate func hasSameLines(as other: FilePatch) -> Bool {
        guard lines.count == other.lines.count, let first = lines.first, let otherFirst = other.lines.first else { return lines.isEmpty && other.lines.isEmpty }
        return bytes[first.text.lowerBound...] == other.bytes[otherFirst.text.lowerBound...]
    }
}

extension WorktreeChanges {
    /// Where a file is listed, looking in one list before the others.
    func place(of path: String, startingWith group: Group) -> (Group, DiffFile)? {
        for group in [group, .conflicted, .unstaged, .untracked, .staged] {
            if let file = self[group].first(where: { $0.path == path }) { return (group, file) }
        }
        return nil
    }
}
