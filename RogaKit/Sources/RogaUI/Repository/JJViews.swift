import GitCore
import SwiftUI

/// A change ID as Roga shows it: its first eight letters, as `jj log` shows
/// them, with the first few stressed, which are enough to name the change in
/// a jj command (decision 141).
nonisolated struct ShownChangeID: Hashable, Sendable {
    static let length = 8

    var letters: String
    /// How many of the letters to stress, which is none for a change `jj log`
    /// doesn't show by default, since jj only works out the shortest prefixes
    /// of those.
    var stressed: Int

    init(_ change: ChangeID, shortest: Int?) {
        letters = change.prefix(Self.length)
        stressed = min(shortest ?? 0, Self.length)
    }

    /// The stressed letters and the rest.
    var parts: (stressed: Substring, rest: Substring) {
        let split = letters.index(letters.startIndex, offsetBy: min(stressed, letters.count))
        return (letters[..<split], letters[split...])
    }
}

extension EnvironmentValues {
    /// Whether the views are showing a jj workspace, which names some things
    /// as jj does (decision 141).
    @Entry var isJJWorkspace = false
}

/// A change ID with its stressed letters heavier and in full color, and the
/// rest in gray, as history's rows draw it.
struct ChangeIDText: View {
    let change: ShownChangeID

    var body: some View {
        let parts = change.parts
        Text("\(Text(parts.stressed).fontWeight(.semibold).foregroundStyle(.primary))\(Text(parts.rest).foregroundStyle(.tertiary))")
            .accessibilityLabel("change \(change.letters)")
    }
}

/// What the branch row says in a jj workspace, where you're always on a
/// change rather than a branch: the change, its description, and how far
/// it's past the nearest bookmark behind it, which is the one a push would
/// take (decision 141, the canvas's option A).
nonisolated struct JJBranchLine: Equatable, Sendable {
    struct Bookmark: Equatable, Sendable {
        var name: String
        /// How many changes the working copy is past it, counting the working
        /// copy, so a bookmark on its parent is 1.
        var distance: Int
    }

    var change: ShownChangeID?
    /// The first line of the change's description, or empty when it has none.
    var description: String
    var bookmark: Bookmark?

    /// What follows the description, in lowercase, as a branch's upstream
    /// does.
    var words: String? {
        bookmark.map { "\($0.distance) past \($0.name)" }
    }

    /// What VoiceOver calls the row's first part.
    var spokenName: String {
        let change = change.map { "Change \($0.letters), " } ?? "Change, "
        return change + (description.isEmpty ? "no description" : description)
    }
}

/// What the Changes panel has in place of the commit box in a jj workspace:
/// why there's nothing to stage, and what to run instead, until Roga runs jj
/// itself.
struct NothingToStage: View {
    let change: ShownChangeID?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("jj has no staging area.")
                .fontWeight(.medium)
            Text("Edits go into \(changeName) as files are saved, so there's nothing to stage. Run \(Text("jj commit").monospaced()) to describe this change and start the next one.")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .textSelection(.enabled)
    }

    private var changeName: Text {
        if let change {
            Text(change.letters).monospaced()
        } else {
            Text("the working copy's change")
        }
    }
}
