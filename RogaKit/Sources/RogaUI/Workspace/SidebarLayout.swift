import Foundation
import GitCore

/// A group of repositories in the sidebar's list, under a gray label
/// (decision 53).
enum SidebarGroup: Hashable, Sendable {
    /// An organization, by its name in lowercase.
    case organization(String)
    /// The repositories that aren't in an organization.
    case other

    /// What the setting that keeps collapsed groups saves for it, with one
    /// group to a line. An owner's name can't have a line break, and the prefix
    /// keeps an organization called "other" apart from Other.
    var key: String {
        switch self {
        case .organization(let id): "organization " + id
        case .other: "other"
        }
    }

    init?(key: some StringProtocol) {
        if key == "other" {
            self = .other
        } else if key.hasPrefix("organization ") {
            self = .organization(String(key.dropFirst("organization ".count)))
        } else {
            return nil
        }
    }
}

/// What order the sidebar lists repositories in, within each group or in the
/// whole list.
enum SidebarSort: String, CaseIterable, Sendable {
    /// From A to Z.
    case name
    /// The repositories whose worktrees have the most uncommitted files first,
    /// and from A to Z among those with as many.
    case changes

    var title: String {
        switch self {
        case .name: "Name"
        case .changes: "Changes"
        }
    }
}

/// How the sidebar arranges its repositories, which the Group and Sort menu
/// in its part of the title row picks, for every window (decisions 53 and
/// 210).
struct SidebarArrangement: Equatable {
    /// Whether the list has a group for each organization, and one for the
    /// rest, or every repository in one run.
    var groupsByOrganization = true
    var sort = SidebarSort.name
    /// The groups showing only their label.
    var collapsed: Set<SidebarGroup> = []
    /// Whether each repository's linked worktrees have rows under it. Without
    /// them, the repository's row stands for all its worktrees, which are in
    /// the menu on its name at the top of the window (decisions 95 and 176).
    var showsWorktrees = true

    /// The collapsed groups, from what the setting saves.
    static func collapsed(from saved: String) -> Set<SidebarGroup> {
        Set(saved.split(separator: "\n").compactMap(SidebarGroup.init(key:)))
    }

    /// What the setting saves for these collapsed groups.
    static func saved(_ collapsed: Set<SidebarGroup>) -> String {
        collapsed.map(\.key).sorted().joined(separator: "\n")
    }
}

/// The names of the settings that the sidebar and the menu bar share.
enum SidebarSettings {
    static let groupsByOrganization = "sidebarGroupsByOrganization"
    static let sort = "sidebarSort"
    static let collapsedGroups = "sidebarCollapsedGroups"
    /// Whether the list has rows for linked worktrees (decision 95).
    static let showsWorktrees = "sidebarShowsWorktrees"
    /// Whether the Agents section shows only its label (decision 210).
    static let collapsesAgents = "sidebarCollapsesAgents"
    /// Where that setting starts. The window lists only the shown repository's
    /// worktrees elsewhere, and these rows list every repository's.
    static let showsWorktreesByDefault = true
}

/// The repositories with one owner, when there are at least two of them.
struct RepositoryOrganization: Identifiable {
    /// The owner's name in lowercase, because hosts don't care about case.
    let id: String
    /// The owner's name as one of its URLs spells it.
    let name: String
    /// From A to Z.
    let repositories: [ListedRepository]

    var group: SidebarGroup { .organization(id) }
}

/// The repositories grouped by organization (decisions 16, 18 and 53).
struct RepositoryGroups {
    /// From A to Z.
    private(set) var organizations: [RepositoryOrganization] = []
    /// The repositories whose owners have no others, from A to Z by owner.
    private(set) var otherOwners: [ListedRepository] = []
    /// From A to Z.
    private(set) var noRemote: [ListedRepository] = []
    let all: [ListedRepository]
    /// The names that more than one repository has.
    let repeatedNames: Set<String>

