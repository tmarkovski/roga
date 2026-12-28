/// Reads what branches were called before they were renamed, from their
/// reflogs, which a rename takes along (decision 205).
public enum FormerNamesParser {
    /// What to pass to git. `rev-list` would do for the rest, but it leaves out
    /// what a reflog says.
    ///
    /// `grep.patternType` would change what the patterns mean, so they come with
    /// their own.
    ///
    /// - Parameter branches: The branches' full names. One without a reflog is
    ///   left out of the output.
    public static func arguments(for branches: [String]) -> [String] {
        [
            "log", "--walk-reflogs", "--no-show-signature", "--encoding=UTF-8", "--format=%gD%x00%gs",
            "--basic-regexp", "--grep-reflog=^Branch: renamed ", "--grep-reflog=^Branch: copied ",
        ] + branches + ["--"]
    }

    /// Follows each branch back from the name it has now, newest rename first.
    ///
    /// `git branch -c` copies the reflog too, so what's under a copy is about
    /// the branch it was copied from.
    ///
    /// - Returns: The full names each branch had, by its full name now, for the
    ///   ones that were renamed.
    public static func parse(_ output: [UInt8]) throws(ParseError) -> [String: Set<String>] {
        var former: [String: Set<String>] = [:]
        // The name each branch had at the entry before, or nil once the rest is
        // about another branch.
        var names: [String: String?] = [:]
        for line in output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count == 2 else {
                throw ParseError("git log printed a line with \(fields.count) fields instead of 2.")
            }
            // As in `refs/heads/fix-login@{0}`.
            let selector = String(decoding: fields[0], as: UTF8.self)
            guard let at = selector.lastIndex(of: "@") else {
                throw ParseError("git log printed a reflog entry without its number.")
            }
            let branch = String(selector[..<at])
            guard let name = names[branch, default: branch] else { continue }
            // As in `Branch: renamed refs/heads/fix to refs/heads/fix-login`.
            let words = String(decoding: fields[1], as: UTF8.self).split(separator: " ")
            guard words.count == 5, words[1] == "renamed", words[4] == name else {
                names[branch] = .some(nil)
                continue
            }
            former[branch, default: []].insert(String(words[2]))
            names[branch] = String(words[2])
        }
        return former
    }
}

/// Reads the refs that say what the main branch may be called, from
/// `git for-each-ref`.
public enum MainNamesParser {
    /// The format to pass to `git for-each-ref --format`: the ref's name, and
    /// the ref it points to when it's symbolic, separated by a NUL byte.
    public static let format = "%(refname)%00%(symref)"

    /// The patterns to pass to it. `**` matches a remote whose name has a slash.
    public static let patterns = [Ref.remoteBranchPrefix + "**/HEAD", Ref.branchPrefix + "main", Ref.branchPrefix + "master"]

    /// - Returns: Every ref that was listed, for `MainNames`.
    public static func parse(_ output: [UInt8]) throws(ParseError) -> [(name: String, symbolicTarget: String?)] {
        var refs: [(name: String, symbolicTarget: String?)] = []
        for line in output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: 0, omittingEmptySubsequences: false)
            guard fields.count == 2 else {
                throw ParseError("git for-each-ref printed a line with \(fields.count) fields instead of 2.")
            }
            refs.append((String(decoding: fields[0], as: UTF8.self), fields[1].isEmpty ? nil : String(decoding: fields[1], as: UTF8.self)))
        }
        return refs
    }
}
