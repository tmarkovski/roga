import Foundation
import GitCore
import GitRunner

/// How far deleting several branches got.
public struct DeletedBranches: Sendable {
    /// The branches that are gone, in the order they were asked about.
    public var deleted: [BranchDeletion]
    /// The ones that are left, in the same order: what git or a remote refused, the
    /// ones in `copiesLeft` and `moved`, and everything after a branch here that git
    /// refused, which nothing tried.
    public var left: [BranchDeletion]
    /// The ones that are gone from their remote, but whose copies here git couldn't
    /// delete.
    public var copiesLeft: [BranchDeletion]
    /// The ones on another commit than the one someone was asked about.
    public var moved: [BranchDeletion]
    /// Whether a fetch has yet to bring in what any of those moved to.
    public var needsFetch: Bool
    /// The ones that are only left because someone cancelled what git asked: the ones
    /// that it asked about, and everything on the remotes after that one.
    public var cancelled: [BranchDeletion]
    /// What git said about the first one it or a remote refused, or else that some
    /// have moved. It's nil when none are left, other than ones nobody tried to delete
    /// after someone cancelled.
    public var error: (any Error)?
    /// Whether anything is different now, or nil when a remote hasn't said. It can be
    /// true with none deleted, when a remote pushes to two URLs and only one of them
    /// let a branch go.
    public var changedSomething: Bool?

    /// What's left because git or a remote refused it, or nothing tried it.
    public var refused: [BranchDeletion] {
        let others = Set((copiesLeft + moved).map(\.ref))
        return left.filter { !others.contains($0.ref) }
    }
}

/// Deleting several branches together (decision 209). The ones here go one at a
/// time, and then each remote's go in one push, since every push has to connect
/// to the remote again.
extension BranchDeletion {
    /// What deleting some branches runs, each by its arguments after `git`, in the
    /// order it runs them. Remotes go last, because they're shared.
    public static func commands(deleting deletions: [BranchDeletion]) -> [[String]] {
        let (here, remotes) = grouped(deletions)
        return here.map(\.arguments) + remotes.map { push(deleting: $0.branches, from: $0.name) }
    }

    /// The branches that are deleted here, then the ones on each remote, by the
    /// order in which each remote first comes up.
    static func grouped(_ deletions: [BranchDeletion]) -> (here: [BranchDeletion], remotes: [(name: String, branches: [BranchDeletion])]) {
        var here: [BranchDeletion] = []
        var remotes: [(name: String, branches: [BranchDeletion])] = []
        for deletion in deletions {
            guard case .remote(let remote, _) = deletion.place else {
                here.append(deletion)
                continue
            }
            if let index = remotes.firstIndex(where: { $0.name == remote }) {
                remotes[index].branches.append(deletion)
            } else {
                remotes.append((remote, [deletion]))
            }
        }
        return (here, remotes)
    }

    /// The push that deletes branches from a remote, each only while it's still on
    /// the commit it was on here when someone was asked. Without that, it would take
    /// commits that were pushed since the last fetch, which nobody was told about.
    static func push(deleting deletions: [BranchDeletion], from remote: String) -> [String] {
        let branches = deletions.map(\.nameOnRemote)
        let leases = zip(branches, deletions).map { "--force-with-lease=\($0):\($1.tip.hex)" }
        return ["push", "--delete"] + leases + [remote] + branches
    }

    /// The full name a remote has the branch under, as in `refs/heads/fix-login`,
    /// which keeps a tag of the same name out of it.
    private var nameOnRemote: String {
        guard case .remote(_, let branch) = place else { return ref }
        return Ref.branchPrefix + branch
    }