    init(_ repositories: [ListedRepository]) {
        let sorted = repositories.sorted { first, second in
            switch first.name.localizedStandardCompare(second.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: first.path < second.path
            }
        }
        all = sorted
        repeatedNames = Set(Dictionary(grouping: sorted, by: \.name).filter { $0.value.count > 1 }.keys)
        var owned: [String: (name: String, repositories: [ListedRepository])] = [:]
        for repository in sorted {
            for owner in repository.owners {
                owned[owner.lowercased(), default: (owner, [])].repositories.append(repository)
            }
        }
        for (id, group) in owned where group.repositories.count >= 2 {
            organizations.append(RepositoryOrganization(id: id, name: group.name, repositories: group.repositories))
        }
        organizations.sort { $0.id < $1.id }
        let grouped = Set(organizations.map(\.id))
        otherOwners = sorted.filter { repository in
            !repository.owners.isEmpty && grouped.isDisjoint(with: repository.owners.map { $0.lowercased() })
        }
        otherOwners.sort { $0.nameWithOwner.localizedStandardCompare($1.nameWithOwner) == .orderedAscending }
        noRemote = sorted.filter(\.owners.isEmpty)
    }

    /// The groups, from the top: each organization from A to Z, then Other
    /// when it has any repositories.
    var groups: [SidebarGroup] {
        organizations.map(\.group) + (otherOwners.isEmpty && noRemote.isEmpty ? [] : [.other])
    }

    /// What a group's label says.
    func title(of group: SidebarGroup) -> String {
        switch group {
        case .organization(let id): organizations.first { $0.id == id }?.name ?? id
        case .other: "Other"
        }
    }

    /// Every repository with that owner, including ones listed under another
    /// of their organizations.
    func repositories(in group: SidebarGroup) -> [ListedRepository] {
        switch group {
        case .organization(let id): organizations.first { $0.id == id }?.repositories ?? []
        case .other: otherOwners + noRemote
        }
    }
}

/// What's typed in the sidebar's filter (decision 210). It narrows the list
/// and the Agents section to the repositories and worktrees whose names have
/// it, whatever the case or the accents.
struct SidebarFilter: Equatable {
    var text = ""

    /// What's looked for: the text without the spaces around it.
    var query: String { text.trimmingCharacters(in: .whitespaces) }

    /// Whether it narrows anything, which it doesn't while it's empty.
    var isOn: Bool { !query.isEmpty }

    func matches(_ name: String) -> Bool {
        !isOn || name.localizedStandardContains(query)
    }
}

/// A run of the sidebar's list under one label, which stays at the top of the
/// list while its rows scroll under it (decision 210).
struct SidebarSection: Identifiable {
    /// The group's label, or nil for the label of a list without groups,
    /// which is Repositories.
    var label: SidebarItem?
    var rows: [SidebarItem]

    var id: String { label?.id ?? "repositories" }
}

/// One row of the sidebar's list.
enum SidebarItem: Identifiable {
    /// A group's label. `hiddenWorktrees` are the folders of the worktrees it
    /// hides while it's collapsed, whose agents its mark stands for.
    case group(SidebarGroup, title: String, isCollapsed: Bool, hiddenWorktrees: [String])
    /// A repository's row, which is its main worktree. `detail` is what follows
    /// its name in gray.
    case repository(ListedRepository, title: String, detail: String?)
    /// `isLast` means nothing follows it under its repository, so the line down
    /// from the repository's row ends here.
    case worktree(ListedRepository, Worktree, isLast: Bool)
    /// The row that stands for the worktrees a collapsed repository hides, with
    /// their folders and how many uncommitted files they have. Clicking it
    /// shows them.
    case hiddenWorktrees(ListedRepository, title: String, worktrees: [String], uncommittedFiles: Int, hasConflicts: Bool, statusFailures: Int)

    var id: String {
        switch self {
        case .group(let group, _, _, _): "group \(group.key)"
        case .repository(let repository, _, _): Self.id(ofRepository: repository.path)
        case .worktree(_, let worktree, _): Self.id(ofWorktree: worktree.path)
        case .hiddenWorktrees(let repository, _, _, _, _, _): "hidden worktrees \(repository.path)"
        }
    }

    /// The id of a repository's row, by its git directory. The sidebar scrolls
    /// to a row by this id, which is the one the list gives the row.
    static func id(ofRepository path: String) -> String { "repository \(path)" }

    /// The id of a linked worktree's row, by its folder.
    static func id(ofWorktree path: String) -> String { "worktree \(path)" }

