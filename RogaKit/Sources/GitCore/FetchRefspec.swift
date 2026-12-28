/// A rule for what a fetch copies from a remote and what the copies are called
/// here, as in `+refs/heads/*:refs/remotes/origin/*`. git gives every remote
/// that one, and someone can change it or add others, such as one that brings
/// a host's pull requests.
public struct FetchRefspec: Sendable, Hashable {
    /// What it copies, by the remote's names. One `*` can stand for any text.
    private let source: String
    /// What the copies are called here, with a `*` when the source has one.
    private let destination: String

    /// - Returns: Nil for a rule that makes no copies, which is one that only
    ///   fetches, or one that says what to leave out, as `^refs/heads/wip/*` does.
    public init?(_ text: String) {
        let rule = text.hasPrefix("+") ? text.dropFirst() : Substring(text)
        guard !rule.hasPrefix("^"), let colon = rule.firstIndex(of: ":") else { return nil }
        source = String(rule[..<colon])
        destination = String(rule[rule.index(after: colon)...])
        guard !destination.isEmpty else { return nil }
    }

    /// What the remote calls the ref that this rule copies to a name here, or nil
    /// when it copies nothing there.
    public func source(ofCopy name: String) -> String? {
        guard let star = destination.firstIndex(of: "*") else { return name == destination ? source : nil }
        let start = destination[..<star]
        let end = destination[destination.index(after: star)...]
        guard name.hasPrefix(start), name.hasSuffix(end), name.count >= start.count + end.count else { return nil }
        return source.replacing("*", with: name.dropFirst(start.count).dropLast(end.count))
    }

    /// Whether a copy here is of the remote's branch of some name, by all the rules
    /// that make a copy there. Without one, nothing says what it's a copy of.
    ///
    /// - Parameters:
    ///   - name: The copy's full name, as in `refs/remotes/origin/fix-login`.
    ///   - branch: The branch's name on the remote, as in `fix-login`.
    public static func copies(_ branch: String, to name: String, by rules: [FetchRefspec]) -> Bool {
        let sources = rules.compactMap { $0.source(ofCopy: name) }
        return !sources.isEmpty && sources.allSatisfy { $0 == Ref.branchPrefix + branch }
    }
}
