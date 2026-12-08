import Foundation
import GitCore

/// A branch's row in the refs panel, which stands for the branch here and for
/// each remote's copy of it, or for a branch that only remotes have
/// (decision 135). A copy shows as a cloud after the branch's counts, in its
/// remote's color.
struct BranchLine: ListedBranch, Hashable {
    /// The branch here, or nil for a branch only on remotes.
    var local: BranchDetails?
    /// The remotes' copies the row stands for: the upstream first, or the
    /// upstream that's gone, then the other remotes' branches of the same name
    /// that nothing here tracks, in the order remotes take their colors. A
    /// branch only on remotes has one at least, and they're all untracked.
    var copies: [RemoteCopy]

    /// The branch's full name, or for a branch only on remotes, its first
    /// copy's, which is the one clicking the row selects.
    var name: String { local?.name ?? copies[0].name }
    /// Its name without `refs/heads/` or the remote, as in `tm/fix-login`,
    /// whose parts before a slash are its folders.
    var shortName: String { local?.shortName ?? copies[0].shortName }
    /// When the branch here last changed, or the latest of its copies.
    var date: Int64? { local?.date ?? copies.compactMap(\.branch?.date).max() }
    /// The commit clicking the row selects.
    var tip: ObjectID? { local?.tip ?? copies.first?.branch?.tip }
    /// The name of the upstream on its remote, when it isn't the branch's own,
    /// as in `tm/fix-login` for a `fix-login` that tracks
    /// `origin/tm/fix-login`, which shows after its clouds.
    var upstreamName: String? {
        guard let local, let upstream = copies.first(where: { $0.kind == .upstream }), upstream.shortName != local.shortName else { return nil }
        return upstream.shortName
    }

    /// Whether a branch only on remotes is merged into the main branch on
    /// every remote that has it.
    var isMerged: Bool {
        local?.isMerged ?? copies.allSatisfy { $0.branch?.isMerged ?? false }
    }

    /// Whether the text matches the branch's name, or a copy's name with its
    /// remote, so that `origin/` finds every branch that origin has, ignoring
    /// case.
    func matches(_ filter: String) -> Bool {
        func has(_ text: String) -> Bool { text.range(of: filter, options: .caseInsensitive) != nil }
        return has(shortName) || copies.contains { has($0.remote + "/" + $0.shortName) }
    }

    /// The branches here, each with its remotes' copies, and then the branches
    /// that only remotes have, each with all of its copies. A remote's branch
    /// goes with the branches that track it. One that nothing tracks goes with
    /// the branch here of the same name, and without one, it's only on
    /// remotes, along with the other remotes' branches of that name. In a jj
    /// workspace, one that nothing tracks is only on remotes either way,
    /// since jj lists it as a bookmark of its own (decision 150).
    ///
    /// - Parameter details: The lists, in the order the panel wants the
    ///   branches here.
    /// - Returns: The rows in that order, and the rows of the branches only on
    ///   remotes in no order, since their folders sort them.
    static func lines(of details: RefDetails) -> (local: [BranchLine], onlyOnRemotes: [BranchLine]) {
        let order = RemoteOrder(details.remotes.map(\.name))
        let tracked = Set(details.branches.compactMap(\.upstream))
        var upstreams: [String: RemoteCopy] = [:]
        var untracked: [String: [RemoteCopy]] = [:]
        for remote in details.remotes {
            for branch in remote.branches {
                if tracked.contains(branch.name) {
                    upstreams[branch.name] = RemoteCopy(kind: .upstream, remote: remote.name, name: branch.name, branch: branch)
                } else {
                    untracked[branch.shortName, default: []].append(RemoteCopy(kind: .untracked, remote: remote.name, name: branch.name, branch: branch))
                }
            }
        }
        for name in untracked.keys {
            untracked[name]?.sort { (order.slot(of: $0.remote) ?? .max, $0.remote) < (order.slot(of: $1.remote) ?? .max, $1.remote) }
        }
        let local = details.branches.map { branch in
            var copies: [RemoteCopy] = []
            if let upstream = branch.upstream.flatMap({ upstreams[$0] }) {
                copies.append(upstream)
            } else if let gone = branch.goneUpstream {
                let remote = order.remote(ofRemoteBranch: gone)
                    ?? RemoteDetails.remoteName(of: Ref.shortName(gone), amongLongestFirst: [])
                copies.append(RemoteCopy(kind: .gone, remote: remote, name: gone, branch: nil))
            }
            if !details.followsJJ {
                copies += untracked.removeValue(forKey: branch.shortName) ?? []
            } else if let same = untracked[branch.shortName] {
                // jj can track a bookmark's copies on more than one remote.
                let alsoTracked = same.filter { details.jjTracked.contains($0.name) }
                copies += alsoTracked.map { RemoteCopy(kind: .alsoTracked, remote: $0.remote, name: $0.name, branch: $0.branch) }
                let rest = same.filter { !details.jjTracked.contains($0.name) }
                untracked[branch.shortName] = rest.isEmpty ? nil : rest
            }
            return BranchLine(local: branch, copies: copies)
        }
        let onlyOnRemotes = untracked.values.map { BranchLine(local: nil, copies: $0) }
        return (local, onlyOnRemotes)
    }

