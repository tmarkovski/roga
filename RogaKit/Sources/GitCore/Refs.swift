/// A branch, remote branch, tag or other ref.
public struct Ref: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// A local branch, under `refs/heads/`.
        case branch
        /// A remote-tracking branch, under `refs/remotes/`.
        case remoteBranch
        /// A tag, under `refs/tags/`.
        case tag
        /// Anything else, such as `refs/stash`, notes or replace refs.
        case other
    }

    /// The full name, such as `refs/heads/main`.
    public var name: String
    /// The object the ref points to, which is a tag object for an annotated
    /// tag.
    public var target: ObjectID
    /// The object the ref leads to after following annotated tags. It's
    /// almost always a commit, but a tag can lead to a tree or a blob.
    public var peeled: ObjectID
    /// The full name of the ref this one stands for, such as
    /// `refs/remotes/origin/main` for `refs/remotes/origin/HEAD`, or nil when
    /// it isn't symbolic.
    public var symbolicTarget: String?
    /// The full name of the branch this one tracks, such as
    /// `refs/remotes/origin/main`, or nil when it doesn't track one. That
    /// branch may no longer exist.
    public var upstream: String?

    /// - Parameter peeled: What an annotated tag leads to, or nil for any
    ///   other ref, which leads to its target.
    public init(name: String, target: ObjectID, peeled: ObjectID? = nil, symbolicTarget: String? = nil, upstream: String? = nil) {
        self.name = name
        self.target = target
        self.peeled = peeled ?? target
        self.symbolicTarget = symbolicTarget
        self.upstream = upstream
    }

    public var kind: Kind {
        if name.hasPrefix(Self.branchPrefix) { .branch }
        else if name.hasPrefix(Self.remoteBranchPrefix) { .remoteBranch }
        else if name.hasPrefix(Self.tagPrefix) { .tag }
        else { .other }
    }

    /// The name without its prefix, such as `main`, `origin/main` or `v1.0`.
    public var shortName: String { Self.shortName(name) }

    /// The upstream, when it's a remote's branch of the same name, as
    /// `refs/remotes/origin/main` is for `main`. A remote whose name has a
    /// slash in it doesn't count, because a ref's name alone can't tell it from
    /// a branch whose name has one.
    public var upstreamOfSameName: String? {
        guard let upstream, Self.nameOnItsRemote(upstream) == shortName else { return nil }
        return upstream
    }

    /// What a remote's branch is called on its remote, such as `tm/fix` for
    /// `refs/remotes/origin/tm/fix`, or nil for any other ref. It's whatever
    /// follows the first slash, because a ref's name alone can't say where a
    /// remote's name ends.
    public static func nameOnItsRemote(_ name: String) -> String? {
        guard name.hasPrefix(remoteBranchPrefix) else { return nil }
        let remoteAndBranch = name.dropFirst(remoteBranchPrefix.count)
        guard let slash = remoteAndBranch.firstIndex(of: "/") else { return nil }
        return String(remoteAndBranch[remoteAndBranch.index(after: slash)...])
    }

    /// What jj calls a ref: a remote's branch as its bookmark at the remote,
    /// as in `tm/fix@origin` for `refs/remotes/origin/tm/fix`, and any other
    /// ref by its short name. The remote's name is up to the first slash, as
    /// in `nameOnItsRemote(_:)`.
    public static func jjName(_ name: String) -> String {
        guard let onRemote = nameOnItsRemote(name) else { return shortName(name) }
        let remote = name.dropFirst(remoteBranchPrefix.count).prefix { $0 != "/" }
        return "\(onRemote)@\(remote)"
    }

    /// Shortens a full ref name, such as `refs/heads/main` to `main`.
    public static func shortName(_ name: String) -> String {
        for prefix in [branchPrefix, remoteBranchPrefix, tagPrefix] where name.hasPrefix(prefix) {
            return String(name.dropFirst(prefix.count))
        }
        return name.hasPrefix("refs/") ? String(name.dropFirst("refs/".count)) : name
    }

    public static let branchPrefix = "refs/heads/"
    public static let remoteBranchPrefix = "refs/remotes/"
    public static let tagPrefix = "refs/tags/"
}

