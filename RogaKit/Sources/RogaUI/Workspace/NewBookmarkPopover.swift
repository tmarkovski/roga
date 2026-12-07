import GitRunner
import RepositoryEngine
import SwiftUI

/// Names a new bookmark on a jj workspace's working-copy parent and pushes it,
/// from `↑` (decision 146). jj refuses a name that's taken rather than moving
/// that bookmark, so the popover says so before anything runs.
struct NewBookmarkPopover: View {
    let offer: JJNewBookmark
    /// Makes the bookmark and pushes it.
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
            subtitle: "On \(offer.change)",
            name: $name,
            placeholder: "Bookmark name",
            action: "Create and Push",
            commands: offer.push(named: trimmedName).shownArguments.map { .program(ProgramCommand("jj", $0)) },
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
