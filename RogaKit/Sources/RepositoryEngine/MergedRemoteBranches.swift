import GitCore
import GitRunner

/// Finds the remotes' branches that can go without anyone losing a commit,
/// because a remote's main branch has all of theirs (decision 207).
enum MergedRemoteBranches {
    /// It leaves out the main branches, the branches on the commit that one of those
    /// is on, and the copies of something other than the remote's branch of their
    /// name, as a pull request's is.
    ///
    /// - Returns: The commit each of them is on, by its full name.
    static func find(among refs: RefList, remotes: Set<String>, git: Git, in directory: String) async throws -> [String: ObjectID] {
        let mains = refs.mainBranches(onRemotes: remotes).map(\.peeled)
        guard !mains.isEmpty else { return [:] }
        let rules = try await RefDetailsLoader.fetchRefspecs(git: git, in: directory)
        let mainNames = refs.mainNames
        let upstream = refs.mainBranch?.upstream
        let mainTips = Set(refs.mainBranchCommits + mains)
        var candidates: [String: ObjectID] = [:]
        for ref in refs.refs where ref.symbolicTarget == nil && ref.name != upstream && !mainTips.contains(ref.peeled) {
            guard case .remote(_, let branch) = BranchDeletion.place(of: ref.name, amongRemotes: remotes),
                  !mainNames.mayInclude(branch), FetchRefspec.copies(branch, to: ref.name, by: rules)
            else { continue }
            candidates[ref.name] = ref.peeled
        }
        guard !candidates.isEmpty else { return [:] }

        // Given several commits, git lists what any one of them leads to.
        var command = GitCommand(
            ["for-each-ref", "--format=%(objectname) %(refname)"] + Set(mains).map { "--merged=" + $0.hex } + [Ref.remoteBranchPrefix],
            in: directory
        )
        command.environment["GIT_NO_LAZY_FETCH"] = "1"
        var merged: [String: ObjectID] = [:]
        for line in try await git.text(command).split(separator: "\n") {
            guard let space = line.firstIndex(of: " "), let tip = ObjectID(hex: String(line[..<space])) else { continue }
            let name = String(line[line.index(after: space)...])
            // One that has moved since the refs were read is another question.
            if candidates[name] == tip { merged[name] = tip }
        }
        return merged
    }
}