    /// The folders of the worktrees whose agents the row's mark stands for
    /// (decision 41). A repository's row is its main worktree, and the row for
    /// hidden worktrees marks the most urgent of the ones it hides, as its
    /// count adds up their files, so that an agent waiting in one shows
    /// without expanding the repository. A collapsed group's label does the
    /// same for every worktree it hides.
    var markedWorktrees: [String] {
        switch self {
        case .group(_, _, _, let worktrees): worktrees
        case .repository(let repository, _, _): repository.worktrees.first.map { [$0.path] } ?? []
        case .worktree(_, let worktree, _): [worktree.path]
        case .hiddenWorktrees(_, _, let worktrees, _, _, _): worktrees
        }
    }

    /// The folder name of the repository this row belongs to, which picks its
    /// mark's daily animation, or nil for a group's label.
    var repositoryName: String? {
        switch self {
        case .group: nil
        case .repository(let repository, _, _),
             .worktree(let repository, _, _),
             .hiddenWorktrees(let repository, _, _, _, _, _):
            repository.folderName
        }
    }
}

/// Works out the rows that the sidebar's list shows (docs/main-window/sidebar.md).
struct SidebarLayout {
    let groups: RepositoryGroups
    let arrangement: SidebarArrangement
    let selection: WorktreeSelection?
    /// What's typed in the sidebar's filter, which narrows the list to the
    /// repositories and worktrees whose names have it (decision 210). While
    /// there's something typed, nothing is folded, so that every match shows.
    var filter = SidebarFilter()

    /// The list under its labels: a group's rows under the group's label, or
    /// every row under Repositories when the list has no groups. A list with
    /// no rows has no label either.
    var sections: [SidebarSection] { Self.sections(of: items) }

    static func sections(of items: [SidebarItem]) -> [SidebarSection] {
        var sections: [SidebarSection] = []
        for item in items {
            if case .group = item {
                sections.append(SidebarSection(label: item, rows: []))
            } else if sections.isEmpty {
                sections.append(SidebarSection(label: nil, rows: [item]))
            } else {
                sections[sections.count - 1].rows.append(item)
            }
        }
        return sections
    }

    var items: [SidebarItem] {
        var items: [SidebarItem] = []
        guard arrangement.groupsByOrganization else {
            for repository in sorted(groups.all) { append(repository, to: &items) }
            return items
        }
        // A repository with remotes in two organizations is listed once, under
        // the first of its owners that has a group, which is `origin`'s when
        // that one does.
        let organizations = Set(groups.organizations.map(\.id))
        func listedGroup(of repository: ListedRepository) -> SidebarGroup {
            repository.owners.lazy.map { $0.lowercased() }.first(where: organizations.contains).map(SidebarGroup.organization) ?? .other
        }
        // With no organization, Other would be the only label, with nothing
        // to separate it from, so its repositories are listed without one.
        guard !groups.organizations.isEmpty else {
            for repository in sorted(groups.repositories(in: .other)) {
                append(repository, title: title(of: repository), to: &items)
            }
            return items
        }
        for group in groups.groups {
            let repositories = groups.repositories(in: group).filter { repository in
                listedGroup(of: repository) == group && matches(repository, title: title(of: repository)) != nil
            }
            guard !repositories.isEmpty else { continue }
            let isCollapsed = arrangement.collapsed.contains(group) && !filter.isOn
            // A collapsed group goes on showing the repository that has the
            // selected worktree, as a collapsed repository does.
            let shown = isCollapsed ? repositories.filter(hasSelection) : repositories
            let hidden = isCollapsed ? repositories.filter { !hasSelection($0) } : []
            items.append(.group(group, title: groups.title(of: group), isCollapsed: isCollapsed, hiddenWorktrees: hidden.flatMap { $0.worktrees.map(\.path) }))
            for repository in sorted(shown) {
                append(repository, title: title(of: repository), to: &items)
            }
        }
        return items
    }

    /// What the list calls a repository, which is what the filter looks in,
    /// here and in the Agents section. It's the repository's name, and its
    /// owner's before it where no label says the owner: in Other, and in a
    /// list where no owner has a group. A list that isn't grouped has names
    /// alone.
    func title(of repository: ListedRepository) -> String {
        guard arrangement.groupsByOrganization else { return repository.name }
        let organizations = Set(groups.organizations.map(\.id))
        let hasGroup = repository.owners.contains { organizations.contains($0.lowercased()) }
        return hasGroup ? repository.name : repository.nameWithOwner
    }

