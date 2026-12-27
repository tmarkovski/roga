import Foundation

/// Where a worktree's branch stands against its upstream, and what pulling and
/// pushing it would take (decision 19).
public struct BranchStatus: Sendable, Hashable {
    /// The branch's full name.
    public var branch: String
    /// The full name of its upstream, unless it has none or that's gone.
    public var upstream: String?
    /// Whether its upstream has been deleted from the remote.
    public var upstreamIsGone: Bool
    /// How many commits it has that its upstream doesn't.
    public var ahead: Int
    /// How many commits its upstream has that it doesn't.
    public var behind: Int
    /// The remote to fetch from, which is the one it tracks, or `origin` when it
    /// tracks none. It's nil when the repository has neither (decision 20).
    public var remote: String?
    /// The remote a first push goes to, or nil when there's none.
    public var pushRemote: String?
    /// What `branch.<name>.rebase` or `pull.rebase` says, or nil when neither
    /// is set.
    public var pullRebase: String?
    /// What its upstream is called on the remote, as `refs/heads/fix-login`,
    /// when it tracks a branch on a remote that's configured.
    public var upstreamOnRemote: String?
    /// The other remotes' branches of its name, which it doesn't track, and
    /// how far it is from each (decision 136).
    public var copies: [Copy]

    /// A remote's branch of the branch's name that the branch doesn't track.
    public struct Copy: Sendable, Hashable {
        /// Its full name, as `refs/remotes/ado/main`.
        public var name: String
        /// The remote it's on.
        public var remote: String
        /// How many commits the branch has that it doesn't.
        public var ahead: Int
        /// How many commits it has that the branch doesn't.
        public var behind: Int

        public init(name: String, remote: String, ahead: Int = 0, behind: Int = 0) {
            self.name = name
            self.remote = remote
            self.ahead = ahead
            self.behind = behind
        }
    }

    public init(
        branch: String,
        upstream: String? = nil,
        upstreamIsGone: Bool = false,
        ahead: Int = 0,
        behind: Int = 0,
        remote: String? = nil,
        pushRemote: String? = nil,
        pullRebase: String? = nil,
        upstreamOnRemote: String? = nil,
        copies: [Copy] = []
    ) {
        self.branch = branch
        self.upstream = upstream
        self.upstreamIsGone = upstreamIsGone
        self.ahead = ahead
        self.behind = behind
        self.remote = remote
        self.pushRemote = pushRemote
        self.pullRebase = pullRebase
        self.upstreamOnRemote = upstreamOnRemote
        self.copies = copies
    }

    /// Whether git would have to combine the branch with its upstream to pull,
    /// and would reject a push.
    public var hasDiverged: Bool { ahead > 0 && behind > 0 }

    /// What clicking to pull runs, which is nil when there's nothing to pull, or
    /// when the branch has diverged and the user's configuration doesn't say
    /// whether to rebase or merge.
    public var pull: Pull? {
        guard behind > 0 else { return nil }
        if ahead == 0 { return .fastForward }
        return pullRebase == nil ? nil : .configured
    }

    /// What clicking to push runs, or nil when there's nothing to push, or when
    /// git would reject the push because the branch is behind.
    public var push: Push? {
        if upstream == nil { return pushRemote.map(Push.firstTime) }
        return ahead > 0 && behind == 0 ? .toUpstream : nil
    }

    /// What clicking to push runs, knowing which branch is main. A branch whose
    /// upstream is called something else on the remote, as after Rename
    /// Branch…, pushes to it by that name (decision 120), since a plain `git
    /// push` refuses then under `push.default=simple`, which is git's default.
    ///
    /// A branch that tracks the main branch, as `git worktree add -b fix
    /// ../fix origin/main` makes it, is pushed under its own name instead,
    /// which becomes its upstream, so that `↑` can't put its commits on main
    /// (decision 205). Being behind main doesn't stop that, since main isn't
    /// where it goes.
    ///
    /// While there's no telling which branch is main, a branch whose upstream
    /// has another name keeps the plain push, which refuses.
    ///
    /// - Parameter main: The main branch's full name, as
    ///   `refs/remotes/origin/main`, or nil when that isn't known.
    public func push(main: String?) -> Push? {
        guard let main, let upstream else { return push }
        let nameOnRemote = self.nameOnRemote(of: upstream)
        guard nameOnRemote != Ref.shortName(branch) else { return push }
        if Ref.isMain(upstream, onRemote: nameOnRemote, main: main) {
            guard let pushRemote else { return push }
            return ahead > 0 ? .firstTime(remote: pushRemote) : nil
        }
        guard push == .toUpstream, let remote, let onRemote = upstreamOnRemote, onRemote.hasPrefix(Ref.branchPrefix) else { return push }
        return .otherBranch(Ref.shortName(branch), remote: remote, onRemote: Ref.shortName(onRemote))
    }

