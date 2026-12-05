import CommitGraph
import GitCore

/// What one row of the commit list shows. The short ID is always there, and
/// the rest of the text is nil until it's loaded.
public struct CommitRowContent: Hashable {
    /// A ref shown before the subject.
    public struct Badge: Hashable {
        public enum Kind: Hashable {
            /// The branch `HEAD` points to.
            case currentBranch
            /// `HEAD`, when it isn't on a branch.
            case detachedHead
            case branch
            case remoteBranch
            case tag
            /// Not a ref, but what the panels say this commit is to what they
            /// show, such as a branch's merge base (decision 56).
            case mark

            /// Whether this is where `HEAD` is.
            var isCurrent: Bool {
                self == .currentBranch || self == .detachedHead
            }
        }

        public var title: String
        public var kind: Kind
        /// The full name of the ref, which `HEAD` doesn't have when it isn't on
        /// a branch.
        public var refName: String?
        /// The full name of the remote branch that this badge stands for too,
        /// because the branch tracks it and both are on this commit.
        public var upstream: String?
        /// The full names of other remotes' branches that this badge stands for
        /// too, because they have the branch's name and are on this commit.
        public var otherRemoteBranches: [String]
        /// The full name of the remote's branch that a local branch tracks,
        /// wherever it is, as long as it exists. Its remote gives the badge its
        /// color (decision 134). Nil for a branch with no upstream, or whose
        /// upstream is gone or is a branch here.
        public var tracks: String?
        /// Whether a branch here tracks this remote's branch, which fills its
        /// cloud. A remote's branch that nothing tracks has an outlined one.
        public var isTracked: Bool
        /// The colors it takes from the remotes, which `colored(by:)` gives it
        /// as the row shows, since that's what knows the remotes' order.
        public var colors = Colors()

        /// What a badge takes from the remotes (decision 134).
        public struct Colors: Hashable {
            /// The slot in `RemoteOrder` of the remote whose color the badge
            /// takes: a local branch's upstream's, or a remote branch's own. Nil
            /// for no remote, which is gray.
            public var slot: Int?
            /// The slot of each cloud's remote, the upstream's first.
            public var clouds: [Int?] = []
            /// Whether a remote's branch names its remote after its own name, as
            /// in `tm/fix | origin`. It does only when its color can't say which
            /// remote it's on, because another remote has the same one.
            public var namesRemote = true

            public init(slot: Int? = nil, clouds: [Int?] = [], namesRemote: Bool = true) {
                self.slot = slot
                self.clouds = clouds
                self.namesRemote = namesRemote
            }
        }

        public init(
            title: String,
            kind: Kind,
            refName: String? = nil,
            upstream: String? = nil,
            otherRemoteBranches: [String] = [],
            tracks: String? = nil,
            isTracked: Bool = false
        ) {
            self.title = title
            self.kind = kind
            self.refName = refName
            self.upstream = upstream
            self.otherRemoteBranches = otherRemoteBranches
            self.tracks = tracks
            self.isTracked = isTracked
        }

        /// The same badge in the colors of its remotes, in the order they take
        /// colors in. A local branch takes its upstream's remote's color, even
        /// when its upstream is on another commit, and a remote's branch its own
        /// remote's, which its cloud says rather than its name.
        public func colored(by order: RemoteOrder) -> Badge {
            var badge = self
            let slot: Int? = switch kind {
            case .currentBranch, .branch: tracks.flatMap(order.slot(ofRemoteBranch:))
            case .remoteBranch: refName.flatMap(order.slot(ofRemoteBranch:))
            case .detachedHead, .tag, .mark: nil
            }
            let namesRemote = kind == .remoteBranch && slot.map { order.sharesColor($0, among: GitColors.remoteColorCount) } ?? true
            badge.colors = Colors(slot: slot, clouds: cloudRefs.map(order.slot(ofRemoteBranch:)), namesRemote: namesRemote)
            return badge
        }

        /// The full names of the remote branches its clouds stand for: a local
        /// branch's upstream and the other remotes' branches of its name, while
        /// they're on this commit, or a remote's branch itself.
        private var cloudRefs: [String] {
            if kind == .remoteBranch { return refName.map { [$0] } ?? [] }
            guard let upstream else { return [] }
            return [upstream] + otherRemoteBranches
        }

        /// How many clouds the badge has, which is one for each remote it stands
        /// for.
        var cloudCount: Int {
            cloudRefs.count
        }

        /// Whether a cloud is filled. A local branch's first cloud is its
        /// upstream, which it tracks, and the rest are other remotes' branches
        /// of its name, which it doesn't. A remote's branch's one cloud is
        /// filled when a branch here tracks it.
        func isCloudFilled(_ index: Int) -> Bool {
            kind == .remoteBranch ? isTracked : index == 0
        }

        /// The slot of a cloud's remote, or nil while the badge hasn't been
        /// colored, which draws it gray.
        func cloudSlot(_ index: Int) -> Int? {
            colors.clouds.indices.contains(index) ? colors.clouds[index] : nil
        }

        /// Whether double-clicking the badge checks out its branch. There's
        /// nothing to do for the current branch, and a tag isn't a branch.
        public var canCheckOut: Bool {
            switch kind {
            case .branch, .remoteBranch: true
            case .currentBranch, .detachedHead, .tag, .mark: false
            }
        }

        /// Whether the row's menu can act on the badge, which is every branch.
        var isBranch: Bool {
            switch kind {
            case .currentBranch, .branch, .remoteBranch: true
            case .detachedHead, .tag, .mark: false
            }
        }

