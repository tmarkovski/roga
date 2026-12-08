import GitCore

/// A jj workspace's branches as jj relates them to remotes (decision 150).
/// jj neither reads nor writes git's upstream setting: a bookmark follows the
/// remote's copy it tracks, as in `main@origin`, and a copy it doesn't track
/// is a bookmark of its own that happens to share the name. So in a jj
/// workspace, a branch's upstream is the copy jj tracks, or none.
enum JJTracking {
    /// The full name of a remote's copy of a bookmark, as git has it, such as
    /// `refs/remotes/origin/main`.
    static func remoteBranch(_ bookmark: String, on remote: String) -> String {
        Ref.remoteBranchPrefix + remote + "/" + bookmark
    }

    /// The remote's copy that a bookmark follows: the one git's upstream
    /// setting names, while jj tracks that too, then origin's, then the first
    /// one jj tracks. Nil when jj tracks none.
    static func trackedCopy(of bookmark: JJBookmark, gitUpstream: String?) -> JJBookmark.Remote? {
        let tracked = bookmark.remotes.filter(\.isTracked)
        return tracked.first { remoteBranch(bookmark.name, on: $0.name) == gitUpstream }
            ?? tracked.first { $0.name == "origin" }
            ?? tracked.first
    }

    static func byName(_ bookmarks: [JJBookmark]) -> [String: JJBookmark] {
        Dictionary(bookmarks.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Every remote's copy that jj tracks and the remote has, by its full
    /// name, which can be more than one for a bookmark.
    static func trackedRemoteBranches(_ bookmarks: [JJBookmark]) -> Set<String> {
        var names: Set<String> = []
        for bookmark in bookmarks {
            for remote in bookmark.remotes where remote.isTracked && !remote.targets.isEmpty {
                names.insert(remoteBranch(bookmark.name, on: remote.name))
            }
        }
        return names
    }
}

extension JJState {
    /// Every remote's copy that jj tracks and the remote has, by its full
    /// name, as in `refs/remotes/origin/main` (decision 150).
    public var trackedRemoteBranches: Set<String> {
        JJTracking.trackedRemoteBranches(bookmarks)
    }
}

extension RefList {
    /// The refs with each branch's upstream set to the remote's copy its
    /// bookmark tracks in jj, or to none (decision 150). A tracked copy the
    /// remote doesn't have is still the upstream, as git's upstream setting
    /// can name a branch that's gone.
    func followingJJ(_ bookmarks: [JJBookmark]) -> RefList {
        let byName = JJTracking.byName(bookmarks)
        var list = self
        for index in list.refs.indices where list.refs[index].kind == .branch {
            let ref = list.refs[index]
            list.refs[index].upstream = byName[ref.shortName]
                .flatMap { bookmark in JJTracking.trackedCopy(of: bookmark, gitUpstream: ref.upstream) }
                .map { copy in JJTracking.remoteBranch(ref.shortName, on: copy.name) }
        }
        return list
    }
}

extension RefDetails {
    /// Compares each branch with the remote's copy its bookmark tracks in jj,
    /// using jj's own counts, as `main@origin`, or with the main branch when
    /// jj tracks none, which is how git's lists compare a branch without an
    /// upstream (decision 150). A tracked copy the remote doesn't have, as
    /// when it was deleted there, is a gone upstream.
    mutating func followJJ(_ bookmarks: [JJBookmark]) {
        let byName = JJTracking.byName(bookmarks)
        for index in branches.indices {
            var branch = branches[index]
            let name = Ref.shortName(branch.name)
            let gitUpstream = branch.upstream ?? branch.goneUpstream
            branch.upstream = nil
            branch.goneUpstream = nil
            branch.comparison = branch.main
            if let bookmark = byName[name], let copy = JJTracking.trackedCopy(of: bookmark, gitUpstream: gitUpstream) {
                let remoteBranch = JJTracking.remoteBranch(name, on: copy.name)
                if copy.targets.isEmpty {
                    branch.goneUpstream = remoteBranch
                } else {
                    branch.upstream = remoteBranch
                    branch.comparison = copy.ahead.flatMap { ahead in
                        copy.behind.map { BranchComparison(other: "\(name)@\(copy.name)", ahead: ahead, behind: $0) }
                    }
                }
            }
            branches[index] = branch
        }
        followsJJ = true
        jjTracked = JJTracking.trackedRemoteBranches(bookmarks)
    }
}