    /// Which remote branch Force Push may overwrite, or nil when there's none.
    ///
    /// It's never the main branch for a branch that only tracks it, which a
    /// plain force push does overwrite when `push.default` is `upstream`. So
    /// while there's no telling which branch is main, there's none for a branch
    /// whose upstream has another name (decision 206).
    ///
    /// - Parameter main: The main branch's full name, as
    ///   `refs/remotes/origin/main`, or nil when that isn't known.
    public func forcePushTarget(main: String?) -> ForcePushTarget? {
        guard let upstream else { return nil }
        let nameOnRemote = self.nameOnRemote(of: upstream)
        if nameOnRemote == Ref.shortName(branch) { return .sameName }
        guard let main, !Ref.isMain(upstream, onRemote: nameOnRemote, main: main) else { return nil }
        guard let remote, let onRemote = upstreamOnRemote, onRemote.hasPrefix(Ref.branchPrefix) else { return nil }
        return .otherName(Ref.shortName(onRemote), remote: remote)
    }

    /// What the upstream is called where it is, as `main` for
    /// `refs/remotes/origin/main`, or nil when there's no telling.
    private func nameOnRemote(of upstream: String) -> String? {
        upstreamOnRemote.map(Ref.shortName) ?? Ref.nameOnItsRemote(upstream)
    }
}

/// The remote branch a force push overwrites, which is the branch's upstream.
public enum ForcePushTarget: Sendable, Hashable {
    /// It's called the same as the branch.
    case sameName
    /// It's called something else on the remote, as after Rename Branch….
    case otherName(String, remote: String)
}

/// How far a branch is from its upstream, without what pulling and pushing
/// need, for saying it about many branches at once.
public struct UpstreamCounts: Sendable, Hashable {
    public var ahead: Int
    public var behind: Int
    /// Whether its upstream has been deleted from the remote, which leaves
    /// nothing to count against.
    public var isGone: Bool

    public init(ahead: Int = 0, behind: Int = 0, isGone: Bool = false) {
        self.ahead = ahead
        self.behind = behind
        self.isGone = isGone
    }
}

/// How many commits a branch that has never had an upstream has that neither
/// the main branch nor the main branch's upstream has, which are commits that
/// haven't gone anywhere yet.
public struct MainCounts: Sendable, Hashable {
    /// The main branch's short name, as in `main`.
    public var main: String
    public var ahead: Int

    public init(main: String, ahead: Int) {
        self.main = main
        self.ahead = ahead
    }
}

/// How far several branches are from where their commits go, for saying it
/// about many branches at once.
public struct BranchCounts: Sendable, Hashable {
    /// By each branch's full name, for the branches that have an upstream or
    /// had one that's gone.
    public var upstreams: [String: UpstreamCounts]
    /// By each branch's full name, for the branches that have never had an
    /// upstream and have commits that the main branch doesn't.
    public var aheadOfMain: [String: MainCounts]

    public init(upstreams: [String: UpstreamCounts] = [:], aheadOfMain: [String: MainCounts] = [:]) {
        self.upstreams = upstreams
        self.aheadOfMain = aheadOfMain
    }
}

/// A way of pulling a worktree's branch.
public enum Pull: Sendable, Hashable {
    /// For a branch that's only behind.
    case fastForward
    /// Does what the user's configuration says.
    case configured
    case rebase
    /// `--ff` is there because someone who chose to merge wants that even if
    /// `pull.ff` says `only`.
    case merge

    public var arguments: [String] {
        switch self {
        case .fastForward: ["pull", "--ff-only"]
        case .configured: ["pull"]
        case .rebase: ["pull", "--rebase"]
        case .merge: ["pull", "--no-rebase", "--ff"]
        }
    }

    /// What makes this the way a repository pulls from now on, for the two ways
    /// that someone chooses between.
    public var rememberArguments: [String]? {
        switch self {
        case .rebase: ["config", "pull.rebase", "true"]
        case .merge: ["config", "pull.rebase", "false"]
        case .fastForward, .configured: nil
        }
    }
}