        /// A remote's branch shows its own name, so that it reads like the local
        /// branch of that name, and its cloud in its remote's color says which
        /// remote it's on (decision 134). Its remote's name follows, as in
        /// `tm/fix | origin`, only when another remote has the same color. A
        /// remote whose name has a slash in it is cut at the slash, which only
        /// changes what's drawn: the tooltip and the menu have the whole name.
        var nameAndRemote: (name: String, remote: String?) {
            guard kind == .remoteBranch, let slash = title.firstIndex(of: "/") else { return (title, nil) }
            let name = String(title[title.index(after: slash)...])
            return (name, colors.namesRemote ? String(title[..<slash]) : nil)
        }

        /// What the badge's tooltip says, and VoiceOver reads. A remote's
        /// branch says its whole name, which names its remote, since its badge
        /// shows that only as a color.
        var spokenTitle: String {
            var parts = [title]
            switch kind {
            case .currentBranch: parts.append("current branch")
            case .detachedHead: parts.append("on no branch")
            case .remoteBranch: parts.append(isTracked ? "tracked by a branch here" : "not tracked here")
            case .branch, .tag, .mark: break
            }
            if let upstream {
                let names = ([upstream] + otherRemoteBranches).map(Ref.shortName)
                let list = names.dropLast().joined(separator: ", ")
                parts.append("in sync with " + (list.isEmpty ? names[0] : "\(list) and \(names[names.count - 1])"))
            }
            return parts.joined(separator: ", ")
        }
    }

    public var shortID: String
    public var badges: [Badge]
    public var subject: String?
    /// What follows the subject in the commit's message, on one line.
    public var body: String?
    public var author: String?
    public var date: String?
    /// Whether the commit carries a signature, good or not, which a small
    /// shield after the short ID says (decision 104).
    public var isSigned: Bool
    /// The graph's lines in this row.
    public var lanes: LaneLayout.Row?
    /// Whether the row stands for a worktree's uncommitted changes rather than
    /// a commit, which its hollow dot shows.
    public var isWorkingTree: Bool
    /// Whether the subject says something's wrong, as it does for a worktree
    /// that has conflicts.
    public var isWarning: Bool
    /// Whether the row is tinted, because a count in the title row would move
    /// the commit.
    public var isPreviewed: Bool
    /// Whether the row is faded, because the checked-out branch is missing the
    /// commit, which a pull would bring in. Its text and dot are faded, and its
    /// lines say so for themselves.
    public var isFaded: Bool
    /// Whether the row is lit in its lane's color, because the pointer is over
    /// something of the commit's elsewhere, such as a block of its lines in a
    /// blame, as pointing at a branch lights its tab (decision 119).
    public var isLit: Bool

    public init(
        shortID: String,
        badges: [Badge] = [],
        subject: String? = nil,
        body: String? = nil,
        author: String? = nil,
        date: String? = nil,
        isSigned: Bool = false,
        lanes: LaneLayout.Row? = nil,
        isWorkingTree: Bool = false,
        isWarning: Bool = false,
        isPreviewed: Bool = false,
        isFaded: Bool = false,
        isLit: Bool = false
    ) {
        self.shortID = shortID
        self.badges = badges
        self.subject = subject
        self.body = body
        self.author = author
        self.date = date
        self.isSigned = isSigned
        self.lanes = lanes
        self.isWorkingTree = isWorkingTree
        self.isWarning = isWarning
        self.isPreviewed = isPreviewed
        self.isFaded = isFaded
        self.isLit = isLit
    }

    /// Whether the worktree's `HEAD` is on this commit, which a ring around the
    /// dot and bold text show.
    var isCurrent: Bool {
        badges.contains { $0.kind.isCurrent }
    }

    /// The slot of the remote whose color the ring around the dot takes, which
    /// is the color of the branch checked out here: its upstream's remote's, or
    /// gray (decision 134).
    var currentSlot: Int? {
        badges.first { $0.kind.isCurrent }?.colors.slot
    }

    /// The full name of every branch that points to the commit, for the dialog that
    /// the row's menu opens: local ones first, then remote ones from A to Z. That
    /// includes those that share a badge, which stand for a branch each here.
    public var branches: [String] {
        let branches = badges.filter(\.isBranch)
        let local = branches.filter { $0.kind != .remoteBranch }
        let remote = branches.filter { $0.kind == .remoteBranch }.compactMap(\.refName)
            + local.flatMap { [$0.upstream].compactMap(\.self) + $0.otherRemoteBranches }
        return local.compactMap(\.refName) + remote.sorted()
    }

    /// Whether the row's menu has anything to offer. git won't delete the current
    /// branch, so a commit with nothing else has nothing to choose from. Only the
    /// dialog can tell about a branch that another worktree has checked out.
    public var hasBranchThatCanGo: Bool {
        let current = badges.first { $0.kind == .currentBranch }?.refName
        return branches.contains { $0 != current }
    }

    /// What VoiceOver reads for the row. The body comes last, so that it's easy
    /// to move on from.
    var spokenText: String {
        var parts: [String] = []
        if let subject { parts.append(subject) }
        parts += badges.map(\.spokenTitle)
        if let author { parts.append(author) }
        if let date { parts.append(date) }
        if !shortID.isEmpty { parts.append(shortID) }
        if isSigned { parts.append("signed") }
        if let body, !body.isEmpty { parts.append(body) }
        return parts.joined(separator: ", ")
    }
}
