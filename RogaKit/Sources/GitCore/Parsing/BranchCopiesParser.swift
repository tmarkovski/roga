/// Reads how far the branch checked out in a worktree is from the other
/// remotes' branches of its name, which it doesn't track, from
/// `git for-each-ref` over `refs/remotes/**/<name>` (decision 136).
public enum BranchCopiesParser {
    /// The format to pass to `git for-each-ref --format`, which compares each
    /// ref with `HEAD`, the branch's tip. Each ref is a line, and its fields
    /// are separated by NUL bytes.
    public static let format = "%(refname)%00%(ahead-behind:HEAD)"

    /// The pattern to pass to `git for-each-ref`. Its `**` matches slashes too,
    /// as a remote's name can have, so it also finds branches whose names only end in the branch's, which
    /// `parse` leaves out.
    ///
    /// - Parameter branch: The branch's full name.
    public static func pattern(for branch: String) -> String {
        Ref.remoteBranchPrefix + "**/" + Ref.shortName(branch)
    }

    /// - Parameters:
    ///   - branch: The branch's full name.
    ///   - remotes: The configured remotes. Another folder of remote
    ///     branches, as one a removed remote leaves behind, isn't a remote.
    ///   - upstream: The branch's upstream, which isn't one of its copies.
    /// - Returns: The copies, by their remotes' names.
    public static func parse(_ output: [UInt8], branch: String, remotes: Set<String>, upstream: String?) throws(ParseError) -> [BranchStatus.Copy] {
        let suffix = "/" + Ref.shortName(branch)
        var copies: [BranchStatus.Copy] = []
        for line in output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count == 2 else {
                throw ParseError("git for-each-ref printed a line with \(fields.count) fields instead of 2.")
            }
            let name = String(decoding: fields[0], as: UTF8.self)
            guard name != upstream, name.hasPrefix(Ref.remoteBranchPrefix), name.hasSuffix(suffix) else { continue }
            let remote = String(name.dropFirst(Ref.remoteBranchPrefix.count).dropLast(suffix.count))
            guard remotes.contains(remote) else { continue }
            let numbers = String(decoding: fields[1], as: UTF8.self).split(separator: " ").map { Int($0) }
            guard numbers.count == 2, let theirs = numbers[0], let ours = numbers[1] else {
                throw ParseError("git for-each-ref printed something other than two numbers for how far \(name) is from HEAD.")
            }
            copies.append(BranchStatus.Copy(name: name, remote: remote, ahead: ours, behind: theirs))
        }
        return copies.sorted { $0.remote < $1.remote }
    }
}
