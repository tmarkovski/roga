import Foundation
import GitCore
import Observation
import SwiftUI
import RepositoryEngine

/// What the refs panel shows of a worktree's repository. The lists on screen
/// stay until the new ones arrive, so reading them again doesn't flicker.
@Observable
final class RefsModel {
    enum Content: Equatable {
        case loading
        case loaded(RefDetails)
        /// git couldn't list them. The message says why.
        case failed(String)
    }

    /// How the panel orders its lists.
    enum Sort: String, CaseIterable {
        case name
        case date

        var title: String {
            switch self {
            case .name: "Name"
            case .date: "Date"
            }
        }
    }

    /// The panel's sections, in the order it shows them.
    enum Section: String, CaseIterable {
        /// Every branch here, each with its remotes' copies (decision 135).
        case branches
        /// The branches that remotes have and nothing here has or tracks.
        case onlyOnRemotes
        /// The remotes themselves, without their branches.
        case remotes
        case tags
        case stashes
        /// The worktree's submodules, which is the one section that belongs to
        /// the worktree rather than the repository (decision 75).
        case submodules

        var title: String {
            switch self {
            case .branches: "Branches"
            case .onlyOnRemotes: "Only on remotes"
            case .remotes: "Remotes"
            case .tags: "Tags"
            case .stashes: "Stashes"
            case .submodules: "Submodules"
            }
        }

        /// What a jj workspace calls the section, where branches are bookmarks
        /// (decision 141).
        func title(isJJ: Bool) -> String {
            isJJ && self == .branches ? "Bookmarks" : title
        }

        /// How many it has, in words, as in `12 branches`, or `12 bookmarks` in a
        /// jj workspace, Only on remotes' included (decision 143).
        func counted(_ count: Int, isJJ: Bool) -> String {
            guard isJJ, self == .branches || self == .onlyOnRemotes else { return counted(count) }
            return "\(count.formatted()) \(count == 1 ? "bookmark" : "bookmarks")"
        }

        /// How many it has, in words, as in `12 branches`, for VoiceOver to
        /// say after its header's title, where the header shows the number
        /// (decision 125).
        func counted(_ count: Int) -> String {
            let one = switch self {
            case .branches, .onlyOnRemotes: "branch"
            case .remotes: "remote"
            case .tags: "tag"
            case .stashes: "stash"
            case .submodules: "submodule"
            }
            let many = switch self {
            case .branches, .onlyOnRemotes: "branches"
            case .stashes: "stashes"
            default: one + "s"
            }
            return "\(count.formatted()) \(count == 1 ? one : many)"
        }

        /// Whether the section has a place in the panel with `count` rows. A section
        /// with none says only that there are none, as a list with no files would
        /// (decision 61), so Only on remotes, Tags, Stashes and Submodules go.
        /// Remotes has to stay for its plus, which adds the first one. A filter
        /// that leaves any of them empty hides it.
        func isShown(count: Int, isFiltering: Bool) -> Bool {
            count > 0 || (!isFiltering && (self == .branches || self == .remotes))
        }
    }

    private(set) var content = Content.loading
    /// The order the remotes take colors in, as history has it, from every
    /// remote rather than the ones the filter leaves (decision 134).
    private(set) var remoteOrder = RemoteOrder([String]())
    /// The worktree's submodules, from A to Z by path (decision 75). They're
    /// read apart from the refs, because they're the worktree's rather than the
    /// repository's, and they change with its files as well as its refs. A
    /// worktree that has none, or whose submodules can't be read, has an empty
    /// list, and so no section.
    private(set) var submodules: [Submodule] = []
    /// The text that narrows every section at once. Changing it lets go of the
    /// picked branches, which it could hide.
    var filter = "" {
        didSet {
            if filter != oldValue, !picked.isEmpty { picked = [] }
        }
    }
    /// The full name of the ref whose row the user selected. It only shows as
    /// selected while history has that ref's commit selected.
    private(set) var selectedRef: String?
    /// Goes up when the user moves through the rows with the keyboard, so that
    /// the list knows to scroll to the selected one.
    private(set) var selectionSteps = 0
    /// The local branches picked with Command-click and Shift-click, by full
    /// name, which a right-click on one of them deletes together (decision 121).
    /// Empty while there's only the one selected row.
    private(set) var picked: Set<String> = []
    /// The local branch a Shift-click picks from: the last one clicked without
    /// Shift.
    @ObservationIgnored private var pickAnchor: String?
    /// Whether a menu command asked for the keyboard to go to the filter, which
    /// the panel does once it's showing.
    var wantsFilterFocus = false
    /// Whether the filter field shows, which it doesn't until someone asks for it.
    private(set) var isFilterShown = false
    /// What the pointer has rested on, in the panel or among the window's tabs,
    /// which lights up the rows and the tab that go with it (decision 119).
    private(set) var pointing: Pointing?
    /// The rows and the tab that light up with what the pointer rests on.
    private(set) var links = Links()
    /// The pill at the edge of the list that names the row `links` lights up,
    /// while that row is out of view, and says which way it is.
    private(set) var pill: Pill?

