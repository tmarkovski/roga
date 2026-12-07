import GitRunner
import RepositoryEngine
import SwiftUI

/// What jj's operation log has shown or is reading, while it's open
/// (decision 141).
enum OperationLog {
    case loading
    case loaded([JJOperation])
    case failed(String)
}

extension RepositoryModel {
    /// Whether the repository is one jj shares, which has an operation log.
    var isJJRepository: Bool {
        session.location.isJJ
    }

    /// The most operations the log reads, which is weeks of an agent's work.
    static let operationLogLimit = 200

    /// Opens jj's operation log and reads it. It only reads: undoing or
    /// restoring an operation needs Roga to run jj for changes, which it
    /// doesn't yet.
    func showOperationLog() {
        guard isJJRepository else { return }
        operationLog = .loading
        readingOperationLog = Task {
            do {
                let operations = try await session.jjOperations(in: worktree, limit: Self.operationLogLimit)
                guard operationLog != nil else { return }
                if let operations {
                    operationLog = .loaded(operations)
                } else {
                    operationLog = .failed(Self.jjMissing(await session.jjLookup()))
                }
            } catch {
                guard operationLog != nil else { return }
                operationLog = .failed(String(describing: error))
            }
        }
    }

    /// Why Roga can't read jj, from what looking for it found.
    private static func jjMissing(_ lookup: JJ.Lookup?) -> String {
        switch lookup {
        case .tooOld(let path, let version):
            "Roga reads jj \(JJ.minimumVersion) or later, and \(path) is \(version)."
        case .notFound, .found, nil:
            "Roga can't find jj. Install it with Homebrew, as in brew install jj, and open the log again."
        }
    }
}

/// jj's operation log, newest first: when each operation ran, in which
/// workspace, and what it did. It's read-only (decision 141).
struct OperationLogSheet: View {
    let model: RepositoryModel

    private var close: () -> Void {
        { [weak model] in model?.operationLog = nil }
    }

    var body: some View {
        DialogSheet(content: DialogContent(
            id: "operationLog",
            title: "Operation Log",
            message: "Everything jj has done in this repository, newest first, in every workspace.",
            terminal: [.program(ProgramCommand("jj", ["op", "log"]))],
            buttons: [DialogButton(title: "Done", kind: .primary, action: close)],
            dismiss: close
        )) {
            content
                .frame(width: DialogSheet<EmptyView>.width - 36, height: 320)
                .background(DialogColors.card, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    @ViewBuilder private var content: some View {
        switch model.operationLog {
        case .loading, nil:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .loaded(let operations):
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(operations) { operation in
                        OperationRow(operation: operation)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// One operation: what it did, then when, where and the command that ran it.
/// Snapshots, which jj records before most commands, are in gray.
private struct OperationRow: View {
    let operation: JJOperation

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(operation.description)
                .font(.system(size: 12.5, weight: operation.isSnapshot ? .regular : .medium))
                .foregroundStyle(operation.isSnapshot ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
            HStack(spacing: 6) {
                Text(operation.ended, format: .relative(presentation: .named))
                if let workspace = operation.workspace {
                    Text(workspace + "@")
                }
                if let command = operation.command {
                    Text(command)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(operation.ended.formatted(date: .abbreviated, time: .standard))
        .textSelection(.enabled)
    }
}