/// Every ref in a repository, and what `HEAD` points to.
public struct RefList: Sendable, Hashable {
    /// The refs, sorted by name.
    public var refs: [Ref]
    /// The full name of the branch `HEAD` points to, or nil when `HEAD` is
    /// detached or its branch has no commits yet.
    public var currentBranch: String?
    /// The commit `HEAD` points to, or nil when there's none yet.
    public var head: ObjectID?
    /// The full name of the branch `HEAD` points to while that branch has no
    /// commits yet, as in a new repository or after `git switch --orphan`,
    /// which `currentBranch` leaves out because there's no ref by that name
    /// yet. Nil once it has a commit, and for a detached `HEAD`.
    public var unbornBranch: String?
    /// The folders of the repository's worktrees, the main one's first, or none
    /// for a list read without them. A worktree whose folder is missing is left
    /// out, and so is a bare repository's own folder.
    public var worktrees: [String]
    /// The commit `HEAD` is on in each of `worktrees` that's on no branch, by
    /// its folder, which no ref may lead to.
    public var detachedHeads: [String: ObjectID]

    public init(refs: [Ref] = [], currentBranch: String? = nil, head: ObjectID? = nil, unbornBranch: String? = nil, worktrees: [String] = [], detachedHeads: [String: ObjectID] = [:]) {
        self.refs = refs
        self.currentBranch = currentBranch
        self.head = head
        self.unbornBranch = unbornBranch
        self.worktrees = worktrees
        self.detachedHeads = detachedHeads
    }

    /// The branch that others are compared with when they have no upstream.
    /// That's the one a remote's `HEAD` names, preferring origin, and the
    /// local branch of that name if there is one. Without a remote's `HEAD`,
    /// it's a local `main` or `master`.
    public var mainBranch: Ref? {
        func ref(_ name: String) -> Ref? { refs.first { $0.name == name } }
        if let remoteHead, let target = remoteHead.symbolicTarget {
            let folder = remoteHead.name.dropLast("HEAD".count)
            return ref(Ref.branchPrefix + target.dropFirst(folder.count)) ?? ref(target)
        }
        return ref(Ref.branchPrefix + "main") ?? ref(Ref.branchPrefix + "master")
    }

    /// The remote branch that a remote's `HEAD` names, preferring origin's,
    /// as in `refs/remotes/origin/main`. It's where the main branch's commits
    /// are on the remote even when the local branch has no upstream set, as
    /// after `git push origin main` without `-u`.
    public var remoteMainBranch: Ref? {
        guard let target = remoteHead?.symbolicTarget else { return nil }
        return refs.first { $0.name == target }
    }

    /// The commits that say where the main branch's work is, each once: the
    /// main branch's own first, then its upstream's and `remoteMainBranch`'s.
    /// A branch with no upstream is ahead of the main branch by the fewest
    /// commits it has that one of these doesn't, which leaves out what the
    /// main branch hasn't pulled yet, for a branch made from the remote, and
    /// what it hasn't pushed, for a branch made from it. Empty without a main
    /// branch.
    public var mainBranchCommits: [ObjectID] {
        guard let main = mainBranch else { return [] }
        let upstream = main.upstream.flatMap { name in refs.first { $0.name == name } }
        var commits: [ObjectID] = []
        for ref in [main, upstream, remoteMainBranch].compactMap(\.self) where !commits.contains(ref.peeled) {
            commits.append(ref.peeled)
        }
        return commits
    }

    /// The main branch as one remote has it: the branch that the remote's `HEAD`
    /// names, the one with the main branch's name, and the main branch's upstream when
    /// it's on that remote. Other remotes' don't count, since deleting a branch from
    /// one would take commits that only another has (decision 209).
    public func mainBranches(on remote: String) -> [Ref] {
        guard let main = mainBranch else { return [] }
        // Without a local one, main is the branch that `remoteHead` names.
        let itsFolder = remoteHead?.name.dropLast("HEAD".count) ?? ""
        let name = main.kind == .branch ? main.shortName : String(main.name.dropFirst(itsFolder.count))
        let folder = Ref.remoteBranchPrefix + remote + "/"
        let head = refs.first { $0.name == folder + "HEAD" }?.symbolicTarget
        let names = Set([folder + name, main.upstream, head].compactMap(\.self).filter { $0.hasPrefix(folder) })
        return refs.filter { names.contains($0.name) }
    }

