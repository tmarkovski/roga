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
            /// The jj workspace this worktree is, as `name@`, on the row for its
            /// uncommitted changes, which are its working copy (decision 141).
            case currentWorkspace
            /// Another jj workspace, as `name@`, on its working copy's row, or on
            /// its parent's when the working copy says and changes nothing.
            case workspace

            /// Whether this is where `HEAD` is, or in a jj workspace, where the
            /// working copy is.
            var isCurrent: Bool {
                self == .currentBranch || self == .detachedHead || self == .currentWorkspace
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
        /// too, because they have its name and are on this commit: for a
        /// branch, those besides its upstream, wherever that is, and for a
        /// remote's branch, the other remotes' branches of its name, when no
        /// branch here has it (decision 135).
        public var otherRemoteBranches: [String]
        /// The full name of the remote's branch that a local branch tracks,
        /// wherever it is, as long as it exists. Its remote gives the badge its
        /// color (decision 134). Nil for a branch with no upstream, or whose
        /// upstream is gone or is a branch here.
        public var tracks: String?
        /// Which of a remote's branches the badge stands for a branch here
        /// tracks, which fills their clouds. A remote's branch that nothing
        /// tracks has an outlined one. In a jj workspace, a bookmark's badge
        /// can stand for copies it tracks on other remotes besides its
        /// upstream, which are here too (decision 150).
        public var tracked: Set<String>
        /// The colors it takes from the remotes, which `colored(by:)` gives it
        /// as the row shows, since that's what knows the remotes' order.
        public var colors = Colors()
        /// What jj says of the bookmark the badge stands for, when it's more
        /// than where it points (decision 142).
        public var jjBookmark: JJBookmarkMark?
        /// Whether the badge is in a jj workspace, where its tooltip names a
        /// remote's bookmark as `name@remote` and says bookmark for branch
        /// (decision 143).
        public var isJJ = false

        /// A bookmark jj has in a state git's branches can't be in.
        public enum JJBookmarkMark: Hashable {
            /// Moved here and elsewhere at once, so it's on more than one
            /// change, as `foo??` in `jj log`. The badge's title has the `??`,
            /// and it's red.
            case conflicted
            /// A remote's copy of a bookmark deleted here, which jj deletes
            /// on the remote at a push, as `foo (deleted)` in `jj bookmark
            /// list`. Its name is struck through.
            case deletedHere
        }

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
            tracked: Set<String> = [],
            jjBookmark: JJBookmarkMark? = nil,
            isJJ: Bool = false
        ) {
            self.title = title
            self.kind = kind
            self.refName = refName
            self.upstream = upstream
            self.otherRemoteBranches = otherRemoteBranches
            self.tracks = tracks
            self.tracked = tracked
            self.jjBookmark = jjBookmark
            self.isJJ = isJJ
        }

        /// The same badge in the colors of its remotes, in the order they take
        /// colors in. A local branch takes its upstream's remote's color, even
        /// when its upstream is on another commit, and a remote's branch its own
        /// remote's, which its cloud says rather than its name. A badge for
        /// more than one remote's branch stands for the first of them in that
        /// order, which it's named for and which checking it out goes to.
        public func colored(by order: RemoteOrder) -> Badge {
            var badge = self
            func inOrder(_ names: [String]) -> [String] {
                names.sorted { (order.slot(ofRemoteBranch: $0) ?? .max, $0) < (order.slot(ofRemoteBranch: $1) ?? .max, $1) }
            }
            if kind == .remoteBranch, let refName, !otherRemoteBranches.isEmpty {
                let copies = inOrder([refName] + otherRemoteBranches)
                badge.refName = copies[0]
                badge.title = Ref.shortName(copies[0])
                badge.otherRemoteBranches = Array(copies.dropFirst())
            } else {
                badge.otherRemoteBranches = inOrder(otherRemoteBranches)
            }
            let slot: Int? = switch kind {
            case .currentBranch, .branch: tracks.flatMap(order.slot(ofRemoteBranch:))
            case .remoteBranch: badge.refName.flatMap(order.slot(ofRemoteBranch:))
            case .detachedHead, .tag, .mark, .currentWorkspace, .workspace: nil
            }
            // With more than one cloud, the badge says what its clouds do, as
            // a branch's does.
            let namesRemote = kind == .remoteBranch && otherRemoteBranches.isEmpty
                && slot.map { order.sharesColor($0, among: GitColors.remoteColorCount) } ?? true
            badge.colors = Colors(slot: slot, clouds: badge.cloudRefs.map(order.slot(ofRemoteBranch:)), namesRemote: namesRemote)
            return badge
        }

        /// The full names of the remote branches its clouds stand for: a local
        /// branch's upstream and the other remotes' branches of its name, those
        /// of them on this commit, or a remote's branch itself and the other
        /// remotes' branches of its name.
        public var cloudRefs: [String] {
            if kind == .remoteBranch { return refName.map { [$0] + otherRemoteBranches } ?? [] }
            return [upstream].compactMap(\.self) + otherRemoteBranches
        }

        /// How many clouds the badge has, which is one for each remote it stands
        /// for.
        var cloudCount: Int {
            cloudRefs.count
        }

        /// Whether a cloud is filled. A local branch's first cloud is its
        /// upstream, which it tracks, while that's on this commit, and the rest
        /// are other remotes' branches of its name, which it doesn't, except a
        /// jj bookmark's other tracked copies. A remote's branch's cloud is
        /// filled when a branch here tracks it.
        func isCloudFilled(_ index: Int) -> Bool {
            let refs = cloudRefs
            let isTracked = refs.indices.contains(index) && tracked.contains(refs[index])
            guard kind == .remoteBranch else { return index == 0 && upstream != nil || isTracked }
            return isTracked
        }

        /// The slot of a cloud's remote, or nil while the badge hasn't been
        /// colored, which draws it gray.
        func cloudSlot(_ index: Int) -> Int? {
            colors.clouds.indices.contains(index) ? colors.clouds[index] : nil
        }

        /// Whether double-clicking the badge checks out its branch. There's
        /// nothing to do for the current branch, a tag isn't a branch, and a
        /// conflicted bookmark is on more than one change.
        public var canCheckOut: Bool {
            guard jjBookmark != .conflicted else { return false }
            return switch kind {
            case .branch, .remoteBranch: true
            case .currentBranch, .detachedHead, .tag, .mark, .currentWorkspace, .workspace: false
            }
        }

        /// Whether the row's menu can act on the badge, which is every branch.
        var isBranch: Bool {
            switch kind {
            case .currentBranch, .branch, .remoteBranch: true
            case .detachedHead, .tag, .mark, .currentWorkspace, .workspace: false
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
        /// shows that only as a color. A badge for more than one remote's
        /// branch names each, the tracked ones first. A bookmark jj has in a
        /// state of its own says so instead (decision 142).
        var spokenTitle: String {
            switch jjBookmark {
            case .conflicted:
                return String(title.dropLast(2)) + ", conflicted: jj has it on more than one change"
            case .deletedHere:
                return Self.listed(cloudRefs.map(Ref.jjName)) + ", deleted here, so jj git push --deleted deletes it there"
            case nil:
                break
            }
            let isJJ = isJJ
            let name = { (ref: String) in isJJ ? Ref.jjName(ref) : Ref.shortName(ref) }
            if kind == .remoteBranch, !cloudRefs.isEmpty {
                let refs = cloudRefs
                let tracked = refs.filter(self.tracked.contains).map(name)
                let untracked = refs.filter { !self.tracked.contains($0) }.map(name)
                let here = isJJ ? (one: "a bookmark", many: "bookmarks") : (one: "a branch", many: "branches")
                var parts: [String] = []
                if !tracked.isEmpty { parts.append(Self.listed(tracked) + (tracked.count == 1 ? ", tracked by \(here.one) here" : ", tracked by \(here.many) here")) }
                if !untracked.isEmpty { parts.append(Self.listed(untracked) + ", not tracked here") }
                return parts.joined(separator: ", and ")
            }
            var parts = [title]
            switch kind {
            case .currentBranch: parts.append("current branch")
            case .detachedHead: parts.append("on no branch")
            case .remoteBranch: parts.append("not tracked here")
            case .currentWorkspace: parts.append("this jj workspace")
            case .workspace: parts.append("jj workspace")
            case .branch, .tag, .mark: break
            }
            if !cloudRefs.isEmpty {
                parts.append("in sync with " + Self.listed(cloudRefs.map(name)))
            }
            return parts.joined(separator: ", ")
        }

        /// Names in a list, as in "a, b and c".
        private static func listed(_ names: [String]) -> String {
            guard let last = names.last, names.count > 1 else { return names.first ?? "" }
            return names.dropLast().joined(separator: ", ") + " and " + last
        }
    }

    public var shortID: String
    /// How many of the short ID's first letters are drawn darker and heavier,
    /// for a jj change ID whose first few letters are enough to name it
    /// (decision 141).
    public var shortIDStress: Int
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
    /// Whether the row is a jj change jj won't rewrite, which a diamond in
    /// place of its dot says, as `jj log` draws ◆ (decision 159).
    public var isImmutable: Bool
    /// How the row shows that jj recorded the commit as a conflicted change,
    /// or nil when it didn't (decisions 141 and 145).
    public var conflict: ConflictMark?
    /// The red line in the margin that joins the rows of a conflict stack, or
    /// nil for a row outside one (decision 145).
    public var stackLine: StackLine?
    /// Whether the subject is Roga's words for a jj change with no
    /// description, as `jj log` says (no description set), drawn in gray
    /// since they aren't the change's own (decision 142).
    public var isUndescribed: Bool

    public init(
        shortID: String,
        shortIDStress: Int = 0,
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
        isLit: Bool = false,
        isImmutable: Bool = false,
        conflict: ConflictMark? = nil,
        stackLine: StackLine? = nil,
        isUndescribed: Bool = false
    ) {
        self.shortID = shortID
        self.shortIDStress = shortIDStress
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
        self.isImmutable = isImmutable
        self.conflict = conflict
        self.stackLine = stackLine
        self.isUndescribed = isUndescribed
    }

    /// Whether jj recorded the commit as a conflicted change.
    public var isConflicted: Bool { conflict != nil }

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
            + local.compactMap(\.upstream) + branches.flatMap(\.otherRemoteBranches)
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
        switch conflict {
        case .conflicted: parts.append("conflict")
        case .start: parts.append("conflict starts here")
        case .carried(let from, _): parts.append("conflict from \(from)")
        case nil: break
        }
        parts += badges.map(\.spokenTitle)
        if let author { parts.append(author) }
        if let date { parts.append(date) }
        if !shortID.isEmpty { parts.append(shortID) }
        if isSigned { parts.append("signed") }
        if isImmutable { parts.append("immutable") }
        if let body, !body.isEmpty { parts.append(body) }
        return parts.joined(separator: ", ")
    }
}
