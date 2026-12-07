import GitCore
import RepositoryEngine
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

/// git's words for what a repository has, or jj's in a jj workspace
/// (decision 143): a change where git has a commit, a commit ID where it has
/// a hash, a bookmark where it has a branch, and `name@remote` where it has
/// `remote/name`.
nonisolated struct RepositoryWords: Equatable, Sendable {
    var isJJ: Bool

    var commit: String { isJJ ? "change" : "commit" }
    var commits: String { isJJ ? "changes" : "commits" }
    /// As a title, as in `3 Changes`.
    var commitsTitle: String { isJJ ? "Changes" : "Commits" }
    /// How many, as in `1 change` or `12 commits`.
    func counted(_ count: Int) -> String {
        "\(count.formatted()) \(count == 1 ? commit : commits)"
    }
    var branch: String { isJJ ? "bookmark" : "branch" }
    var branches: String { isJJ ? "bookmarks" : "branches" }
    /// Copies the full hash, which jj calls the commit ID.
    var copyHash: String { isJJ ? "Copy Commit ID" : "Copy Commit Hash" }
    var swap: String { isJJ ? "Swap Changes" : "Swap Commits" }
    /// What a commit's message is called, as a title.
    var messageTitle: String { isJJ ? "Description" : "Commit Message" }

    /// A ref by the name its kind goes by: `x@origin` in jj, `origin/x` in git.
    func name(of ref: String) -> String {
        isJJ ? Ref.jjName(ref) : Ref.shortName(ref)
    }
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

/// What the top of the message box says in a jj workspace whose working copy
/// another workspace has rewritten under it: jj has moved the working copy,
/// but not the files on disk, and refuses to run here until they're updated
/// (decision 142).
struct StaleWorkingCopy: View {
    let canUpdate: Bool
    let update: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This working copy is stale")
                .font(.system(size: 12, weight: .semibold))
            Text("Another workspace rewrote the change it's on, so jj won't run here until the files are updated. Edits made here stay on top.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Update Working Copy", action: update)
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(canUpdate ? Palette.action : Color.secondary)
                .disabled(!canUpdate)
                .help("jj workspace update-stale")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.selection, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// A push the branch row offers in a jj workspace, for the nearest bookmark
/// behind the working copy: as it is, or moved up to the working copy's
/// parent first, which is where `jj commit` leaves what it described
/// (decision 142).
nonisolated struct JJPushChoice: Equatable, Sendable, Identifiable {
    /// What its menu item says, in sentence case.
    var title: String
    var push: JJPush

    var id: [String] { push.shownCommands }

    /// What its tooltip says: the commands it runs.
    var help: String { push.shownCommands.joined(separator: "\n") }
}
