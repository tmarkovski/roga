import GitCore
import GitRunner

/// Finds the branches that were renamed and still track the remote branch with
/// their old name, which is where their pushes go (decision 205).
enum FormerNames {
    /// - Parameters:
    ///   - upstreams: What each branch's upstream is called on its remote,
    ///     without `refs/heads/`, by the branch's full name. Those called the
    ///     same as the branch are left out.
    ///   - priority: Lower when nobody is waiting for the answer.
    /// - Returns: The branches whose upstream has a name they had before. It
    ///   leaves out one whose upstream may be the main branch, or has a branch
    ///   of its name here, since the remote branch is that one's then.
    @concurrent
    static func tracked(by upstreams: [String: String], git: Git, in directory: String, priority: GitCommand.Priority = .normal) async throws -> Set<String> {
        let renamed = upstreams.filter { branch, upstream in branch != Ref.branchPrefix + upstream && upstream != "main" && upstream != "master" }
        guard !renamed.isEmpty else { return [] }

        var reflogs = GitCommand(FormerNamesParser.arguments(for: renamed.keys.sorted()), in: directory)
        reflogs.environment["GIT_NO_LAZY_FETCH"] = "1"
        reflogs.priority = priority
        let former: [String: Set<String>]
        do {
            former = try FormerNamesParser.parse(try await git.run(reflogs).output)
        } catch let error as ParseError {
            throw RepositoryError.unexpectedOutput(reflogs, error.description)
        }
        let candidates = renamed.filter { branch, upstream in former[branch]?.contains(Ref.branchPrefix + upstream) ?? false }
        guard !candidates.isEmpty else { return [] }

        let theirNames = Set(candidates.values).sorted().map { Ref.branchPrefix + $0 }
        var list = GitCommand(["for-each-ref", "--format=" + MainNamesParser.format] + MainNamesParser.patterns + theirNames, in: directory)
        list.priority = priority
        let refs: [(name: String, symbolicTarget: String?)]
        do {
            refs = try MainNamesParser.parse(try await git.run(list).output)
        } catch let error as ParseError {
            throw RepositoryError.unexpectedOutput(list, error.description)
        }
        let here = Set(refs.map(\.name))
        let main = MainNames(refs)
        return Set(candidates.filter { _, upstream in !main.mayInclude(upstream) && !here.contains(Ref.branchPrefix + upstream) }.keys)
    }
}