    /// Deletes branches. The ones here go first, and git refusing one stops everything
    /// after it, before anyone else sees a change. Every remote then gets its push,
    /// whatever another one said, until someone cancels what git asks.
    ///
    /// - Parameters:
    ///   - timeToAnswer: How long a remote has to say which branches it has, when that
    ///     doesn't wait for someone to answer git.
    ///   - wasCancelled: Whether someone has cancelled a question that git asked.
    static func run(
        _ deletions: [BranchDeletion],
        in worktree: String,
        git: Git,
        timeToAnswer: Duration = .seconds(10),
        wasCancelled: @escaping @Sendable () async -> Bool = { false }
    ) async -> DeletedBranches {
        let (here, remotes) = grouped(deletions)
        var run = Run(worktree: worktree, git: git, timeToAnswer: timeToAnswer, wasCancelled: wasCancelled)
        for deletion in here where run.refusal == nil {
            await run.delete(deletion)
        }
        if run.refusal == nil {
            for remote in remotes {
                await run.delete(remote.branches, from: remote.name)
            }
        }
        return run.result(of: deletions)
    }

    /// Some deletions that are running, and what has come of them so far, with the
    /// branches by their full names.
    private struct Run {
        let worktree: String
        let git: Git
        let timeToAnswer: Duration
        let wasCancelled: @Sendable () async -> Bool

        private var gone: Set<String> = []
        /// The ones that are gone from their remote, but whose copies are still here.
        private var copiesLeft: Set<String> = []
        /// The ones on another commit than the one someone was asked about.
        private var moved: Set<String> = []
        /// Whether a fetch has yet to bring in what any of those moved to.
        private var needsFetch = false
        /// The ones that are only left because someone cancelled what git asked.
        private var cancelled: Set<String> = []
        /// What git said about the first one it or a remote refused.
        private(set) var refusal: (any Error)?
        /// Whether something is different, whatever has come of the branches.
        private var changedSomething = false
        /// Whether a remote may have deleted a branch without anything saying so.
        private var isUnsure = false

        init(worktree: String, git: Git, timeToAnswer: Duration, wasCancelled: @escaping @Sendable () async -> Bool) {
            self.worktree = worktree
            self.git = git
            self.timeToAnswer = timeToAnswer
            self.wasCancelled = wasCancelled
        }

        func result(of deletions: [BranchDeletion]) -> DeletedBranches {
            func among(_ names: Set<String>) -> [BranchDeletion] { deletions.filter { names.contains($0.ref) } }
            let left = deletions.filter { !gone.contains($0.ref) }
            let moved = among(moved)
            return DeletedBranches(
                deleted: among(gone),
                left: left,
                copiesLeft: among(copiesLeft),
                moved: moved,
                needsFetch: needsFetch,
                cancelled: among(cancelled),
                error: refusal ?? (moved.isEmpty ? nil : RepositoryError.moved(moved.map(\.ref), needsFetch: needsFetch)),
                changedSomething: changedSomething || !gone.isEmpty ? true : isUnsure ? nil : false
            )
        }

        private mutating func refuse(_ error: any Error) {
            if refusal == nil { refusal = error }
        }

        /// Deletes a branch here.
        mutating func delete(_ deletion: BranchDeletion) async {
            do {
                _ = try await git.run(RemoteCommands.asked(deletion.arguments, in: worktree))
                gone.insert(deletion.ref)
            } catch {
                refuse(error)
            }
        }

