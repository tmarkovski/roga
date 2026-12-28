/// Reads what `git push --porcelain` says about each branch it was asked about.
///
/// A line has a flag, the two names of a ref and a few words, with tabs between
/// them, as in `=\t<commit>:refs/heads/fix-login\t[up to date]`. A push that goes
/// to several URLs says it all again for each, so a branch can have several flags.
public enum PushReportParser {
    /// What a remote's branch would have to do to get to the commit pushed to it.
    public enum Flag: UInt8, Sendable {
        /// Nothing, because it's on that commit.
        case upToDate = 0x3D // =
        /// Be made, because the remote doesn't have it.
        case isNew = 0x2A // *
        /// Move forward.
        case fastForward = 0x20 // a space
        /// Move somewhere that doesn't lead to where it is.
        case forced = 0x2B // +
        /// Go away.
        case deleted = 0x2D // -
        /// Something that git or the remote refuses.
        case rejected = 0x21 // !
    }

    /// - Returns: The flags of each ref, by its full name on the remote.
    public static func parse(_ output: [UInt8]) -> [String: Set<Flag>] {
        var flags: [String: Set<Flag>] = [:]
        for line in output.split(separator: UInt8(ascii: "\n")) {
            let fields = line.split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false)
            guard fields.count >= 3, fields[0].count == 1, let flag = Flag(rawValue: fields[0][fields[0].startIndex]),
                  let colon = fields[1].lastIndex(of: UInt8(ascii: ":"))
            else { continue }
            flags[String(decoding: fields[1][fields[1].index(after: colon)...], as: UTF8.self), default: []].insert(flag)
        }
        return flags
    }
}