/// A way of pushing a worktree's branch.
public enum Push: Sendable, Hashable {
    /// To the branch's upstream.
    case toUpstream
    /// Under the branch's own name, to a remote that doesn't have it yet, which
    /// becomes its upstream, in place of the main branch when it tracks that.
    case firstTime(remote: String)
    /// Overwrites the upstream, unless it has commits that the branch never
    /// had. `--force-if-includes` is there because Roga fetches by itself
    /// (decision 20): a lease alone trusts the remote branch as it was last
    /// fetched, which may have brought in commits nobody has seen.
    case forceWithLease
    /// Overwrites the upstream of a branch, by its short name, when that's
    /// called something else on the remote (decision 206). It names the commit
    /// it replaces, and git refuses when the remote branch is on another one.
    ///
    /// `--force-if-includes` can't be used here. git looks for the commits in
    /// the reflog of a local branch with the remote branch's name, which a
    /// renamed branch no longer has, so it rejects every push. Roga checks the
    /// branch's own reflog before it offers this.
    case forceOtherName(String, remote: String, onRemote: String, replacing: ObjectID)
    /// A branch by its short name, to the remote branch it tracks: one other
    /// than the one checked out, or the one checked out when its upstream is
    /// called something else on the remote (decision 120). `onRemote` is what
    /// that's called there, when it isn't called the same.
    case otherBranch(String, remote: String, onRemote: String?)
    /// A branch other than the one checked out, to a remote that doesn't have it
    /// yet, which becomes its upstream.
    case otherBranchFirstTime(String, remote: String)
    /// A branch other than the one checked out that tracks the main branch,
    /// under its own name, which becomes its upstream (decision 205). The
    /// command names both ends, because git sends a branch given by its name
    /// alone to its upstream when `push.default` is `upstream`.
    case otherBranchTrackingMain(String, remote: String)
    /// One tag, by its short name, and no other. `--tags` would push every tag,
    /// and `--follow-tags` leaves lightweight tags behind, which is what Roga
    /// makes. The full name keeps git from pushing a branch with the same name
    /// instead. git refuses when the remote has a tag of that name on another
    /// commit, and says it's up to date when it's on the same one.
    case tag(String, remote: String)

    public var arguments: [String] {
        switch self {
        case .toUpstream: ["push"]
        case .firstTime(let remote): ["push", "--set-upstream", remote, "HEAD"]
        case .forceWithLease: ["push", "--force-with-lease", "--force-if-includes"]
        case .forceOtherName(let branch, let remote, let onRemote, let commit):
            ["push", "--force-with-lease=\(onRemote):\(commit.hex)", remote, "\(branch):\(onRemote)"]
        case .otherBranch(let branch, let remote, let onRemote): ["push", remote, onRemote.map { "\(branch):\($0)" } ?? branch]
        case .otherBranchFirstTime(let branch, let remote): ["push", "--set-upstream", remote, branch]
        case .otherBranchTrackingMain(let branch, let remote): ["push", "--set-upstream", remote, "\(branch):\(branch)"]
        case .tag(let name, let remote): ["push", remote, Ref.tagPrefix + name]
        }
    }

    /// The remote a tag is pushed to. That's where the current branch pushes, which
    /// follows `branch.<name>.pushRemote` and `remote.pushDefault`, as a branch's
    /// first push does. With `HEAD` detached there's no branch to go by, so it's
    /// `origin`, or the only remote there is.
    ///
    /// - Parameters:
    ///   - branchPushRemote: Where the current branch pushes, or nil when `HEAD`
    ///     is detached. `BranchStatus.pushRemote` is only ever a remote that exists.
    ///   - remotes: The names of the repository's remotes.
    /// - Returns: The remote, or nil when there's none to choose.
    public static func remote(forTagWith branchPushRemote: String?, among remotes: [String]) -> String? {
        if let branchPushRemote { return branchPushRemote }
        if remotes.contains("origin") { return "origin" }
        return remotes.count == 1 ? remotes[0] : nil
    }
}

/// A new branch, on the commit a worktree is on, or on another one.
public struct NewBranch: Sendable, Hashable {
    public var name: String
    /// Whether it gets a new worktree of its own, rather than the worktree
    /// switching to it.
    public var inNewWorktree: Bool
    /// The commit it starts from, when that isn't the one the worktree is on.
    public var startPoint: ObjectID?

    public init(name: String, inNewWorktree: Bool = false, startPoint: ObjectID? = nil) {
        self.name = name
        self.inNewWorktree = inNewWorktree
        self.startPoint = startPoint
    }

    /// Where its worktree goes: next to the worktree it's made from, named
    /// after the branch. A branch's name can have slashes in it, and a folder's
    /// shouldn't.
    public var folder: String {
        "../" + name.replacing("/", with: "-")
    }

    public var arguments: [String] {
        (inNewWorktree ? ["worktree", "add", "-b", name, folder] : ["switch", "-c", name]) + (startPoint.map { [$0.hex] } ?? [])
    }
}

