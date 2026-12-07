/// A Jujutsu change's ID, which stays the same as the change is rewritten,
/// while its commit's ID changes every time (decision 141).
///
/// jj writes it into each commit it makes, as a `change-id` header, in 32
/// letters from `k` to `z`. A commit that git made has no header, so jj makes
/// its change ID from the commit's ID, and `derived(from:)` does the same.
public struct ChangeID: Sendable, Hashable, Comparable, CustomStringConvertible {
    /// The whole ID, as jj prints it.
    public let text: String

    /// Reads an ID in jj's letters, or nil when `text` is empty or has any
    /// other character.
    public init?(_ text: some StringProtocol) {
        guard !text.isEmpty, text.utf8.allSatisfy({ Self.letters.contains($0) }) else { return nil }
        self.text = String(text)
    }

    /// The change ID jj gives a commit that git made: the commit ID's bytes
    /// after the first four, in reverse order and each with its bits reversed,
    /// written with `z` for 0 down to `k` for 15. Nil for a SHA-256 ID, because
    /// jj only reads repositories that use SHA-1.
    public static func derived(from commit: ObjectID) -> ChangeID? {
        guard commit.format == .sha1 else { return nil }
        var text = ""
        text.reserveCapacity(32)
        for index in stride(from: commit.format.byteCount - 1, through: 4, by: -1) {
            let byte = Self.reversingBits(commit.byte(at: index))
            text.unicodeScalars.append(Unicode.Scalar(UInt8(ascii: "z") - (byte >> 4)))
            text.unicodeScalars.append(Unicode.Scalar(UInt8(ascii: "z") - (byte & 0x0f)))
        }
        return ChangeID(text)
    }

    /// The first `count` letters, as a row shows the ID.
    public func prefix(_ count: Int) -> String {
        String(text.prefix(count))
    }

    public var description: String { text }

    public static func < (lhs: ChangeID, rhs: ChangeID) -> Bool { lhs.text < rhs.text }

    private static let letters = UInt8(ascii: "k")...UInt8(ascii: "z")

    private static func reversingBits(_ byte: UInt8) -> UInt8 {
        var result: UInt8 = 0
        for bit in 0..<8 where byte & (1 << bit) != 0 {
            result |= 0x80 >> bit
        }
        return result
    }
}