    /// The linked worktrees the filter leaves under a repository, or nil when
    /// it leaves the repository out. A repository whose own name matches
    /// keeps all of them, and one that doesn't keeps those whose names do.
    /// With worktrees hidden, the repository's row stands for them, so a
    /// worktree's name still keeps it in the list.
    private func matches(_ repository: ListedRepository, title: String) -> [Worktree]? {
        let linked = repository.worktrees.filter { !$0.isMain }
        guard filter.isOn, !filter.matches(title) else { return linked }
        let kept = linked.filter { filter.matches($0.sidebarTitle) }
        return kept.isEmpty ? nil : kept
    }

    /// The repositories in the order `arrangement` picks, from ones that are
    /// in order by name.
    private func sorted(_ repositories: [ListedRepository]) -> [ListedRepository] {
        switch arrangement.sort {
        case .name:
            return repositories
        case .changes:
            // By the number first, and then by where each was, which keeps
            // repositories with as many in order by name.
            let files: [Int] = repositories.map { $0.uncommittedFiles.values.reduce(0, +) }
            let order: [Int] = repositories.indices.sorted { first, second in
                files[first] != files[second] ? files[first] > files[second] : first < second
            }
            return order.map { repositories[$0] }
        }
    }

    private func hasSelection(_ repository: ListedRepository) -> Bool {
        selection?.repository == repository.path
    }

    /// A collapsed repository shows only its selected worktree and the ones it's
    /// keeping, and a row for the rest. With worktrees hidden, a repository has
    /// only its own row.
    private func append(_ repository: ListedRepository, title: String? = nil, to items: inout [SidebarItem]) {
        let title = title ?? self.title(of: repository)
        guard let linked = matches(repository, title: title) else { return }
        items.append(.repository(repository, title: title, detail: detail(of: repository)))
        guard arrangement.showsWorktrees else { return }
        func isShown(_ worktree: Worktree) -> Bool {
            filter.isOn || repository.isExpanded || repository.keptWorktrees.contains(worktree.path) || isSelected(worktree, in: repository)
        }
        let shown = linked.filter(isShown)
        let hidden = linked.filter { !isShown($0) }
        for worktree in shown {
            items.append(.worktree(repository, worktree, isLast: hidden.isEmpty && worktree.path == shown.last?.path))
        }
        guard !hidden.isEmpty else { return }
        // A repository jj shares has workspaces (decisions 143 and 156).
        let kind = repository.worktrees.first?.jjWorkspace == nil ? "worktree" : "workspace"
        let noun = hidden.count == 1 ? kind : kind + "s"
        items.append(.hiddenWorktrees(
            repository,
            title: shown.isEmpty ? "\(hidden.count) \(noun)" : "\(hidden.count) more \(noun)",
            worktrees: hidden.map(\.path),
            uncommittedFiles: hidden.reduce(0) { $0 + repository.uncommittedFiles[$1.path, default: 0] },
            hasConflicts: hidden.contains { repository.conflictedWorktrees.contains($0.path) },
            statusFailures: hidden.count { repository.statusFailures[$0.path] != nil }
        ))
    }

    /// The folder it's in when another repository has the same name, or else
    /// the main worktree's branch unless it's the usual one. In a repository
    /// jj shares, it's always the main workspace's name followed by `@`, as
    /// in `default@`, after the folder when there is one (decision 156).
    private func detail(of repository: ListedRepository) -> String? {
        let main = repository.worktrees.first
        let workspace = main?.jjWorkspace == nil ? nil : main?.sidebarTitle
        if groups.repeatedNames.contains(repository.name) {
            let folder = (repository.parentFolder as NSString).abbreviatingWithTildeInPath
            return workspace.map { folder + " · " + $0 } ?? folder
        }
        if let workspace { return workspace }
        guard let main, !main.isBare, !["main", "master"].contains(main.title) else { return nil }
        return main.title
    }

    private func isSelected(_ worktree: Worktree, in repository: ListedRepository) -> Bool {
        selection == WorktreeSelection(repository: repository.path, worktree: worktree.path)
    }
}