/// A new name for a branch, which renames it here and nowhere else (decision
/// 120). git takes its upstream, its reflog and its settings along, so it
/// keeps tracking the same remote branch, which keeps its name, and a
/// worktree that has it checked out stays on it.
public struct BranchRename: Sendable, Hashable {
    /// What's wrong with the new name before git sees it.
    public enum Problem: Sendable, Hashable {
        /// It starts with a hyphen, which git would take for an option.
        case startsWithHyphen
    }

    /// The branch's short name.
    public var branch: String
    /// The short name it gets.
    public var name: String

    public init(branch: String, name: String) {
        self.branch = branch
        self.name = name
    }

    /// Whether it would keep the name it has, which runs nothing.
    public var keepsName: Bool { name == branch }

    public var problem: Problem? {
        name.hasPrefix("-") ? .startsWithHyphen : nil
    }

    /// `-m` rather than `-M`, so that git refuses a name another branch has.
    public var arguments: [String] {
        ["branch", "-m", branch, name]
    }
}

/// A new lightweight tag on a commit.
public struct NewTag: Sendable, Hashable {
    public var name: String
    public var commit: ObjectID

    public init(name: String, commit: ObjectID) {
        self.name = name
        self.commit = commit
    }

    public var arguments: [String] {
        ["tag", name, commit.hex]
    }
}

/// A new remote, which pulls from one URL and can push to another.
public struct NewRemote: Sendable, Hashable {
    /// What's wrong with what's been typed, beside anything still being empty.
    public enum Problem: Sendable, Hashable {
        case nameTaken
        /// Has a space, or starts with a hyphen, which git would take for an option.
        case badName
        /// Starts with a hyphen, which git would take for an option.
        case badURL
    }

    public var name: String
    public var url: String
    /// Where it pushes, when that isn't `url`.
    public var pushURL: String?

    public init(name: String, url: String, pushURL: String? = nil) {
        self.name = name
        self.url = url
        self.pushURL = pushURL == url || pushURL?.isEmpty == true ? nil : pushURL
    }

    /// - Parameter remotes: The names of the remotes there are.
    public func problem(among remotes: [String]) -> Problem? {
        if remotes.contains(name) { return .nameTaken }
        if name.hasPrefix("-") || name.contains(where: \.isWhitespace) { return .badName }
        if url.hasPrefix("-") || pushURL?.hasPrefix("-") == true { return .badURL }
        return nil
    }

    /// Whether it's ready to add. git has the last word on the name.
    public func canBeAdded(among remotes: [String]) -> Bool {
        !name.isEmpty && !url.isEmpty && problem(among: remotes) == nil
    }

    /// What to run, in order, by their arguments after `git`.
    public var commands: [[String]] {
        [["remote", "add", name, url]] + (pushURL.map { [["remote", "set-url", "--push", name, $0]] } ?? [])
    }
}

/// One of the repository's remotes, as git has it set up.
public struct RemoteSetup: Sendable, Hashable {
    public var name: String
    /// Where it fetches from, which is its first URL.
    public var url: String
    /// Its first push URL, or nil when it pushes to `url`.
    public var pushURL: String?

    public init(name: String, url: String, pushURL: String? = nil) {
        self.name = name
        self.url = url
        self.pushURL = pushURL
    }
}

/// A remote's name and URLs as they're being changed. The URLs start out as
/// `RemoteAddress.editable(_:)` shows them, and only one that's changed is set
/// again, so a user name and password left out of it stay.
public struct RemoteEdit: Sendable, Hashable {
    /// The remote as it is now.
    public var remote: RemoteSetup
    public var name: String
    public var url: String
    /// Empty when it pushes to `url`.
    public var pushURL: String

    /// The remote's own name and URLs, as they start out.
    public init(_ remote: RemoteSetup) {
        self.init(remote, name: remote.name, url: RemoteAddress.editable(remote.url), pushURL: remote.pushURL.map(RemoteAddress.editable) ?? "")
    }

    public init(_ remote: RemoteSetup, name: String, url: String, pushURL: String) {
        self.remote = remote
        self.name = name
        self.url = url
        self.pushURL = pushURL
    }

    public var renames: Bool { name != remote.name }
    public var changesURL: Bool { url != RemoteAddress.editable(remote.url) }
    public var changesPushURL: Bool { pushURL != (remote.pushURL.map(RemoteAddress.editable) ?? "") }

    /// What's wrong with what's been typed, beside anything still being empty.
    ///
    /// - Parameter remotes: The names of the remotes there are, this one's too.
    public func problem(among remotes: [String]) -> NewRemote.Problem? {
        NewRemote(name: name, url: url, pushURL: pushURL).problem(among: remotes.filter { $0 != remote.name })
    }

