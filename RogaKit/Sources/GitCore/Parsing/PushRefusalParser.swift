/// Reads which branches were refused from what a `git push` that failed prints, as
/// in ` ! [remote rejected] fix-login (hook declined)`.
///
/// git prints no such line for a branch when it doesn't know what the remote did
/// with it. A push that goes to several URLs prints one for each of them.
public enum PushRefusalParser {
    /// Who refused to push a branch.
    public enum Refusal: Sendable, Hashable {
        /// git did, without asking the remote to. The branch isn't on the commit that
        /// it was told to expect, or the remote doesn't show it.
        case git
        /// The remote did.
        case remote
    }

    /// - Parameter output: What git wrote to standard error, without colors.
    /// - Returns: The refusals of each branch, by its name without `refs/heads/`.
    public static func parse(_ output: String) -> [String: [Refusal]] {
        var refusals: [String: [Refusal]] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let refusal: Refusal
            if line.hasPrefix(" ! [rejected] ") {
                refusal = .git
            } else if line.hasPrefix(" ! [remote rejected] ") {
                refusal = .remote
            } else {
                continue
            }
            // A deletion that git refuses has `(delete) -> ` before the name, and the
            // reason comes after it. A branch's name can't have a space.
            var words = line.drop { $0 != "]" }.dropFirst().split(separator: " ")[...]
            if words.starts(with: ["(delete)", "->"]) { words = words.dropFirst(2) }
            guard let name = words.first else { continue }
            refusals[String(name), default: []].append(refusal)
        }
        return refusals
    }
}