    /// Says that the submodules have been listed again, and whether each one's
    /// own repository has been read for that list yet, so that the panels can
    /// follow one that's showing in them.
    @ObservationIgnored var onSubmodules: (_ submodules: [Submodule], _ isRead: Bool) -> Void = { _, _ in }
    /// Reading the submodules, which a newer look waits for rather than
    /// running alongside.
    @ObservationIgnored private(set) var readingSubmodules: Task<Void, Never>?
    /// The latest look at the worktree that the submodules have been read for,
    /// or are being read for, by its number.
    @ObservationIgnored private var submodulesReadAsOf: Int?
    /// A newer look that arrived while the submodules were being read.
    @ObservationIgnored private var submodulesWantedAsOf: Int?
    @ObservationIgnored private let session: RepositorySession
    @ObservationIgnored private let worktree: String
    /// The latest sorted lists, because sorting all of Linux's tags on every
    /// key press in the filter would be wasted work.
    @ObservationIgnored private var sorted: (sort: Sort, details: RefDetails)?
    /// The latest rows of the branches, in folders, because a remote can have
    /// thousands of branches, and the panel asks for them on every step of the
    /// arrow keys.
    @ObservationIgnored private var grouped: (sort: Sort, filter: String, collapsed: Set<String>, rows: BranchRows)?
    /// Where each branch's row is among the rows of branches, the ones here
    /// first and then the ones only on remotes, which says whether a row out
    /// of view is above or below the ones in view.
    @ObservationIgnored private var rowOrder: [String: Int] = [:]
    /// The full names of the branches whose rows are in view.
    @ObservationIgnored private var visibleRows: Set<String> = []
    /// What the pointer is on now, which lights up once it has rested there.
    @ObservationIgnored private var wanted: Pointing?

    init(session: RepositorySession, worktree: String) {
        self.session = session
        self.worktree = worktree
    }

    /// Shows the filter field, or goes back to it if it's showing.
    func showFilter() {
        isFilterShown = true
        wantsFilterFocus = true
    }

    /// Hides the filter field, and lists everything again.
    func closeFilter() {
        filter = ""
        isFilterShown = false
    }

    /// Reads the lists again. It returns when that's done, or when the task is
    /// cancelled.
    func load() async {
        do {
            let details = try await session.refDetails(in: worktree)
            guard !Task.isCancelled else { return }
            show(.loaded(details))
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled else { return }
            show(.failed(String(describing: error)))
        }
    }

    private func show(_ new: Content) {
        guard new != content else { return }
        content = new
        if case .loaded(let details) = new {
            let order = RemoteOrder(details.remotes.map(\.name))
            if order != remoteOrder { remoteOrder = order }
        }
        sorted = nil
        grouped = nil
        // A picked branch that's gone, as one just deleted is, isn't picked.
        if !picked.isEmpty, case .loaded(let details) = new {
            let names = Set(details.branches.map(\.name))
            picked = picked.intersection(names)
            if picked.count < 2 { picked = [] }
        }
        showLinks()
    }

    // MARK: What the pointer lights up

    /// Something the pointer can rest on that has rows or a tab tied to it.
    enum Pointing: Hashable {
        /// A branch's row, by the branch's full name.
        case ref(String)
        /// A worktree's tab, by the worktree's folder.
        case worktree(String)
    }

    /// What lights up with what the pointer rests on.
    struct Links: Equatable {
        /// The full names of the branches whose rows tint, in the order the
        /// panel lists them.
        var refs: [String] = []
        /// The folder of the worktree whose tab glows.
        var worktree: String?
        /// The slot in `RemoteOrder` of the remote whose color they light up
        /// in, which is the color of the branch's badge: its upstream's remote's,
        /// or gray for nil (decision 134).
        var slot: Int?
    }