        /// Deletes branches from one remote, and this repository's copies of them.
        mutating func delete(_ deletions: [BranchDeletion], from remote: String) async {
            // Cancelling a question is the only way to stop, so it's meant for this too.
            guard await !wasCancelled() else { return cancelled.formUnion(deletions.map(\.ref)) }
            let before: [String: ObjectID]
            do {
                before = try await copies(of: deletions)
            } catch {
                return refuse(error)
            }
            // A fetch can bring commits in while a dialog is open. Nobody was told about
            // those, and git would delete the copy that has them along with the branch.
            moved.formUnion(deletions.filter { before[$0.ref, default: $0.tip] != $0.tip }.map(\.ref))
            let asked = deletions.filter { !moved.contains($0.ref) }
            guard !asked.isEmpty else { return }

            var command = RemoteCommands.asked(push(deleting: asked, from: remote), in: worktree)
            // With these in someone's settings, git would push tags that nobody has
            // pushed yet, or only submodules.
            command.configuration["push.followTags"] = "false"
            command.configuration["push.recurseSubmodules"] = "no"
            // What git prints says which branches were refused.
            command.configuration["color.transport"] = "false"
            var failure: (any Error)?
            do {
                _ = try await git.run(command)
                changedSomething = true
            } catch {
                failure = error
            }

            // git deletes its copy of a branch once the remote says that the branch is
            // deleted, unless something has the copy locked.
            let after = (try? await copies(of: asked)) ?? before
            var goneThere = asked
            if let failure {
                let dropped = asked.map(\.ref).filter { before[$0] != nil && after[$0] == nil }
                goneThere = await sortOut(asked, on: remote, dropped: Set(dropped), after: failure)
            }
            let left = await deleteCopies(of: goneThere.filter { after[$0.ref] != nil })
            copiesLeft.formUnion(left)
            gone.formUnion(goneThere.map(\.ref).filter { !left.contains($0) })
        }

        /// Finds out what came of each branch in a push that failed. Some can be gone:
        /// a remote answers for each one, and it can delete them all without its answer
        /// getting here. Some can have been gone already, since Roga's fetches don't
        /// prune.
        ///
        /// - Parameter dropped: The full names of the copies that git deleted.
        /// - Returns: The ones that are gone from the remote.
        private mutating func sortOut(_ asked: [BranchDeletion], on remote: String, dropped: Set<String>, after failure: any Error) async -> [BranchDeletion] {
            var goneThere: [BranchDeletion] = []
            let urls = await pushURLCount(of: remote)
            for deletion in asked where dropped.contains(deletion.ref) {
                changedSomething = true
                // git drops its copy of a branch as soon as one URL has deleted it, and
                // another can refuse to.
                if urls == 1 { goneThere.append(deletion) } else { refuse(failure) }
            }
            let kept = asked.filter { !dropped.contains($0.ref) }
            guard !kept.isEmpty else { return goneThere }

            // The remote may have deleted any branch that every URL didn't refuse to,
            // or still be about to.
            let output = if case GitError.failed(_, _, let output) = failure { output } else { "" }
            let said = PushRefusalParser.parse(output)
            func refusals(of deletion: BranchDeletion) -> [PushRefusalParser.Refusal] {
                said[String(deletion.nameOnRemote.dropFirst(Ref.branchPrefix.count)), default: []]
            }
            let refused = Set(kept.filter { refusals(of: $0).count == urls }.map(\.ref))

            guard await !wasCancelled() else {
                refuse(failure)
                cancelled.formUnion(kept.map(\.ref).filter { !refused.contains($0) })
                return goneThere
            }

            // A copy is of what the remote has where it's fetched from, so that's what
            // says whether it should go, even when the remote pushes somewhere else.
            // Only a branch that git itself refused is likely to be gone, which is
            // worth asking for a password again.
            let mayAsk = refused.count == kept.count && kept.contains { refusals(of: $0).contains(.git) }
            let theirs = await branches(on: remote, mayAsk: mayAsk)
            for deletion in kept {
                let tip = theirs?[deletion.nameOnRemote]
                if theirs != nil, tip == nil {
                    goneThere.append(deletion)
                } else if let tip, tip != deletion.tip {
                    moved.insert(deletion.ref)
                    needsFetch = true
                } else {
                    refuse(failure)
                    if !refused.contains(deletion.ref) { isUnsure = true }
                }
            }
            return goneThere
        }

        /// How many URLs a remote pushes to, or nil when git doesn't say.
        private func pushURLCount(of remote: String) async -> Int? {
            let urls = try? await git.text(GitCommand("remote", "get-url", "--push", "--all", remote, in: worktree))
            return urls?.split(separator: "\n").count
        }