    /// The tooltip of a branch only on remotes, after its name: which remotes
    /// have it, whether it's merged, and when it last changed. In a jj
    /// workspace, a bookmark here can have its name without tracking it
    /// (decision 150), so it isn't "only" on them.
    func detailsOnlyOnRemotes(isJJ: Bool = false, now: Date = Date()) -> [String] {
        let remotes = Self.listed(copies.map(\.remote))
        var lines = [isJJ ? "On \(remotes), and no bookmark here tracks it" : "Only on \(remotes), and no branch here tracks it"]
        if isMerged, let main = copies.first?.branch?.main {
            lines.append("Merged into \(main.other)")
        }
        if let date { lines.append("Last commit " + RefDates.relative(date, now: now)) }
        return lines
    }

    /// What the tooltip of a branch here says about the copies it doesn't
    /// track, after what `BranchDetails.details(isCurrent:now:)` says.
    var untrackedCopiesDetails: [String] {
        copies.filter { $0.kind == .untracked }.map { "\($0.remote) has a branch of this name too, which it doesn't track" }
    }

    /// Names in a sentence, as in `origin`, `origin and upstream`, or
    /// `origin, upstream and fork`.
    static func listed(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        guard names.count > 1 else { return last }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}

/// A remote's copy of a branch, which its row in the refs panel stands for
/// with a cloud in the remote's color (decision 135).
struct RemoteCopy: Hashable {
    enum Kind: Hashable {
        /// The branch here tracks it. Its cloud is filled.
        case upstream
        /// In a jj workspace, the bookmark here tracks this copy as well as
        /// its upstream, on another remote, and counts only against the
        /// upstream (decision 150). Its cloud is filled.
        case alsoTracked
        /// The branch here tracked it, and the remote doesn't have it any
        /// more. Its cloud is dashed.
        case gone
        /// Nothing here tracks it. Its cloud is outlined.
        case untracked
    }

    let kind: Kind
    /// The remote it's on.
    let remote: String
    /// Its full name, as in `refs/remotes/origin/main`.
    let name: String
    /// The remote's branch, or nil for an upstream that's gone.
    let branch: RemoteBranchDetails?

    /// Its name on its remote, as in `main`.
    var shortName: String {
        branch?.shortName ?? String(Ref.shortName(name).dropFirst(remote.count + 1))
    }

    /// Its cloud's tooltip, after its name with its remote: whether the branch
    /// here tracks it and how far apart they are, or that nothing does, and
    /// when it last changed.
    ///
    /// - Parameters:
    ///   - local: The branch here that the row is for, if any.
    ///   - isJJ: Whether it's a jj workspace, where jj still tracks a copy
    ///     the remote doesn't have, which may be gone or not pushed yet
    ///     (decision 150).
    func details(of local: BranchDetails?, isJJ: Bool = false, now: Date = Date()) -> [String] {
        let here = local?.shortName ?? ""
        var lines: [String] = []
        switch kind {
        case .upstream:
            let apart = local?.comparison.map { comparison in
                switch (comparison.ahead, comparison.behind) {
                case (0, 0): ", and is in step with it"
                case (_, 0): ", and is \(comparison.ahead.formatted()) ahead of it"
                case (0, _): ", and is \(comparison.behind.formatted()) behind it"
                default: ", and is \(comparison.ahead.formatted()) ahead and \(comparison.behind.formatted()) behind it"
                }
            } ?? ""
            lines.append("\(here) tracks it" + apart)
        case .alsoTracked:
            lines.append("\(here) tracks it too")
        case .gone:
            lines.append(isJJ ? "\(here) tracks it, and \(remote) doesn't have it" : "\(here) tracked it, and it's gone from \(remote)")
        case .untracked:
            lines.append(isJJ ? "No bookmark here tracks it" : "No branch here tracks it")
            if let branch, branch.isMerged, let main = branch.main { lines.append("Merged into \(main.other)") }
        }
        if let date = branch?.date { lines.append("Last commit " + RefDates.relative(date, now: now)) }
        return lines
    }
}
