import Foundation
import GitCore
import GitRunner

/// How far deleting several branches got.
public struct DeletedBranches: Sendable {
    /// The branches that are gone, in the order they were asked about.
    public var deleted: [BranchDeletion]
    /// The ones still there: what git or a remote refused, and whatever came
    /// after it, which nothing tried.
    public var left: [BranchDeletion]
    /// Why the first of those is still there, or nil when none are.
    public var error: (any Error)?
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

    /// Deletes branches, stopping at the first one git refuses, or the first remote
    /// that refuses any of its own. The ones here go first, so that git refusing one
    /// stops everything before anyone else sees a change.
    static func run(_ deletions: [BranchDeletion], in worktree: String, git: Git) async -> DeletedBranches {
        let (here, remotes) = grouped(deletions)
        var gone: Set<String> = []
        func stopped(_ error: (any Error)?) -> DeletedBranches {
            DeletedBranches(
                deleted: deletions.filter { gone.contains($0.ref) },
                left: deletions.filter { !gone.contains($0.ref) },
                error: error
            )
        }
        for deletion in here {
            do {
                _ = try await git.run(RemoteCommands.asked(deletion.arguments, in: worktree))
                gone.insert(deletion.ref)
            } catch {
                return stopped(error)
            }
        }
        for remote in remotes {
            let result = await delete(remote.branches, from: remote.name, in: worktree, git: git)
            gone.formUnion(result.deleted.map(\.ref))
            if let error = result.error { return stopped(error) }
        }
        return stopped(nil)
    }

    /// Deletes branches from one remote. git gives up on the whole push when the
    /// remote doesn't have one of them any more, as when a pull request's branch was
    /// deleted there, since Roga's fetches don't prune. Only this repository's copy
    /// is left to delete then, and the rest are pushed again without it.
    private static func delete(_ deletions: [BranchDeletion], from remote: String, in worktree: String, git: Git) async -> DeletedBranches {
        var pending = deletions
        var moved: [BranchDeletion] = []
        var refusal: (any Error)?
        while !pending.isEmpty {
            do {
                _ = try await git.run(RemoteCommands.asked(push(deleting: pending, from: remote), in: worktree))
                pending = []
            } catch {
                refusal = error
                // A remote that doesn't answer hasn't said that anything is gone.
                guard let tips = try? await tips(of: pending, on: remote, in: worktree, git: git) else { break }
                let gone = pending.filter { tips[$0.nameOnRemote] == nil }
                let copies: Int
                do {
                    copies = try await deleteCopies(of: gone, in: worktree, git: git)
                } catch {
                    refusal = error
                    break
                }
                moved += pending.filter { deletion in tips[deletion.nameOnRemote].map { $0 != deletion.tip } ?? false }
                pending = pending.filter { tips[$0.nameOnRemote] == $0.tip }
                // With no copy left behind, the push did reach the remote, which
                // refused the rest.
                if copies == 0 { break }
            }
        }
        let left = Set((pending + moved).map(\.ref))
        let error: (any Error)? = if left.isEmpty {
            nil
        } else if pending.isEmpty {
            RepositoryError.movedOnRemote(moved.map(\.ref))
        } else {
            refusal
        }
        return DeletedBranches(
            deleted: deletions.filter { !left.contains($0.ref) },
            left: deletions.filter { left.contains($0.ref) },
            error: error
        )
    }

    /// The commits a remote says some branches are on, by the names it has them
    /// under, without the ones it doesn't have.
    private static func tips(of deletions: [BranchDeletion], on remote: String, in worktree: String, git: Git) async throws -> [String: ObjectID] {
        let command = RemoteCommands.asked(["ls-remote", remote] + deletions.map(\.nameOnRemote), in: worktree)
        var tips: [String: ObjectID] = [:]
        for line in try await git.text(command).split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2, let tip = ObjectID(hex: String(fields[0])) else { continue }
            tips[String(fields[1])] = tip
        }
        return tips
    }

    /// Deletes this repository's copies of branches that a remote doesn't have. A
    /// push that deletes a branch takes its copy along, so only some may be here.
    ///
    /// - Returns: How many copies there were.
    private static func deleteCopies(of deletions: [BranchDeletion], in worktree: String, git: Git) async throws -> Int {
        guard !deletions.isEmpty else { return 0 }
        let listing = GitCommand(["for-each-ref", "--format=%(refname)"] + deletions.map(\.ref), in: worktree)
        let names = Set(try await git.text(listing).split(separator: "\n").map(String.init))
        let copies = deletions.filter { names.contains($0.ref) }.map(\.shortName)
        guard !copies.isEmpty else { return 0 }
        _ = try await git.run(RemoteCommands.asked(deletingCopies(of: copies), in: worktree))
        return copies.count
    }
}

/// The latest commit on a branch, which says whose the branch is likely to be.
public struct LastCommit: Sendable, Hashable {
    public var author: String
    /// Whether its author has the email that new commits here get.
    public var isYours: Bool
    /// When it was committed, in seconds since 1970.
    public var date: Int64?

    /// Reads the latest commit on each of some branches, by their full names.
    static func load(of names: [String], yourEmail: String?, in worktree: String, git: Git) async throws -> [String: LastCommit] {
        guard !names.isEmpty else { return [:] }
        var command = GitCommand(
            ["for-each-ref", "--format=%(refname)%00%(authorname)%00%(authoremail:trim)%00%(committerdate:unix)"] + names,
            in: worktree
        )
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        var commits: [String: LastCommit] = [:]
        for line in try await git.run(command).output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 4 else { continue }
            commits[fields[0]] = LastCommit(
                author: fields[1].isEmpty ? fields[2] : fields[1],
                isYours: yourEmail.map { $0.caseInsensitiveCompare(fields[2]) == .orderedSame } ?? false,
                date: Int64(fields[3])
            )
        }
        return commits
    }
}
