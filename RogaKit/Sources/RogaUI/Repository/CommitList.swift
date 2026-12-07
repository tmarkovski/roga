import AppKit
import GitCore
import HistoryUI
import SwiftUI

/// Places the AppKit commit list in SwiftUI (decision 7). The list reads
/// rows from the model itself, and SwiftUI only tells it when history or the
/// selected row has changed.
struct CommitList: NSViewRepresentable {
    let model: RepositoryModel
    /// The model's history version, so that SwiftUI updates the list when it
    /// changes.
    let version: Int
    /// The model's selected rows, which are set from outside the list when a
    /// new history puts the commit in another row, or when the commit panel
    /// goes to a parent, or when a branch is reviewed.
    let selectedRows: IndexSet
    /// Shows one of the repository's worktrees in the window, by its folder,
    /// with a commit selected in it.
    let showWorktree: (String, ObjectID?) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.controller.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.showWorktree = showWorktree
        context.coordinator.show(version, selecting: selectedRows)
    }

    final class Coordinator {
        let controller: CommitTableController
        var showWorktree: (String, ObjectID?) -> Void = { _, _ in }
        private var shownVersion: Int?

        init(model: RepositoryModel) {
            controller = CommitTableController(source: CommitTableController.Source(
                count: { model.rowCount },
                content: { model.rowContent($0) },
                loadText: { await model.loadText(for: $0) },
                selectRows: { model.selectRows($0) }
            ))
            // The window builds a new list each time it shows the worktree, and
            // a list that's gone shows nothing.
            model.rowsInView = { [weak controller = self.controller] in controller?.rowsInView ?? 0..<0 }
            controller.source.checkOut = { [unowned self] badge in
                model.checkOut(badge) { [unowned self] in showWorktree($0, $1) }
            }
            controller.source.goToRow = { [unowned self] row in
                model.goToRow(row) { [unowned self] in showWorktree($0, $1) }
            }
            controller.source.menuEntries = { [unowned self] row, badge in
                model.menuEntries(forRow: row, badge: badge) { [unowned self] in showWorktree($0, $1) }
            }
            controller.source.pointAtRow = { row in model.pointAt(row: row) }
            controller.source.resolveConflict = { row in model.resolveConflict(atRow: row) }
            controller.source.cancel = { model.leaveFileScope() }
        }

        func show(_ version: Int, selecting rows: IndexSet) {
            if version != shownVersion {
                shownVersion = version
                controller.reloadData()
            }
            controller.select(rows: rows)
        }
    }
}