        /// Asks a remote which commit each of its branches is on, by their full names
        /// there. It lists them all, because git on a Mac can spell an accented name
        /// that it's given in another way than the remote does.
        ///
        /// - Parameter mayAsk: Whether git can ask someone for a password, who then
        ///   takes as long as they need. Otherwise the remote has `timeToAnswer`.
        /// - Returns: Nil when the remote doesn't say.
        private func branches(on remote: String, mayAsk: Bool) async -> [String: ObjectID]? {
            var command = RemoteCommands.asked(["ls-remote", "--heads", remote], in: worktree)
            if !mayAsk { command.environment.merge(RemoteCommands.quietEnvironment) { $1 } }
            let listed: String? = await withTaskGroup { group in
                group.addTask { [git, command] in try? await git.text(command) }
                if !mayAsk {
                    group.addTask { [timeToAnswer] in
                        try? await Task.sleep(for: timeToAnswer)
                        return nil
                    }
                }
                defer { group.cancelAll() }
                return await group.next() ?? nil
            }
            guard let listed else { return nil }
            var branches: [String: ObjectID] = [:]
            for line in listed.split(separator: "\n") {
                guard let tab = line.firstIndex(of: "\t") else { continue }
                branches[String(line[line.index(after: tab)...])] = ObjectID(hex: String(line[..<tab]))
            }
            return branches
        }

        /// The commits this repository's copies of some branches are on, by their full
        /// names, without the ones that have no copy here.
        private func copies(of deletions: [BranchDeletion]) async throws -> [String: ObjectID] {
            let command = GitCommand(["for-each-ref", "--format=%(objectname) %(refname)"] + deletions.map(\.ref), in: worktree)
            var copies: [String: ObjectID] = [:]
            for line in try await git.text(command).split(separator: "\n") {
                guard let space = line.firstIndex(of: " ") else { continue }
                copies[String(line[line.index(after: space)...])] = ObjectID(hex: String(line[..<space]))
            }
            return copies
        }

        /// Deletes this repository's copies of branches, each only while it's on the
        /// commit someone was asked about. git deletes all of them or none, so when one
        /// can't go, they go one at a time.
        ///
        /// - Returns: The full names of the ones still here.
        private mutating func deleteCopies(of deletions: [BranchDeletion]) async -> Set<String> {
            guard !deletions.isEmpty else { return [] }
            let all = RemoteCommands.asked(["update-ref", "--no-deref", "-z", "--stdin"], in: worktree)
            let input = deletions.map { "delete \($0.ref)\0\($0.tip.hex)\0" }.joined()
            if (try? await git.run(all, input: Array(input.utf8))) != nil { return [] }
            var left: Set<String> = []
            for deletion in deletions {
                do {
                    _ = try await git.run(RemoteCommands.asked(["update-ref", "--no-deref", "-d", deletion.ref, deletion.tip.hex], in: worktree))
                } catch {
                    left.insert(deletion.ref)
                    refuse(error)
                }
            }
            return left
        }
    }
}

/// The latest commit on a branch, which says whose the branch is likely to be.
public struct LastCommit: Sendable, Hashable {
    public var author: String
    /// Whether its author has the email that new commits here get.
    public var isYours: Bool
    /// When it was committed, in seconds since 1970.
    public var date: Int64?
    /// Whether the main branch has been on this commit itself. The branch then has
    /// no commits of its own, as `production` or one that someone just started
    /// hasn't, so whose this one is says nothing about the branch. One that the main
    /// branch was fast-forwarded to looks the same.
    public var isOnMain: Bool
    /// Whether a merge brought exactly this commit into the main branch, which is what
    /// happens to a branch that someone has finished. It's false for one of the main
    /// branch's own, which a pull that merges brings in too, and for one that came
    /// in with others after it.
    public var wasMerged: Bool