    /// A remote's `HEAD`, which names that remote's main branch, preferring
    /// origin's.
    private var remoteHead: Ref? {
        let remoteHeads = refs.filter { $0.kind == .remoteBranch && $0.symbolicTarget != nil && $0.name.hasSuffix("/HEAD") }
        return remoteHeads.first { $0.name == Ref.remoteBranchPrefix + "origin/HEAD" } ?? remoteHeads.first
    }
}

/// What the main branch may be called on any of the repository's remotes, which
/// says whether a branch that was renamed still has a remote branch of its own.
/// Someone who has committed to main by mistake renames it to go on from there,
/// and main isn't that branch's own (decision 205).
public struct MainNames: Sendable, Hashable {
    /// The names, or nil when no remote says and there's no `main` or `master`
    /// here, so that any branch could be main.
    private var known: Set<String>?

    /// The refs that say: every remote's `HEAD`, and `main` and `master` here.
    ///
    /// - Parameter refs: Refs by their full names, with the ref that each one
    ///   points to when it's symbolic. Any others are left out.
    public init(_ refs: some Sequence<(name: String, symbolicTarget: String?)>) {
        var names: Set<String> = []
        for ref in refs {
            if ref.name == Ref.branchPrefix + "main" || ref.name == Ref.branchPrefix + "master" {
                names.insert(Ref.shortName(ref.name))
            } else if let target = ref.symbolicTarget, ref.name.hasPrefix(Ref.remoteBranchPrefix), ref.name.hasSuffix("/HEAD") {
                // Up to `HEAD` it's the remote's folder, whose name can have a slash.
                let folder = ref.name.dropLast("HEAD".count)
                if target.hasPrefix(folder) { names.insert(String(target.dropFirst(folder.count))) }
            }
        }
        // A remote's `HEAD` stays as it was cloned when the remote changes its
        // main branch, so both of the usual names count either way.
        known = names.isEmpty ? nil : names.union(["main", "master"])
    }

    /// Whether a remote's branch could be the main branch, by its name there,
    /// without `refs/heads/`.
    public func mayInclude(_ name: String) -> Bool {
        known?.contains(name) ?? true
    }

    /// Whether a merge may have brought in the main branch itself, going by the names
    /// git puts in its subject. A pull that merges has `Merge branch 'main' of <url>`,
    /// and `git merge origin/main` has `Merge remote-tracking branch 'origin/main'`.
    public func wereMerged(by subject: String) -> Bool {
        guard subject.hasPrefix("Merge ") else { return false }
        // Merging a commit by its hash doesn't say which branch it's from.
        if subject.hasPrefix("Merge commit '") { return true }
        // `git merge origin` merges that remote's `HEAD`.
        let mayBeRemote = subject.hasPrefix("Merge remote-tracking branch ")
        // What it was merged into comes after this, and GitLab puts that in quotes too.
        let merged = subject.firstRange(of: " into ").map { subject[..<$0.lowerBound] } ?? subject[...]
        // Every other piece is between two quotes.
        return merged.split(separator: "'", omittingEmptySubsequences: false).enumerated().contains { index, name in
            index % 2 == 1 && (mayEnd(name) || mayBeRemote && !name.contains("/"))
        }
    }

    /// Whether a name could be the main branch's once a remote's name, or a whole
    /// `refs/remotes/origin/`, is taken off its start. GitHub has `acme:main` for a
    /// branch of someone else's fork, and no branch's name can have a colon.
    private func mayEnd(_ name: Substring) -> Bool {
        var rest = name.split(separator: ":").last ?? name
        while rest != "HEAD", !mayInclude(String(rest)) {
            guard let slash = rest.firstIndex(of: "/") else { return false }
            rest = rest[rest.index(after: slash)...]
        }
        return true
    }
}

extension RefList {
    public var mainNames: MainNames {
        MainNames(refs.lazy.map { (name: $0.name, symbolicTarget: $0.symbolicTarget) })
    }
}
