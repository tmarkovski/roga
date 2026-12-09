import GitCore
import IconUI
import RepositoryEngine
import SwiftUI

/// A change ID as Roga shows it: its first eight letters, as `jj log` shows
/// them, with the first few stressed, which are enough to name the change in
/// a jj command (decision 141).
nonisolated struct ShownChangeID: Hashable, Sendable {
    static let length = 8

    var letters: String
    /// How many of the letters to stress, which is none when jj wasn't asked
    /// for the change's prefix: one older than the newest 10,000, or any while
    /// jj can't be read (decision 159).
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

/// What the branch row says about the conflict a jj workspace's working copy
/// is on, or the one it's resolving (decision 145).
nonisolated enum JJConflictLine: Equatable, Sendable {
    /// Conflict from the change where it starts, and how many changes it
    /// takes in under the working copy, with Resolve… when it can start.
    case conflict(start: ShownChangeID, changes: Int, canResolve: Bool)
    /// Resolving the conflict that starts in a change, with Cancel.
    case resolving(start: ShownChangeID)

    var start: ShownChangeID {
        switch self {
        case .conflict(let start, _, _), .resolving(let start): start
        }
    }

    /// How many changes, after the change it starts in.
    var count: String? {
        guard case .conflict(_, let changes, _) = self else { return nil }
        return changes == 1 ? "1 change" : "\(changes.formatted()) changes"
    }

    /// What VoiceOver says of it.
    var spoken: String {
        switch self {
        case .conflict(let start, let changes, _):
            "Conflict from change \(start.letters), \(changes == 1 ? "1 change" : "\(changes) changes")"
        case .resolving(let start):
            "Resolving change \(start.letters)"
        }
    }
}

/// The conflict part of the branch row in a jj workspace: Conflict from the
/// change where it starts and how many changes it takes in, in red, with
/// Resolve…, or Resolving and the change, with Cancel (decision 145). The
/// buttons are words, as Undo is.
struct JJConflictControl: View {
    let branch: BranchModel
    let line: JJConflictLine

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                switch line {
                case .conflict:
                    Icon.warning.image
                        .font(.system(size: 15))
                    Text("Conflict from")
                        .fontWeight(.semibold)
                    ChangeIDText(change: line.start)
                    if let count = line.count {
                        Text("· \(count)")
                            .monospacedDigit()
                    }
                case .resolving:
                    Text("Resolving")
                    ChangeIDText(change: line.start)
                }
            }
            .foregroundStyle(line.isConflict ? AnyShapeStyle(Palette.red) : AnyShapeStyle(.secondary))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line.spoken)
            switch line {
            case .conflict(_, _, let canResolve):
                if canResolve {
                    Button("Resolve…", action: branch.resolveJJConflict)
                        .buttonStyle(.plain)
                        .fontWeight(.medium)
                        .foregroundStyle(Palette.action)
                        .disabled(branch.isBusy)
                        .help("Start a change on \(line.start.letters) to fix the conflict in")
                        .padding(.leading, 4)
                }
            case .resolving:
                Button("Cancel", action: branch.cancelJJResolving)
                    .buttonStyle(.plain)
                    .fontWeight(.medium)
                    .foregroundStyle(Palette.action)
                    .disabled(branch.isBusy)
                    .help("Go back to where the working copy was and abandon the fix")
                    .padding(.leading, 4)
            }
        }
        .padding(.horizontal, BranchBar.partPadding)
        .frame(minHeight: BranchBar.buttonSize)
        .fixedSize()
    }
}

/// The note under a conflicted jj change's details in the change panel,
/// with Resolve… where the conflict starts (decision 145).
struct JJConflictNoteView: View {
    let note: JJConflictNote
    let model: RepositoryModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Icon.warning.image
                .foregroundStyle(Palette.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(note.text)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if note.canResolve {
                    Button("Resolve…") { model.resolveConflict(startingIn: note.startCommit) }
                        .disabled(model.branch.isBusy)
                        .help("Start a change on \(note.start.letters) to fix the conflict in")
                }
            }
        }
        .font(.system(size: 12))
    }
}