    /// The pill at the edge of the list.
    struct Pill: Equatable {
        /// The branch's short name, as in `origin/tm/fix-login`.
        var name: String
        /// Whether its row is below the rows in view rather than above them.
        var isBelow: Bool
        /// The slot of the remote whose color its edge takes, as `Links` has it.
        var slot: Int?
    }

    /// How long the pointer rests on something before what goes with it lights
    /// up, so that running the pointer down the list doesn't flash every tab on
    /// the way.
    static let restingTime = Duration.milliseconds(150)
    /// How long what lit up stays after the pointer leaves, so that moving from
    /// one row to the next doesn't turn it off and on again.
    static let leavingTime = Duration.milliseconds(80)

    /// Says that the pointer is on something, which lights up what goes with it
    /// once the pointer has rested there.
    func point(at target: Pointing) {
        wanted = target
        Task { [weak self] in
            try? await Task.sleep(for: Self.restingTime)
            guard let self, self.wanted == target else { return }
            self.setPointing(target)
        }
    }

    /// Says that the pointer has left something. What lit up goes, unless the
    /// pointer has moved on to something else already.
    func stopPointing(at target: Pointing) {
        guard wanted == target else { return }
        wanted = nil
        Task { [weak self] in
            try? await Task.sleep(for: Self.leavingTime)
            guard let self, self.wanted == nil else { return }
            self.setPointing(nil)
        }
    }

    private func setPointing(_ target: Pointing?) {
        guard target != pointing else { return }
        pointing = target
        showLinks()
    }

    /// Records whether a branch's row is in view, which says whether the pill
    /// shows.
    func setVisible(_ visible: Bool, ref name: String) {
        if visible { visibleRows.insert(name) } else { visibleRows.remove(name) }
        if links.refs.first == name { showPill() }
    }

    private func showLinks() {
        let details: RefDetails? = if case .loaded(let details) = content { details } else { nil }
        let new = Self.links(for: pointing, in: details)
        if new != links { links = new }
        showPill()
    }

    private func showPill() {
        let new = Self.pill(for: links, visible: visibleRows, order: rowOrder)
        if new != pill { pill = new }
    }

    /// The pill for what lights up, while the first row it lights up is out of
    /// view, pointing past the rows in view toward it.
    ///
    /// - Parameters:
    ///   - visible: The full names of the branches whose rows are in view.
    ///   - order: Where each branch's row is among the rows of branches.
    static func pill(for links: Links, visible: Set<String>, order: [String: Int]) -> Pill? {
        guard let target = links.refs.first, !visible.contains(target) else { return nil }
        let isBelow = if let index = order[target], let top = visible.compactMap({ order[$0] }).min() {
            index > top
        } else {
            // In a closed folder or section, a remote branch is below the
            // local ones and a local one above the remotes.
            target.hasPrefix(Ref.remoteBranchPrefix)
        }
        return Pill(name: Ref.shortName(target), isBelow: isBelow, slot: links.slot)
    }

    /// What lights up with what the pointer rests on. A branch here lights up
    /// the tab of the worktree that has it. Its upstream is in its own row now
    /// rather than a row of its own (decision 135), so nothing else in the
    /// panel lights up with it, and a branch only on remotes lights up
    /// nothing. A tab lights up its branch's row.
    static func links(for pointing: Pointing?, in details: RefDetails?) -> Links {
        guard let pointing, let details else { return Links() }
        let order = RemoteOrder(details.remotes.map(\.name))
        switch pointing {
        case .ref(let name):
            guard let branch = details.branches.first(where: { $0.name == name }) else { return Links() }
            return Links(worktree: branch.worktree, slot: Self.slot(of: branch, in: order))
        case .worktree(let path):
            guard let branch = details.branches.first(where: { $0.worktree == path }) else { return Links() }
            return Links(refs: [branch.name], slot: Self.slot(of: branch, in: order))
        }
    }

    /// The slot of the remote whose color a local branch takes: its
    /// upstream's, while the remote still has it, or nil, which is gray, for a
    /// branch without one (decision 134).
    static func slot(of branch: BranchDetails, in order: RemoteOrder) -> Int? {
        branch.upstream.flatMap(order.slot(ofRemoteBranch:))
    }

