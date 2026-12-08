import GitRunner
import RepositoryEngine
import SwiftUI

/// Names a new bookmark on a change in a jj workspace: on the working copy's
/// parent, to push it, from `↑` (decision 146), or on a change from its menu
/// in history (decision 158). jj refuses a name that's taken rather than
/// moving that bookmark, so the popover says so before anything runs.
struct NewBookmarkPopover: View {
    /// The change it goes on, by its change ID.
    let change: String
    /// What its button says, as in "Create and Push".
    let action: String
    /// What it runs for a name, each command by its arguments after `jj`.
    let commands: (String) -> [[String]]
    /// Makes the bookmark, and pushes it if that's what it's for.
    ///
    /// - Returns: Why it can't, which the popover shows.
    let create: (String) -> String?
    let close: () -> Void
    @State private var name = ""
    @State private var refusal: String?

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        NewRefForm(
            title: "New bookmark",
            subtitle: "On \(change)",
            name: $name,
            placeholder: "Bookmark name",
            action: action,
            commands: commands(trimmedName).map { .program(ProgramCommand("jj", $0)) },
            emptyNote: "Type the bookmark's name",
            refusal: refusal,
            isCreating: false,
            create: submit,
            close: close
        ) {
            EmptyView()
        }
        .onChange(of: name) { refusal = nil }
    }

    private func submit() {
        guard !trimmedName.isEmpty else { return }
        refusal = create(trimmedName)
    }
}
