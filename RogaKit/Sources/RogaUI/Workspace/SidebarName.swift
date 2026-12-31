import SwiftUI

/// A repository's or a branch's name as the sidebar draws it, with the parts
/// that carry little dimmed, so that the part someone reads stands out in a
/// long list (decision 210). Nothing is taken out: the name reads the same,
/// and still fades at its end when it doesn't fit.
///
/// Two parts are dimmed. One is everything up to the last slash, as in
/// `agent/` or an owner's name before a repository's. The other is a hash at
/// the end, which tools that make a branch for an agent add to keep its name
/// unique, as in `-3f9a2c`: a dash and six to eight characters of lowercase
/// hex with both a digit and a letter among them, so that a word such as
/// `decade` and a number such as `123456` stay as they are.
struct SidebarName: Equatable {
    /// Everything up to the last slash, with the slash, or nothing.
    var prefix: String
    /// The part someone reads.
    var core: String
    /// The hash at the end, with its dash, or nothing.
    var suffix: String

    init(_ name: String) {
        var prefix = ""
        var core = Substring(name)
        var suffix = ""
        if let slash = core.lastIndex(of: "/") {
            let rest = core[core.index(after: slash)...]
            // A name that ends in its slash has nothing after it to read.
            if !rest.isEmpty {
                prefix = String(core[...slash])
                core = rest
            }
        }
        if let dash = core.lastIndex(of: "-"), dash != core.startIndex, Self.isHash(core[core.index(after: dash)...]) {
            suffix = String(core[dash...])
            core = core[..<dash]
        }
        self.prefix = prefix
        self.core = String(core)
        self.suffix = suffix
    }

    /// Whether these characters are a hash a tool would add: six to eight of
    /// lowercase hex, with a digit and a letter.
    private static func isHash(_ characters: Substring) -> Bool {
        guard (6...8).contains(characters.count) else { return false }
        let letters = characters.filter { ("a"..."f").contains($0) }.count
        let digits = characters.filter { $0.isASCII && $0.isNumber }.count
        return letters > 0 && digits > 0 && letters + digits == characters.count
    }

    /// The name, with its dimmed parts in the fainter gray.
    var text: Text {
        guard !prefix.isEmpty || !suffix.isEmpty else { return Text(verbatim: core) }
        let prefix = Text(verbatim: prefix).foregroundStyle(.tertiary)
        let suffix = Text(verbatim: suffix).foregroundStyle(.tertiary)
        return Text("\(prefix)\(Text(verbatim: core))\(suffix)")
    }
}