    /// The slot of the remote whose color a local branch takes, in the order
    /// the panel's remotes have.
    func slot(of branch: BranchDetails) -> Int? {
        Self.slot(of: branch, in: remoteOrder)
    }

    /// The color that a row or tab lights up in, which is the branch's own:
    /// its upstream's remote's, or gray (decision 134).
    var linkColor: Color { Palette.remote(links.slot).mark }

    /// The tint of a branch's row while what the pointer rests on lights it
    /// up, which is the selection's strength in the link's color, so that it
    /// can't be taken for a selection.
    func linkTint(for name: String) -> Color? {
        links.refs.contains(name) ? linkColor.opacity(0.14) : nil
    }

    /// The full names of the merged branches that no worktree has, which the
    /// button on the Branches heading deletes, from the lists as git gave them
    /// rather than as the filter leaves them.
    var deletableMergedBranches: [BranchDetails] {
        guard case .loaded(let details) = content else { return [] }
        return Self.deletableMergedBranches(in: details)
    }

    static func deletableMergedBranches(in details: RefDetails) -> [BranchDetails] {
        details.branches.filter { $0.isMerged && $0.worktree == nil && $0.name != details.currentBranch }
    }

    /// Lists the worktree's submodules again, and then reads how each one's
    /// checkout stands, unless they've been read for this look at the worktree
    /// already (decision 75). The refs panel asks while it's showing, and the
    /// worktree's model asks while a submodule is showing in the panels under
    /// history, which can be when the refs panel isn't there. Both ask about
    /// the same look, and it's read once.
    ///
    /// - Parameter look: The number of the latest look at the worktree's refs
    ///   or files, which is `RepositoryModel.worktreeLooks`.
    func readSubmodules(asOf look: Int) {
        guard look != submodulesReadAsOf else { return }
        guard readingSubmodules == nil else {
            submodulesWantedAsOf = look
            return
        }
        submodulesReadAsOf = look
        readingSubmodules = Task {
            await loadSubmodules()
            readingSubmodules = nil
            if let next = submodulesWantedAsOf {
                submodulesWantedAsOf = nil
                readSubmodules(asOf: next)
            }
        }
    }

    /// The list shows as soon as it's read, with what was said of each
    /// submodule the time before for as long as it lists the same. How each
    /// one stands follows, since that takes reading its own repository.
    private func loadSubmodules() async {
        do {
            var listed = try await session.submodules(in: worktree)
            for index in listed.indices {
                guard let before = submodules.first(where: { $0.path == listed[index].path }),
                      before.recorded == listed[index].recorded, before.checkedOut == listed[index].checkedOut
                else { continue }
                listed[index].change = before.change
            }
            show(listed, isRead: false)
            let standings = try await session.submoduleStandings(of: listed, in: worktree)
            for index in listed.indices {
                if let standing = standings[listed[index].path] { listed[index].change = standing }
            }
            show(listed, isRead: true)
        } catch {
            // A `.gitmodules` file that git can't read, for one. What listed
            // before stays, and a worktree that never listed any has no section.
        }
    }

    private func show(_ listed: [Submodule], isRead: Bool) {
        if listed != submodules { submodules = listed }
        onSubmodules(listed, isRead)
    }

    /// The submodules the panel lists, which are the ones whose paths `filter`
    /// leaves.
    var shownSubmodules: [Submodule] {
        guard !filter.isEmpty else { return submodules }
        return submodules.filter { $0.path.range(of: filter, options: .caseInsensitive) != nil }
    }

    /// What the panel lists, in `sort` order, with what `filter` leaves.
    func shown(sort: Sort) -> RefDetails? {
        guard case .loaded(let details) = content else { return nil }
        if sorted?.sort != sort { sorted = (sort, Self.sorted(details, by: sort)) }
        return sorted.map { Self.filtered($0.details, by: filter) }
    }