    public init(author: String, isYours: Bool, date: Int64? = nil, isOnMain: Bool = false, wasMerged: Bool = false) {
        self.author = author
        self.isYours = isYours
        self.date = date
        self.isOnMain = isOnMain
        self.wasMerged = wasMerged
    }

    /// Reads the latest commit on each of some branches, by their full names.
    ///
    /// - Parameters:
    ///   - mains: The commits that the main branch is on, on the remote that has the
    ///     branches.
    ///   - mainNames: What the main branch may be called.
    static func load(
        of names: [String],
        yourEmail: String?,
        mains: [ObjectID],
        mainNames: MainNames,
        in worktree: String,
        git: Git
    ) async throws -> [String: LastCommit] {
        guard !names.isEmpty, !mains.isEmpty else { return [:] }
        var command = GitCommand(
            ["for-each-ref", "--format=%(refname)%00%(authorname)%00%(authoremail:trim)%00%(committerdate:unix)%00%(objectname)"] + names,
            in: worktree
        )
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        async let mainsOwnLine = firstParentLine(of: mains, in: worktree, git: git)
        var tips: [String: ObjectID] = [:]
        var commits: [String: LastCommit] = [:]
        for line in try await git.run(command).output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 5 else { continue }
            tips[fields[0]] = ObjectID(hex: fields[4])
            commits[fields[0]] = LastCommit(
                author: fields[1].isEmpty ? fields[2] : fields[1],
                isYours: yourEmail.map { $0.caseInsensitiveCompare(fields[2]) == .orderedSame } ?? false,
                date: Int64(fields[3])
            )
        }
        let oldest = commits.values.compactMap(\.date).min() ?? 0
        let merged = try await merged(among: Set(tips.values), since: oldest, into: mains, mainNames: mainNames, in: worktree, git: git)
        let onMain = try await mainsOwnLine
        for (name, tip) in tips {
            commits[name]?.isOnMain = onMain.contains(tip)
            commits[name]?.wasMerged = merged.contains(tip) && !onMain.contains(tip)
        }
        return commits
    }

    /// The commits that branches have been on themselves, rather than the ones that
    /// merges brought in.
    private static func firstParentLine(of tips: [ObjectID], in worktree: String, git: Git) async throws -> Set<ObjectID> {
        let command = GitCommand(["rev-list", "--first-parent"] + tips.map(\.hex), in: worktree)
        return Set(try await git.run(command).output.split(separator: UInt8(ascii: "\n")).compactMap { ObjectID(hexDigits: $0) })
    }

    /// Which of some commits a merge brought in as the last of what it merged, leaving
    /// out any that the main branch was on when it was merged into something else.
    ///
    /// - Parameter date: When the oldest of them was committed.
    private static func merged(
        among tips: Set<ObjectID>,
        since date: Int64,
        into mains: [ObjectID],
        mainNames: MainNames,
        in worktree: String,
        git: Git
    ) async throws -> Set<ObjectID> {
        // A merge is newer than what it merges, give or take a clock that's wrong.
        let since = max(0, date - 24 * 60 * 60)
        let command = GitCommand(
            ["rev-list", "--merges", "--max-age=\(since)", "--no-commit-header", "--format=%P%x00%s", "--encoding=UTF-8"] + mains.map(\.hex),
            in: worktree
        )
        var merged: Set<ObjectID> = []
        var mainsOwn: Set<ObjectID> = []
        for line in try await git.run(command).output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, maxSplits: 1, omittingEmptySubsequences: false)
            let brought = fields[0].split(separator: UInt8(ascii: " ")).dropFirst().compactMap { ObjectID(hexDigits: $0) }.filter(tips.contains)
            guard fields.count == 2, !brought.isEmpty else { continue }
            if mainNames.wereMerged(by: String(decoding: fields[1], as: UTF8.self)) {
                mainsOwn.formUnion(brought)
            } else {
                merged.formUnion(brought)
            }
        }
        return merged.subtracting(mainsOwn)
    }
}
