import Foundation
import GitCore
import GitRunner

/// How far deleting several branches got.
public struct DeletedBranches: Sendable {
    /// The branches that are gone, in the order they were asked about.
    public var deleted: [BranchDeletion]
    /// The ones still there: what git or a remote refused, the ones that moved, and
    /// everything after a branch here that git refused, which nothing tried.
    public var left: [BranchDeletion]
    /// What git said about the first one it or a remote refused, or else that some
    /// have moved. It's nil when none are left.
    public var error: (any Error)?
    /// Whether anything is different now. That can be so with none deleted, when a
    /// remote pushes to two URLs and only one of them let a branch go.
    public var changedSomething: Bool
}

/// Deleting several branches together (decision 207). The ones here go one at a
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
    private static func grouped(_ deletions: [BranchDeletion]) -> (here: [BranchDeletion], remotes: [(name: String, branches: [BranchDeletion])]) {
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
    /// whatever another one said.
    static func run(_ deletions: [BranchDeletion], in worktree: String, git: Git) async -> DeletedBranches {
        let (here, remotes) = grouped(deletions)
        var progress = Progress()
        for deletion in here where progress.refusal == nil {
            do {
                _ = try await git.run(RemoteCommands.asked(deletion.arguments, in: worktree))
                progress.gone.insert(deletion.ref)
            } catch {
                progress.refuse(error)
            }
        }
        if progress.refusal == nil {
            for remote in remotes {
                await delete(remote.branches, from: remote.name, in: worktree, git: git, progress: &progress)
            }
        }
        let left = deletions.filter { !progress.gone.contains($0.ref) }
        return DeletedBranches(
            deleted: deletions.filter { progress.gone.contains($0.ref) },
            left: left,
            error: progress.refusal ?? (left.isEmpty ? nil : RepositoryError.movedOnRemote(progress.moved)),
            changedSomething: progress.changedSomething || left.count < deletions.count
        )
    }

    /// What has come of some deletions so far.
    private struct Progress {
        /// The full names of the branches that are gone.
        var gone: Set<String> = []
        /// The ones that are on another commit than the one someone was asked about.
        var moved: [String] = []
        /// What git said about the first one it or a remote refused.
        private(set) var refusal: (any Error)?
        var changedSomething = false

        mutating func refuse(_ error: any Error) {
            if refusal == nil { refusal = error }
        }
    }

    /// Deletes branches from one remote, and this repository's copies of them.
    ///
    /// When the push fails, what counts is where the remote has each one now. Some
    /// can be gone from it already, since Roga's fetches don't prune, and only their
    /// copies are left to delete then.
    private static func delete(_ deletions: [BranchDeletion], from remote: String, in worktree: String, git: Git, progress: inout Progress) async {
        let before: [String: ObjectID]
        do {
            before = try await copies(of: deletions, in: worktree, git: git)
        } catch {
            return progress.refuse(error)
        }
        // A fetch can bring commits in while a dialog is open. Nobody was told about
        // those, and git would delete the copy that has them along with the branch.
        var places: [String: PlaceOnRemote] = [:]
        for deletion in deletions where before[deletion.ref, default: deletion.tip] != deletion.tip {
            places[deletion.ref] = .elsewhere
        }
        let asked = deletions.filter { places[$0.ref] == nil }
        if !asked.isEmpty {
            do {
                var command = RemoteCommands.asked(push(deleting: asked, from: remote), in: worktree)
                // With this on, git would push tags that nobody has pushed yet.
                command.configuration["push.followTags"] = "false"
                _ = try await git.run(command)
                for deletion in asked { places[deletion.ref] = .nowhere }
                progress.changedSomething = true
            } catch {
                // git exits with status 1 once the remote has answered. After any
                // other, it would only fail again, or ask for a password again.
                if case GitError.failed(_, .exited(1), _) = error {
                    places.merge(await self.places(of: asked, on: remote, in: worktree, git: git)) { $1 }
                }
                if asked.contains(where: { places[$0.ref, default: .unmoved] == .unmoved }) { progress.refuse(error) }
            }
        }

        let after = (try? await copies(of: asked, in: worktree, git: git)) ?? before
        if asked.contains(where: { before[$0.ref] != nil && after[$0.ref] == nil }) { progress.changedSomething = true }
        let gone = asked.filter { places[$0.ref] == .nowhere }
        let copies = await deleteCopies(of: gone.filter { after[$0.ref] != nil }, in: worktree, git: git)
        if let refusal = copies.refusal { progress.refuse(refusal) }
        progress.gone.formUnion(gone.map(\.ref).filter { !copies.left.contains($0) })
        progress.moved += deletions.map(\.ref).filter { places[$0] == .elsewhere }
    }

    /// Where a remote has a branch, against the commit someone was asked about.
    private enum PlaceOnRemote {
        case nowhere
        case unmoved
        case elsewhere
    }

    /// Says where a remote has some branches, by what git says that pushing each one's
    /// commit to it would do, without pushing anything. `git ls-remote` only asks the
    /// URL that's fetched from, and a remote can push to another, or to several.
    ///
    /// - Returns: The place of each branch by its full name, or none when git can't say.
    private static func places(of deletions: [BranchDeletion], on remote: String, in worktree: String, git: Git) async -> [String: PlaceOnRemote] {
        let options = ["--dry-run", "--porcelain", "--no-verify", "--no-follow-tags", "--no-recurse-submodules"]
        let commits = deletions.map { $0.tip.hex + ":" + $0.nameOnRemote }
        var command = RemoteCommands.asked(["push"] + options + [remote] + commits, in: worktree)
        // git wouldn't overwrite a branch that has moved on, which is an answer too.
        command.successStatuses = [0, 1]
        guard let output = try? await git.run(command).output else { return [:] }
        let flags = PushReportParser.parse(output)
        var places: [String: PlaceOnRemote] = [:]
        for deletion in deletions {
            guard let flags = flags[deletion.nameOnRemote] else { continue }
            places[deletion.ref] = if flags == [.isNew] { .nowhere } else if flags.contains(.upToDate) { .unmoved } else { .elsewhere }
        }
        return places
    }

    /// The commits this repository's copies of some branches are on, by their full
    /// names, without the ones that have no copy here.
    private static func copies(of deletions: [BranchDeletion], in worktree: String, git: Git) async throws -> [String: ObjectID] {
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
    /// - Returns: The full names of the ones still here, and what git said about the
    ///   first.
    private static func deleteCopies(of deletions: [BranchDeletion], in worktree: String, git: Git) async -> (left: Set<String>, refusal: (any Error)?) {
        guard !deletions.isEmpty else { return ([], nil) }
        let all = RemoteCommands.asked(["update-ref", "--no-deref", "-z", "--stdin"], in: worktree)
        let input = deletions.map { "delete \($0.ref)\0\($0.tip.hex)\0" }.joined()
        if (try? await git.run(all, input: Array(input.utf8))) != nil { return ([], nil) }
        var left: Set<String> = []
        var refusal: (any Error)?
        for deletion in deletions {
            do {
                _ = try await git.run(RemoteCommands.asked(["update-ref", "--no-deref", "-d", deletion.ref, deletion.tip.hex], in: worktree))
            } catch {
                left.insert(deletion.ref)
                if refusal == nil { refusal = error }
            }
        }
        return (left, refusal)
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

    public init(author: String, isYours: Bool, date: Int64? = nil, isOnMain: Bool = false) {
        self.author = author
        self.isYours = isYours
        self.date = date
        self.isOnMain = isOnMain
    }

    /// Reads the latest commit on each of some branches, by their full names.
    ///
    /// - Parameter mains: The commits that the main branch is on, here and on the
    ///   remotes.
    static func load(of names: [String], yourEmail: String?, mains: [ObjectID], in worktree: String, git: Git) async throws -> [String: LastCommit] {
        guard !names.isEmpty else { return [:] }
        var command = GitCommand(
            ["for-each-ref", "--format=%(refname)%00%(authorname)%00%(authoremail:trim)%00%(committerdate:unix)%00%(objectname)"] + names,
            in: worktree
        )
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        async let line = firstParentLine(of: mains, in: worktree, git: git)
        let output = try await git.run(command).output
        let onMain = try await line
        var commits: [String: LastCommit] = [:]
        for line in output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 5 else { continue }
            commits[fields[0]] = LastCommit(
                author: fields[1].isEmpty ? fields[2] : fields[1],
                isYours: yourEmail.map { $0.caseInsensitiveCompare(fields[2]) == .orderedSame } ?? false,
                date: Int64(fields[3]),
                isOnMain: ObjectID(hex: fields[4]).map(onMain.contains) ?? false
            )
        }
        return commits
    }

    /// The commits that branches have been on themselves, rather than the ones that
    /// merges brought in.
    private static func firstParentLine(of tips: [ObjectID], in worktree: String, git: Git) async throws -> Set<ObjectID> {
        guard !tips.isEmpty else { return [] }
        let command = GitCommand(["rev-list", "--first-parent"] + tips.map(\.hex), in: worktree)
        return Set(try await git.run(command).output.split(separator: UInt8(ascii: "\n")).compactMap { ObjectID(hexDigits: $0) })
    }
}