    /// Whether something's changed and it's ready to save. git has the last
    /// word on the name.
    public func canBeSaved(among remotes: [String]) -> Bool {
        !commands.isEmpty && !name.isEmpty && !url.isEmpty && problem(among: remotes) == nil
    }

    /// What renames it, by its arguments after `git`, or nil when it keeps its
    /// name. In a repository jj shares, jj renames it instead.
    public var renameArguments: [String]? {
        renames ? ["remote", "rename", remote.name, name] : nil
    }

    /// What sets the URLs that changed, after any rename, by their arguments
    /// after `git`. A push URL that's emptied, or made the same as the pull
    /// URL, goes, so that pushes go to the pull URL.
    public var urlCommands: [[String]] {
        var commands: [[String]] = []
        if changesURL { commands.append(["remote", "set-url", name, url]) }
        if changesPushURL {
            if !pushURL.isEmpty, pushURL != url {
                commands.append(["remote", "set-url", "--push", name, pushURL])
            } else if remote.pushURL != nil {
                commands.append(["config", "--unset-all", "remote.\(name).pushurl"])
            }
        }
        return commands
    }

    /// Everything it runs, in order, by the arguments after `git`.
    public var commands: [[String]] {
        (renameArguments.map { [$0] } ?? []) + urlCommands
    }
}

/// Making a branch push to and pull from one of the repository's remotes.
public struct UpstreamChoice: Sendable, Hashable {
    /// The branch's short name.
    public var branch: String
    public var remote: String
    /// What the branch will track on the remote, or nil when the remote hasn't
    /// got it yet, and its first push goes there and sets that up.
    public var branchOnRemote: String?
    /// Whether the branch tracks something now, which has to go when the remote
    /// hasn't got it, or a pull would still come from the old remote.
    public var hasUpstream: Bool

    /// - Parameters:
    ///   - upstream: What the branch tracks now. It keeps tracking that name on
    ///     the new remote if the remote has it, and otherwise its own.
    ///   - exists: Whether a ref exists, by its full name.
    public init(branch: String, remote: String, upstream: RefRelation.Upstream?, exists: (String) -> Bool) {
        self.branch = branch
        self.remote = remote
        branchOnRemote = [upstream?.branchOnRemote, branch].compactMap(\.self).first { exists("\(Ref.remoteBranchPrefix)\(remote)/\($0)") }
        hasUpstream = upstream != nil
    }

    /// What to run, in order, by their arguments after `git`. Nothing here talks
    /// to the remote. `branch.<name>.pushRemote` is set either way, because a
    /// repository's `remote.pushDefault` would otherwise send the pushes elsewhere.
    public var commands: [[String]] {
        let pushRemote = ["config", "branch.\(branch).pushRemote", remote]
        if let branchOnRemote {
            // The full name, because a local branch could be called `fork/x` too.
            return [["branch", "--set-upstream-to=\(Ref.remoteBranchPrefix)\(remote)/\(branchOnRemote)", branch], pushRemote]
        }
        return (hasUpstream ? [["branch", "--unset-upstream", branch]] : []) + [pushRemote]
    }
}

/// A merge, a rebase, a revert or a cherry-pick that a worktree is partway
/// through, and what undoes it.
public enum StoppedWork: Sendable, Hashable {
    case merge
    /// `branch` is the full name of the branch being rebased, when it's on one.
    case rebase(branch: String?)
    /// `commit` is the one being reverted, from `REVERT_HEAD`, unless that file
    /// doesn't hold a commit's ID.
    case revert(commit: ObjectID?)
    /// `commit` is the one being applied, from `CHERRY_PICK_HEAD`, unless that
    /// file doesn't hold a commit's ID.
    case cherryPick(commit: ObjectID?)

    public var abortArguments: [String] {
        switch self {
        case .merge: ["merge", "--abort"]
        case .rebase: ["rebase", "--abort"]
        case .revert: ["revert", "--abort"]
        case .cherryPick: ["cherry-pick", "--abort"]
        }
    }
}

/// When a repository was last fetched, and what happened the last time Roga
/// tried.
public struct FetchRecord: Sendable, Hashable {
    /// When a fetch last worked, or nil when nothing says so.
    public var lastFetched: Date?
    /// What git said when the latest fetch failed, or nil when it worked.
    public var failure: String?

    public init(lastFetched: Date? = nil, failure: String? = nil) {
        self.lastFetched = lastFetched
        self.failure = failure
    }
}