    /// The rows of the branches, in folders, with what `filter` leaves. While
    /// the filter has text, every folder that has a match in it is open, and
    /// shows only its matches.
    ///
    /// - Parameter collapsed: The closed folders, by what the full names of
    ///   their branches start with, as in `refs/heads/tm/`.
    func branchRows(sort: Sort, collapsed: Set<String>) -> BranchRows? {
        if let grouped, grouped.sort == sort, grouped.filter == filter, grouped.collapsed == collapsed {
            return grouped.rows
        }
        guard case .loaded(let details) = content else { return nil }
        if sorted?.sort != sort { sorted = (sort, Self.sorted(details, by: sort)) }
        guard let sorted else { return nil }
        let rows = Self.branchRows(sorted.details, filter: filter, sort: sort, collapsed: filter.isEmpty ? collapsed : [])
        grouped = (sort, filter, collapsed, rows)
        let names = (rows.local + rows.onlyOnRemotes).compactMap(\.branch?.name)
        rowOrder = Dictionary(names.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return rows
    }

    /// Selects a ref's row, which leaves only that one selected.
    func select(ref name: String) {
        selectedRef = name
        picked = []
        pickAnchor = name
    }

    /// Records that the keyboard moved the selection to a ref's row.
    func step(to name: String) {
        selectedRef = name
        picked = []
        pickAnchor = name
        selectionSteps += 1
    }

    /// Picks a local branch along with the ones picked already, or leaves it out
    /// if it's picked, for a Command-click (decision 121). The first one picks
    /// the selected row too, when that's a local branch, as a list does.
    ///
    /// - Parameters:
    ///   - name: The branch's full name.
    ///   - selected: The full name of the local branch whose row shows as
    ///     selected, if there is one.
    /// - Returns: Whether the branch is picked now.
    @discardableResult
    func pick(toggling name: String, selected: String?) -> Bool {
        var picked = picked
        if picked.isEmpty, let selected, selected != name { picked.insert(selected) }
        let isPicked = picked.remove(name) == nil
        if isPicked {
            picked.insert(name)
            selectedRef = name
        } else if selectedRef == name {
            selectedRef = nil
        }
        // One picked branch is just the selected row.
        if picked.count == 1, let only = picked.first {
            selectedRef = only
            picked = []
        }
        self.picked = picked
        pickAnchor = name
        return isPicked
    }

    /// Picks the local branches from the last one clicked without Shift to this
    /// one, for a Shift-click (decision 121).
    ///
    /// - Parameters:
    ///   - name: The branch's full name.
    ///   - rows: The full names of the local branches in the order their rows
    ///     show, which are the ones a Shift-click can reach.
    ///   - selected: The full name of the local branch whose row shows as
    ///     selected, which the range starts from when nothing else was clicked.
    func pick(through name: String, in rows: [String], selected: String?) {
        let from = pickAnchor.flatMap { rows.firstIndex(of: $0) } ?? selected.flatMap { rows.firstIndex(of: $0) }
        guard let from, let to = rows.firstIndex(of: name), from != to else {
            select(ref: name)
            return
        }
        let anchor = pickAnchor ?? selected
        picked = Set(rows[min(from, to)...max(from, to)])
        selectedRef = name
        pickAnchor = anchor
    }

    /// Picks nothing, leaving the selected row as it is.
    func clearPicked() {
        picked = []
    }

    /// Orders the lists. The current branch comes first, where it's easy to
    /// find. By name, tags go from the latest version to the oldest, because
    /// the ones someone looks for are the recent ones. By date, everything goes
    /// from the latest to the oldest. Stashes stay in the order git gives them,
    /// which is already that.
    static func sorted(_ details: RefDetails, by sort: Sort) -> RefDetails {
        var result = details
        result.branches.sort { first, second in
            if (first.name == details.currentBranch) != (second.name == details.currentBranch) {
                return first.name == details.currentBranch
            }
            return comesFirst((first.shortName, first.date), (second.shortName, second.date), by: sort)
        }
        for index in result.remotes.indices {
            result.remotes[index].branches.sort { comesFirst(($0.shortName, $0.date), ($1.shortName, $1.date), by: sort) }
        }
        result.tags.sort { comesFirst(($0.shortName, $0.date), ($1.shortName, $1.date), by: sort, descendingNames: true) }
        return result
    }

    /// Whether one ref comes before another. By date, the latest comes first
    /// and one with no date comes last, and refs of the same date go by name.
    /// Numbers in names count as numbers, and case doesn't count.
    private static func comesFirst(
        _ first: (name: String, date: Int64?),
        _ second: (name: String, date: Int64?),
        by sort: Sort,
        descendingNames: Bool = false
    ) -> Bool {
        if sort == .date, first.date != second.date {
            return (first.date ?? .min) > (second.date ?? .min)
        }
        let order = first.name.compare(second.name, options: [.numeric, .caseInsensitive])
        return descendingNames ? order == .orderedDescending : order == .orderedAscending
    }

    /// What the full names of the branches only on remotes start with ahead of
    /// their folders, for the folders' names, since a folder there is the
    /// same folder on every remote. A branch's name can't have an asterisk, so
    /// it can't clash with a remote's.
    static let onlyOnRemotesPrefix = Ref.remoteBranchPrefix + "*/"

    /// A folder's path for its tooltip, as in `tm/` or `origin/tm/`.
    ///
    /// - Parameter ref: What the full names of the branches in it start with.
    static func folderPath(_ ref: String) -> String {
        ref.hasPrefix(onlyOnRemotesPrefix) ? String(ref.dropFirst(onlyOnRemotesPrefix.count)) : Ref.shortName(ref)
    }

    /// The rows of the branches here and of the branches only on remotes, in
    /// folders, each standing for every remote's copy of it (decision 135).
    ///
    /// - Parameter filter: The text that the rows that stay match, by the
    ///   branch's name or a copy's name with its remote.
    static func branchRows(_ details: RefDetails, filter: String = "", sort: Sort, collapsed: Set<String>) -> BranchRows {
        var (local, onlyOnRemotes) = BranchLine.lines(of: details)
        if !filter.isEmpty {
            local.removeAll { !$0.matches(filter) }
            onlyOnRemotes.removeAll { !$0.matches(filter) }
        }
        return BranchRows(
            local: rows(of: local, under: Ref.branchPrefix, current: details.currentBranch, sort: sort, collapsed: collapsed),
            onlyOnRemotes: rows(of: onlyOnRemotes, under: onlyOnRemotesPrefix, current: nil, sort: sort, collapsed: collapsed),
            localLines: local,
            onlyOnRemotesCount: onlyOnRemotes.count
        )
    }

    /// The rows of a list of branches, with each part of a name before a slash
    /// as a folder (decision 50). `tm/fix-login` is `fix-login` in the folder
    /// `tm`, and `a/b/c` is `c` in `b` in `a`. A folder shows even with one
    /// branch in it, so that a branch stays where it is when another one with
    /// its prefix comes along.
    ///
    /// The current branch comes first among the rows beside it, in its folder
    /// or at the top. By name, folders come next, then the other branches,
    /// each from A to Z. By date, folders and branches go from the latest to
    /// the oldest together, a folder at the date of the latest branch under it.
    ///
    /// - Parameters:
    ///   - prefix: What every full name in the list starts with ahead of its
    ///     folders, such as `refs/heads/` or `refs/remotes/origin/`.
    ///   - current: The full name of the current branch, if it's in the list.
    ///   - collapsed: The closed folders, by what the full names of their
    ///     branches start with, as in `refs/heads/tm/`. What's in them has no
    ///     rows.
    static func rows<Branch: ListedBranch>(
        of branches: [Branch],
        under prefix: String,
        current: String?,
        sort: Sort,
        collapsed: Set<String>
    ) -> [BranchRow<Branch>] {
        let top = BranchFolder<Branch>()
        for branch in branches {
            let parts = branch.shortName.split(separator: "/")
            var folder = top
            for part in parts.dropLast() {
                folder = folder.folder(named: String(part))
                folder.count += 1
                if let date = branch.date { folder.latest = max(folder.latest ?? date, date) }
            }
            folder.branches.append((branch, parts.last.map(String.init) ?? branch.shortName))
        }
        var rows: [BranchRow<Branch>] = []
        top.append(to: &rows, ref: prefix, depth: 0, current: current, sort: sort, collapsed: collapsed)
        return rows
    }

    /// A folder of a list of branches, with what's in it.
    private final class BranchFolder<Branch: ListedBranch> {
        var folders: [String: BranchFolder] = [:]
        var branches: [(branch: Branch, title: String)] = []
        /// How many branches are under it, in it or in its folders.
        var count = 0
        /// The date of the latest branch under it.
        var latest: Int64?

        func folder(named name: String) -> BranchFolder {
            if let folder = folders[name] { return folder }
            let folder = BranchFolder()
            folders[name] = folder
            return folder
        }

        private enum Item {
            case folder(name: String, BranchFolder)
            case branch(Branch, title: String)
        }

        /// Adds the rows of what's in it, and of what's in its open folders.
        func append(to rows: inout [BranchRow<Branch>], ref: String, depth: Int, current: String?, sort: Sort, collapsed: Set<String>) {
            var items = folders.map { Item.folder(name: $0.key, $0.value) } + branches.map { Item.branch($0.branch, title: $0.title) }
            func isCurrent(_ item: Item) -> Bool {
                if case .branch(let branch, _) = item { branch.name == current } else { false }
            }
            func isFolder(_ item: Item) -> Bool {
                if case .folder = item { true } else { false }
            }
            func key(_ item: Item) -> (name: String, date: Int64?) {
                switch item {
                case .folder(let name, let folder): (name, folder.latest)
                case .branch(let branch, let title): (title, branch.date)
                }
            }
            items.sort { first, second in
                if isCurrent(first) != isCurrent(second) { return isCurrent(first) }
                if sort == .name, isFolder(first) != isFolder(second) { return isFolder(first) }
                return RefsModel.comesFirst(key(first), key(second), by: sort)
            }
            for item in items {
                switch item {
                case .folder(let name, let folder):
                    let folderRef = ref + name + "/"
                    let isCollapsed = collapsed.contains(folderRef)
                    rows.append(BranchRow(content: .folder(ref: folderRef, name: name, count: folder.count, isCollapsed: isCollapsed), depth: depth))
                    if !isCollapsed {
                        folder.append(to: &rows, ref: folderRef, depth: depth + 1, current: current, sort: sort, collapsed: collapsed)
                    }
                case .branch(let branch, let title):
                    rows.append(BranchRow(content: .branch(branch, title: title), depth: depth))
                }
            }
        }
    }

    /// Keeps what matches `filter`, ignoring case: remotes and tags by name,
    /// and stashes by message. The branches all stay, because their rows
    /// match by their copies' names as well as their own, which
    /// `branchRows(_:filter:sort:collapsed:)` sees to.
    static func filtered(_ details: RefDetails, by filter: String) -> RefDetails {
        guard !filter.isEmpty else { return details }
        func matches(_ text: String) -> Bool { text.range(of: filter, options: .caseInsensitive) != nil }
        var result = details
        result.remotes.removeAll { !matches($0.name) }
        result.tags.removeAll { !matches($0.shortName) }
        result.stashes.removeAll { !matches($0.message) }
        return result
    }
}

/// A branch the panel lists, local or on a remote.
protocol ListedBranch {
    /// The full name, such as `refs/heads/tm/fix-login`.
    var name: String { get }
    /// The name in its list, such as `tm/fix-login`, whose parts before a
    /// slash are the folders it's in.
    var shortName: String { get }
    /// When its tip was committed, in seconds since 1970.
    var date: Int64? { get }
}

extension BranchDetails: ListedBranch {}

/// A row of a list of branches in folders: a folder, or a branch in the
/// folders above it.
struct BranchRow<Branch: ListedBranch>: Identifiable {
    enum Content {
        /// A folder, by what the full names of the branches in it start with,
        /// as in `refs/heads/tm/`, with its own name, how many branches are
        /// under it, and whether it's closed.
        case folder(ref: String, name: String, count: Int, isCollapsed: Bool)
        /// A branch, with what's left of its name after its folders.
        case branch(Branch, title: String)
    }

