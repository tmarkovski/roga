import Foundation

/// A question that git or ssh asks through the askpass program, with what Roga
/// can tell about it from its text.
///
/// Both pass nothing but the question, as the program's only argument, and read
/// the answer from what it prints. git asks `Username for 'https://host/path': `
/// and then `Password for 'https://user@host/path': `. ssh asks for a key's
/// passphrase, for a password, or whether to trust a host it hasn't seen, and
/// sets no variable that says which. So the kind comes from the text, and
/// anything Roga doesn't recognize is treated as a secret.
public struct AskpassPrompt: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// git's `Username for '…': `, which is the only question asked in the
        /// clear.
        case username
        /// git's `Password for '…': `, or ssh's `user@host's password: `.
        case password
        /// ssh's `Enter passphrase for key '…': `.
        case passphrase
        /// A yes-or-no question, such as whether to trust a host's key the
        /// first time ssh connects to it.
        case confirmation
        /// Anything else, which is answered in a field that hides what's typed.
        case secret
    }

    /// The question exactly as it was asked.
    public let text: String
    public let kind: Kind

    public init(text: String) {
        self.text = text
        kind = Self.kind(of: text)
    }

    private static func kind(of text: String) -> Kind {
        if text.contains("(yes/no") { return .confirmation }
        if text.hasPrefix("Username for ") { return .username }
        if text.hasPrefix("Password for ") || text.hasSuffix("'s password: ") || text.hasSuffix("'s password:") { return .password }
        if text.localizedCaseInsensitiveContains("passphrase") { return .passphrase }
        return .secret
    }

    /// What's in the first pair of quotes, which is the URL in git's questions and
    /// the key's file in ssh's, as in `https://tm@github.com/owner/repo.git` or
    /// `/Users/tm/.ssh/id_ed25519`.
    public var quoted: String? {
        for (open, close) in [("'", "'"), ("\"", "\"")] {
            guard let start = text.range(of: open),
                  let end = text.range(of: close, range: start.upperBound..<text.endIndex)
            else { continue }
            return String(text[start.upperBound..<end.lowerBound])
        }
        return nil
    }

    /// The host that git is asking about, from the URL in its question, as in
    /// `github.com`.
    public var host: String? {
        switch kind {
        case .username, .password:
            if let quoted, let host = URLComponents(string: quoted)?.host { return host }
            // ssh's `tm@host's password: `.
            if let at = text.lastIndex(of: "@"), let end = text.range(of: "'s password") {
                return String(text[text.index(after: at)..<end.lowerBound])
            }
            return nil
        case .confirmation:
            // `The authenticity of host 'github.com (140.82.121.4)' can't be established.`
            guard let quoted else { return nil }
            return quoted.split(separator: " ").first.map(String.init)
        case .passphrase, .secret:
            return nil
        }
    }

    /// The user name in a password question's URL, as in `tm` for
    /// `https://tm@github.com`.
    public var user: String? {
        guard kind == .password else { return nil }
        if let quoted, let user = URLComponents(string: quoted)?.user { return user.removingPercentEncoding ?? user }
        if let at = text.lastIndex(of: "@") {
            return String(text[..<at])
        }
        return nil
    }
}