extension JJConflictLine {
    var isConflict: Bool {
        if case .conflict = self { true } else { false }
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

/// The branch row's part for a jj workspace that's stale: another workspace
/// moved its working copy without updating its files, and jj refuses to run
/// here until they're updated. It shows the tab's amber arrow and Working copy
/// stale, with Update, and comes before the conflict part, since nothing else
/// jj does can start until then (decision 163).
struct JJStaleControl: View {
    let branch: BranchModel

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                Icon.refreshCw.image
                Text("Working copy stale")
                    .fontWeight(.semibold)
            }
            .foregroundStyle(AgentColors.warn)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Working copy stale")
            .help("Another workspace changed this working copy, so jj won't run here until its files are updated.")
            Button("Update", action: branch.updateStaleWorkingCopy)
                .buttonStyle(.plain)
                .fontWeight(.medium)
                .foregroundStyle(Palette.action)
                .disabled(branch.isBusy)
                .help("jj workspace update-stale")
                .padding(.leading, 4)
        }
        .padding(.horizontal, BranchBar.partPadding)
        .frame(minHeight: BranchBar.buttonSize)
        .fixedSize()
    }
}

/// A push the branch row offers in a jj workspace, for the nearest bookmark
/// behind the working copy: as it is, or moved up to the working copy's
/// parent first, which is where `jj commit` leaves what it described
/// (decision 142).
/// Where `↑` can push a jj workspace's working-copy parent under a new
/// bookmark (decision 146).
nonisolated struct JJNewBookmark: Equatable, Sendable {
    /// The change the bookmark goes on.
    var commit: ObjectID
    /// Its change ID, as history shows it.
    var change: String
    var remote: String
    /// The bookmarks there already are. jj refuses to make one again.
    var taken: Set<String>

    func push(named name: String) -> JJPush {
        JJPush(bookmark: name, remote: remote, move: JJPush.Move(commit: commit), createsBookmark: true)
    }
}

/// Where New bookmark here… makes a bookmark, from a change's menu in a jj
/// workspace, on any change, the trunk's too. It pushes nothing, unlike
/// `↑`'s new bookmark (decision 158).
nonisolated struct JJBookmarkHere: Equatable, Sendable {
    /// The change the bookmark goes on, by the commit that was clicked, which
    /// is the one meant even when jj has more than one for the change.
    var commit: ObjectID
    /// Its change ID, as history shows it.
    var change: String
    /// The bookmarks there already are. jj refuses to make one again.
    var taken: Set<String>

    func edit(named name: String) -> JJEdit {
        .createBookmark(name, at: commit.hex)
    }

    /// The command as someone would type it, by its arguments after `jj`,
    /// with the commit shortened as `↑`'s popover has it.
    func shownArguments(named name: String) -> [String] {
        ["bookmark", "create", JJEdit.name(name), "-r", String(commit.hex.prefix(12))]
    }
}

nonisolated struct JJPushChoice: Equatable, Sendable, Identifiable {
    /// What its menu item says, in sentence case.
    var title: String
    var push: JJPush

    var id: [String] { push.shownCommands }

    /// What its tooltip says: the commands it runs.
    var help: String { push.shownCommands.joined(separator: "\n") }
}

/// What `↓` does in a jj workspace: it rebases the working copy onto the
/// trunk, which has changes the working copy doesn't (decision 148). When
/// the trunk already has the working copy, as once the pull request with its
/// change merges, a rebase would move nothing, so it starts a new change on
/// the trunk instead, as New change on the trunk's row in history does.
nonisolated struct JJPullChoice: Equatable, Sendable {
    var trunk: JJTrunk

    /// What it calls the trunk, as in `main@origin`.
    var name: String { trunk.name ?? "the trunk" }

    /// Whether it starts a new change on the trunk rather than rebasing.
    var startsNewChange: Bool { trunk.hasWorkingCopy }

    var edit: JJEdit { startsNewChange ? .newOn([trunk.revision]) : .rebase(onto: trunk.revision) }

    /// How many changes come in, which `↓` shows.
    var count: Int { trunk.missing.count }

    /// What a menu calls it: in title case in the menu bar's Workspace menu,
    /// and in sentence case in the window's. A trunk's name stays as it is.
    static func menuTitle(_ pull: JJPullChoice?, inMenuBar: Bool) -> String {
        if let pull, pull.startsNewChange {
            return (inMenuBar ? "New Change on " : "New change on ") + pull.name
        }
        return "Rebase onto " + (pull?.trunk.name ?? (inMenuBar ? "Trunk" : "trunk"))
    }

    /// What its tooltip says: what it does, and the command.
    var help: String {
        if startsNewChange {
            return "Start a new change on \(name), which already has the working copy\n\(edit.shownCommand)"
        }
        let changes = count == 1 ? "1 change" : "\(count.formatted()) changes"
        return "Rebase onto \(name), which has \(changes) the working copy doesn't\n\(edit.shownCommand)"
    }
}