    let content: Content
    /// How many folders it's in.
    let depth: Int

    /// A folder's ends with a slash, which a branch's name can't, so they
    /// never clash.
    var id: String {
        switch content {
        case .folder(let ref, _, _, _): ref
        case .branch(let branch, _): branch.name
        }
    }

    var branch: Branch? {
        if case .branch(let branch, _) = content { branch } else { nil }
    }
}

/// The rows of the panel's branches, in folders (decision 135).
struct BranchRows {
    /// The rows under Branches.
    var local: [BranchRow<BranchLine>]
    /// The rows under Only on remotes.
    var onlyOnRemotes: [BranchRow<BranchLine>]
    /// Every branch here that the filter leaves, in closed folders too, for
    /// the section's count and a folder's menu.
    var localLines: [BranchLine]
    /// How many branches only on remotes the filter leaves.
    var onlyOnRemotesCount: Int
}

extension BranchDetails {
    /// What a branch's row says after its name (decision 119).
    enum RowState: Equatable {
        /// The branch checked out here, which says nothing after its name: the
        /// name itself is filled, as its badge in history is (decision 134), and
        /// the title row has its counts.
        case checkedOut
        /// Commits to pull from its upstream and commits to push to it, in
        /// gray, as a tab has them. For a branch without an upstream, it's the
        /// commits the main branch doesn't have, which haven't gone anywhere.
        case counts(behind: Int, ahead: Int)
        /// Its commits are all in the main branch already.
        case merged
        /// Nothing to say.
        case quiet
    }

