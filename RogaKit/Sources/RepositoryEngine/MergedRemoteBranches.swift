import GitCore
import GitRunner

/// Finds the remotes' branches that can go without anyone losing a commit, because
/// the main branch on the same remote has all of theirs (decision 207).
enum MergedRemoteBranches {
    /// It leaves out the main branches, the branches on the commit that one of those
    /// is on, and the copies of something other than the remote's branch of their
    /// name, as a pull request's is.
    ///
    /// - Returns: The commit each of them is on, by its full name.
    static func find(among refs: RefList, remotes: Set<String>, git: Git, in directory: String) async throws -> [String: ObjectID] {
        let mains = Dictionary(uniqueKeysWithValues: remotes.map { ($0, Set(refs.mainBranches(on: $0).map(\.peeled))) })
        let mainTips = mains.values.reduce(Set(refs.mainBranchCommits)) { $0.union($1) }
        let mainNames = refs.mainNames
        let rules = try await RefDetailsLoader.fetchRefspecs(git: git, in: directory)
        var candidates: [String: [String: ObjectID]] = [:]
        for ref in refs.refs where ref.symbolicTarget == nil && !mainTips.contains(ref.peeled) {
            guard case .remote(let remote, let branch) = BranchDeletion.place(of: ref.name, amongRemotes: remotes),
                  mains[remote]?.isEmpty == false, !mainNames.mayInclude(branch), FetchRefspec.copies(branch, to: ref.name, by: rules)
            else { continue }
            candidates[remote, default: [:]][ref.name] = ref.peeled
        }

        return try await withThrowingTaskGroup { group in
            for (remote, candidates) in candidates {
                // Given several commits, git lists what any one of them leads to.
                var command = GitCommand(
                    ["for-each-ref", "--format=%(objectname) %(refname)"] + mains[remote, default: []].map { "--merged=" + $0.hex }
                        + [Ref.remoteBranchPrefix + remote + "/"],
                    in: directory
                )
                command.environment["GIT_NO_LAZY_FETCH"] = "1"
                group.addTask { [command] in
                    try await git.text(command).split(separator: "\n").compactMap { line -> (name: String, tip: ObjectID)? in
                        guard let space = line.firstIndex(of: " "), let tip = ObjectID(hex: String(line[..<space])) else { return nil }
                        let name = String(line[line.index(after: space)...])
                        // One that has moved since the refs were read is another question.
                        return candidates[name] == tip ? (name, tip) : nil
                    }
                }
            }
            return try await group.reduce(into: [:]) { merged, branches in
                for branch in branches { merged[branch.name] = branch.tip }
            }
        }
    }
}
