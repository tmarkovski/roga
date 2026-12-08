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

    /// Opens jj's operation log and reads it.
    func showOperationLog() {
        guard isJJRepository else { return }
        operationLog = .loading
        readingOperationLog = Task {
            do {
                let operations = try await session.jjOperations(in: worktree, limit: Self.operationLogLimit)
                guard operationLog != nil else { return }
                if let operations {
                    // jj's first operation did nothing and has no command,
                    // and its time is 1970, so the log leaves it out.
                    operationLog = .loaded(operations.filter { !$0.isRoot })
                } else {
                    operationLog = .failed(Self.jjMissing(await session.jjLookup()))
                }
            } catch {
                guard operationLog != nil else { return }
                operationLog = .failed(String(describing: error))
            }
        }
    }

    /// Whether an operation can be reverted from the log now: one that did
    /// something, while nothing else runs in this workspace and it isn't
    /// stale (decision 142). A snapshot only recorded files as they were, and
    /// jj's first operation has nothing before it.
    func canRevert(_ operation: JJOperation) -> Bool {
        isJJWorkspace && !operation.isSnapshot && !operation.isRoot && jjEdits.canRun && !workspaceIsStale
    }

    /// Closes the log and takes an operation back with a new one, which the
    /// log then has at the top, so that reverting that brings it back.
    func revert(_ operation: JJOperation) {
        guard canRevert(operation) else { return }
        operationLog = nil
        readingOperationLog?.cancel()
        jjEdits.run(.revert(operation: operation.id), .revert)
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
/// workspace, and what it did (decision 141). In a jj workspace, an
/// operation's row has Revert while the pointer is on it (decision 142).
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
                        OperationRow(
                            operation: operation,
                            canRevert: model.canRevert(operation),
                            showsRevert: model.isJJWorkspace && !operation.isSnapshot && !operation.isRoot
                        ) { [weak model] in model?.revert(operation) }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// One operation: what it did, then when, where and the command that ran it.
/// Snapshots, which jj records before most commands, are in gray. Revert
/// shows at the row's end while the pointer is on it.
private struct OperationRow: View {
    let operation: JJOperation
    let canRevert: Bool
    let showsRevert: Bool
    let revert: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            details
            if showsRevert {
                Button("Revert", action: revert)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(canRevert ? Palette.action : Color.secondary)
                    .disabled(!canRevert)
                    .opacity(isHovering ? 1 : 0)
                    .help("jj op revert \(operation.id.prefix(12))")
                    .accessibilityLabel("Revert \(operation.description)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }

    private var details: some View {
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
                    Text(JJOperation.shownCommand(command))
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(operation.ended.formatted(date: .abbreviated, time: .standard))
        .textSelection(.enabled)
    }
}

extension JJOperation {
    /// Whether this is jj's first operation, which every repository has, and
    /// which has nothing before it to go back to.
    var isRoot: Bool { id.allSatisfy { $0 == "0" } }

    /// A command as the log shows it, without the options Roga adds to every
    /// jj it runs, which say nothing about what it did (decision 142), and
    /// with each file by its path, as someone would type it, rather than as
    /// the `root-file:"…"` Roga names it by. jj records each word quoted as a
    /// shell would need it, as in `'--color=never'`.
    static func shownCommand(_ command: String) -> String {
        var shown = command
        let end = #"(?=\s|$)"#
        let patterns = [
            #" '?--config-file'? ('[^']*'|"[^"]*"|\S+)"#,
            // The git a push runs.
            #" '?--config'? ('git\.executable-path=[^']*'|"git\.executable-path=[^"]*"|git\.executable-path=\S+)"#,
            #" '?--tool'? '?roga'?"# + end,
            #" '?--no-pager'?"# + end,
            #" '?--color[= ]never'?"# + end,
        ]
        for pattern in patterns {
            shown = shown.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        // As jj records it, in single quotes, with an apostrophe as `\'`.
        let fileset = /'root-file:"((?:[^"\\]|\\.)*)"'/
        return shown.replacing(fileset) { match in
            ShellQuoting.quoted(filesetPath(String(match.output.1)))
        }
    }

    /// The path inside a `root-file:"…"`, with the escapes Roga writes there
    /// (`\"`, `\\` and `\x` with two hex digits) and jj's `\'` undone.
    static func filesetPath(_ text: String) -> String {
        var path = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\\", let next = scalars.next() else {
                path.append(scalar)
                continue
            }
            if next == "x", let high = scalars.next(), let low = scalars.next(),
               let value = UInt32(String(high) + String(low), radix: 16), let escaped = Unicode.Scalar(value) {
                path.append(escaped)
            } else {
                path.append(next)
            }
        }
        return String(path)
    }
}