    func rowState(isCurrent: Bool) -> RowState {
        if isCurrent { return .checkedOut }
        if upstream != nil, let comparison, comparison.ahead > 0 || comparison.behind > 0 {
            return .counts(behind: comparison.behind, ahead: comparison.ahead)
        }
        if upstream == nil, let main, main.ahead > 0 { return .counts(behind: 0, ahead: main.ahead) }
        return isMerged ? .merged : .quiet
    }

    /// Whether its name is gray: it's merged, and nothing has it checked out,
    /// so it's done with.
    func isDone(isCurrent: Bool) -> Bool {
        isMerged && !isCurrent && worktree == nil
    }

    /// Its tooltip, after its whole name: where it's checked out, how far it
    /// is from its upstream and from the main branch, and when it last changed.
    /// The row has no second line (decision 119), so this is where the rest is,
    /// and VoiceOver reads it as the row's value. In a jj workspace, the
    /// upstream is the remote's copy jj tracks (decision 150).
    func details(isCurrent: Bool, isJJ: Bool = false, now: Date = Date()) -> [String] {
        var lines: [String] = []
        if isCurrent {
            lines.append("Checked out here")
        } else if let worktree {
            lines.append("In the worktree \((worktree as NSString).lastPathComponent)" + (isWorktreeLocked ? ", which is locked" : ""))
        }
        if upstream != nil, let comparison {
            lines.append(comparison.summary.capitalizedFirst)
        } else if let goneUpstream, isJJ {
            let remote = goneUpstream.dropFirst(Ref.remoteBranchPrefix.count).prefix { $0 != "/" }
            lines.append("Tracks \(Ref.jjName(goneUpstream)), which \(remote) doesn't have")
        } else if let goneUpstream {
            lines.append("Upstream branch \(Ref.shortName(goneUpstream)) is missing")
        } else if main != nil {
            lines.append(isJJ ? "Tracks no remote bookmark" : "No upstream")
        }
        if isMerged, let main {
            lines.append("Merged into \(main.other)")
        } else if let main, upstream != nil || goneUpstream != nil || main.ahead > 0 || main.behind > 0 {
            lines.append(main.summary.capitalizedFirst)
        }
        if let date { lines.append("Last commit " + RefDates.relative(date, now: now)) }
        return lines
    }
}

extension String {
    /// With its first letter in capitals, as a line of a tooltip starts.
    fileprivate var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}

extension BranchComparison {
    /// As in `3 ahead, 2 behind main`.
    var summary: String {
        switch (ahead, behind) {
        case (0, 0): "up to date with \(other)"
        case (_, 0): "\(ahead.formatted()) ahead of \(other)"
        case (0, _): "\(behind.formatted()) behind \(other)"
        default: "\(ahead.formatted()) ahead, \(behind.formatted()) behind \(other)"
        }
    }
}

extension StashDetails {
    /// The second line of a stash's row: what git calls it, the branch it was
    /// made on, and how long ago (decision 81).
    func subtitle(now: Date = Date()) -> String {
        ([name] + (branch.map { [$0] } ?? []) + (date.map { [RefDates.relative($0, now: now)] } ?? [])).joined(separator: " · ")
    }

    /// The first line of its row, which is its name when it has no message.
    var rowTitle: String { title.isEmpty ? name : title }
}

/// How the panel shows dates, which come in seconds since 1970.
enum RefDates {
    private static let relativeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        return formatter
    }()

    /// As in `2 hours ago`.
    static func relative(_ time: Int64, now: Date = Date()) -> String {
        relativeFormatter.localizedString(for: Date(timeIntervalSince1970: TimeInterval(time)), relativeTo: now)
    }

    /// As in `1 Jan`, with the year for an older date.
    static func short(_ time: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(time))
        if Calendar.current.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}
