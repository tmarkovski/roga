/// The order a repository's remotes take the theme's remote colors in, by name
/// (decision 134). origin comes first, because it's the remote a clone starts
/// with and the one most branches track, and the rest follow from A to Z, so a
/// remote keeps its color for as long as no other remote is added ahead of it.
/// Every place that colors a branch by its remote, history and the refs panel
/// among them, goes by the same order, so a remote's branches match wherever
/// they show.
public struct RemoteOrder: Sendable, Hashable {
    /// The remotes' names, in the order they take colors.
    public let names: [String]
    /// The remotes' names from the longest to the shortest, for finding which
    /// remote a remote branch is on.
    private let longestFirst: [String]
    private let slots: [String: Int]

    public init(_ names: some Sequence<String>) {
        let unique = Set(names)
        self.names = unique.sorted { first, second in
            if (first == "origin") != (second == "origin") { return first == "origin" }
            return first < second
        }
        longestFirst = unique.sorted { $0.count > $1.count }
        slots = Dictionary(uniqueKeysWithValues: self.names.enumerated().map { ($1, $0) })
    }

    /// The remotes named by the configuration, and any that only have branches
    /// left from before they were removed, as the refs panel lists them.
    ///
    /// - Parameters:
    ///   - configured: The names of the configured remotes.
    ///   - refs: Every ref, whose remote branches can name a remote that isn't
    ///     configured any more.
    public init(configured: [String], refs: [Ref]) {
        let longest = configured.sorted { $0.count > $1.count }
        let leftover = refs.lazy
            .filter { $0.kind == .remoteBranch }
            .map { RemoteDetails.remoteName(of: $0.shortName, amongLongestFirst: longest) }
        self.init(configured + leftover)
    }

    /// Where a remote comes in the order, which says its color, or nil for a
    /// remote that isn't one of these.
    public func slot(of remote: String) -> Int? {
        slots[remote]
    }

    /// The remote a remote branch is on, by the branch's full name, such as
    /// `origin` for `refs/remotes/origin/tm/fix`. A remote's name can have
    /// slashes in it, so the longest one that fits wins, as in the refs panel.
    public func remote(ofRemoteBranch name: String) -> String? {
        guard name.hasPrefix(Ref.remoteBranchPrefix) else { return nil }
        return RemoteDetails.remoteName(of: Ref.shortName(name), amongLongestFirst: longestFirst)
    }

    /// Where the remote a remote branch is on comes in the order, by the
    /// branch's full name.
    public func slot(ofRemoteBranch name: String) -> Int? {
        remote(ofRemoteBranch: name).flatMap(slot(of:))
    }

    /// Whether another remote has the same color as the one in `slot`, because
    /// there are more remotes than colors and they go round again. Branches
    /// on such a remote name it, since their color can't (decision 134).
    ///
    /// - Parameter colors: How many colors there are for remotes.
    public func sharesColor(_ slot: Int, among colors: Int) -> Bool {
        guard colors > 0, names.count > colors else { return false }
        return slot >= colors || slot + colors < names.count
    }
}
