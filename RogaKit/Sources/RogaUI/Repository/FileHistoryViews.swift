import AgentEngine
import AppKit
import DiffUI
import GitCore
import IconUI
import MenuUI
import RepositoryEngine
import SwiftUI

/// The strip over history while it shows a file's history: which file, with a
/// button that goes back to all of history, as Escape in history does, where
/// the file has been, and the git command that lists its history.
struct FileScopeBar: View {
    let scope: FileScope
    let leave: () -> Void
    @Environment(\.isJJWorkspace) private var isJJ

    var body: some View {
        HStack(spacing: 8) {
            Text("History of")
                .foregroundStyle(.secondary)
                .fixedSize()
            HStack(spacing: 5) {
                Icon.fileHistory.image
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(scope.name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Button("Show All History", icon: .x) { leave() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.icon(size: 18))
                    .help("Show All History (Escape in history)")
            }
            .padding(.leading, 7)
            .padding(.trailing, 2)
            .frame(height: 22)
            .background(Palette.selection, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize()
            Text(whereItIs)
                .foregroundStyle(scope.problem == nil ? Color.secondary : Palette.red)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(scope.problem ?? whereItIs)
            Spacer(minLength: 8)
            Text(scope.command)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .layoutPriority(-1)
        }
        .font(.system(size: 12.5))
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 32)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("History of \(scope.path)")
    }

    /// The file's folder, how many commits changed it, and where it was
    /// before it moved.
    private var whereItIs: String {
        if let problem = scope.problem { return "Can't read its history: \(problem)" }
        var parts: [String] = []
        let folder = (scope.path as NSString).deletingLastPathComponent
        if !folder.isEmpty { parts.append("in \(folder)") }
        if let versions = scope.versions {
            parts.append(RepositoryWords(isJJ: isJJ).counted(versions.count))
            if let first = scope.firstPath { parts.append("first as \(first)") }
        } else {
            parts.append("reading its history…")
        }
        return parts.joined(separator: " · ")
    }
}

/// Two words side by side on a gray strip, the one showing raised, for going
/// between a file's diff and its blame. It's in the header of whichever panel
/// shows, at the same place.
struct DiffBlameSwitch: View {
    let showing: FileScope.Showing
    var canBlame = true
    let choose: (FileScope.Showing) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment("Diff", .diff, help: showing == .diff ? "" : "Show the Diff (\(RepositoryCommands.blameShortcut.symbols))")
            segment("Blame", .blame, help: canBlame ? "Blame (\(RepositoryCommands.blameShortcut.symbols))" : "Only a file with a history has a blame")
                .disabled(!canBlame && showing != .blame)
        }
        .padding(2)
        .background(Palette.shade(light: 0.06, dark: 0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .fixedSize()
        .accessibilityElement(children: .contain)
    }

    private func segment(_ title: String, _ value: FileScope.Showing, help: String) -> some View {
        Button(title) {
            if value != showing { choose(value) }
        }
        .buttonStyle(SwitchSegmentStyle(isOn: showing == value))
        .help(help)
        .accessibilityAddTraits(showing == value ? .isSelected : [])
    }
}

private struct SwitchSegmentStyle: ButtonStyle {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(isOn ? Color.primary : Color.secondary)
            .opacity(isEnabled ? 1 : 0.4)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 20)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Palette.surface)
                        .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                }
            }
            .opacity(configuration.isPressed && !isOn ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Who last changed each line of the selected version of a file, across the
/// panels under history, because a gutter and a line of code don't both fit
/// beside the commit panel.
struct BlamePanel: View {
    let model: RepositoryModel
    let scope: FileScope
    @Binding var size: LowerPanelSize

    var body: some View {
        let blame = scope.blame
        Panel {
            HStack(spacing: 8) {
                PathTitle(path: blame.version?.file.path ?? scope.path)
                if let tag {
                    Text(tag)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        } trailing: {
            DiffBlameSwitch(showing: .blame) { model.showHistory(ofFile: scope.path, showing: $0) }
                .padding(.trailing, 4)
            LowerPanelSizeButtons(size: $size)
        } content: {
            ZStack {
                if let document = blame.document {
                    BlameText(
                        model: model,
                        blame: blame,
                        document: document,
                        topRow: blame.topRow,
                        blocks: blame.blocks,
                        selectedBlock: blame.selectedBlock,
                        litCommit: blame.litCommit
                    )
                } else if let problem = blame.problem {
                    note(problem)
                        .textSelection(.enabled)
                } else if blame.version == nil, !blame.isWaiting {
                    note(scope.versions?.isEmpty == true
                        ? model.isJJWorkspace
                            ? "No change has touched this file yet, so it has no lines to blame."
                            : "No commit has changed this file yet, so it has no lines to blame."
                        : "Select one version of the file to see who last changed each line.")
                }
                if blame.isWaiting {
                    Palette.surface
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
    }

    /// Which version shows, and that git is still placing its lines.
    private var tag: String? {
        let blame = scope.blame
        guard let version = blame.version else { return nil }
        // A jj workspace names the change, and its working copy (decision 143).
        let which = version.commit.map { "at \(model.shortName(of: $0))" }
            ?? (model.isJJWorkspace ? "in the working copy" : "with uncommitted changes")
        return blame.document != nil && !blame.isComplete && blame.problem == nil ? "\(which) · blaming…" : which
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(20)
    }
}

/// A file's path in a panel's header: its folder in gray, then its name.
private struct PathTitle: View {
    let path: String

    var body: some View {
        let folder = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        (Text(folder.isEmpty ? "" : folder + "/").foregroundStyle(.secondary) + Text(name))
            .font(.system(size: 12.5))
            .lineLimit(1)
            .truncationMode(.head)
            .help(path)
    }
}

/// Places the AppKit blame view in SwiftUI, and opens a block's popover.
private struct BlameText: NSViewRepresentable {
    let model: RepositoryModel
    let blame: FileBlame
    let document: DiffDocument
    let topRow: Int?
    let blocks: [BlameBlock]
    let selectedBlock: Int?
    let litCommit: ObjectID??

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model, blame: blame)
    }

    func makeNSView(context: Context) -> NSView {
        context.coordinator.controller.view
    }

    func updateNSView(_ view: NSView, context: Context) {
        let controller = context.coordinator.controller
        context.coordinator.blame = blame
        controller.show(document, topRow: topRow)
        if controller.blocks != blocks { controller.blocks = blocks }
        if controller.selectedBlock != selectedBlock { controller.selectedBlock = selectedBlock }
        if controller.litCommit != litCommit { controller.litCommit = litCommit }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.popover?.close()
        coordinator.model.light(commit: nil)
    }

    final class Coordinator: NSObject, NSPopoverDelegate {
        let controller = BlameTextController()
        let model: RepositoryModel
        var blame: FileBlame
        var popover: NSPopover?

        init(model: RepositoryModel, blame: FileBlame) {
            self.model = model
            self.blame = blame
            super.init()
            controller.pointedAtBlock = { [unowned self] index in
                // While a block's popover is open, its commit stays lit.
                guard popover == nil else { return }
                let blocks = controller.blocks
                model.light(commit: index.flatMap { blocks.indices.contains($0) ? .some(blocks[$0].commit) : nil })
            }
            controller.clickedBlock = { [unowned self] index, view, rect in
                open(index, from: view, at: rect)
            }
        }

        /// Opens a block's popover beside it, with the commit's whole message
        /// and what can be done from there.
        private func open(_ index: Int, from view: NSView, at rect: NSRect) {
            popover?.close()
            let blocks = controller.blocks
            guard blocks.indices.contains(index) else { return }
            let block = blocks[index]
            // Lines nobody has committed have no commit to say anything about.
            guard let commit = block.commit else { return }
            blame.selectedBlock = index
            // Its row in history lights up, as it does while the pointer is over it.
            model.light(commit: .some(commit))
            let close = { [weak self] in self?.popover?.close() }
            let content = BlamePopover(
                block: block,
                commit: blame.commits[commit],
                agent: blame.agents[commit],
                path: blame.version?.file.path,
                sourcePath: blame.ranges.first { $0.lines.contains(block.rows.lowerBound + 1) }?.path,
                session: model.session,
                canBlameBefore: model.rowBefore(block) != nil,
                blameBefore: { [weak self] in
                    close()
                    guard let self else { return }
                    model.blameBefore(block, topRow: controller.topRow)
                },
                showCommit: { [weak self] in
                    close()
                    self?.model.showCommit(commit)
                }
            )
            let hosting = NSHostingController(rootView: content)
            // The popover follows the content's size, which grows once the
            // commit's whole message has been read.
            hosting.sizingOptions = .preferredContentSize
            let popover = NSPopover()
            popover.behavior = .transient
            popover.animates = false
            popover.delegate = self
            popover.contentViewController = hosting
            popover.show(relativeTo: rect, of: view, preferredEdge: .maxX)
            self.popover = popover
        }

        func popoverDidClose(_ notification: Notification) {
            if (notification.object as? NSPopover) === popover {
                popover = nil
                blame.selectedBlock = nil
                model.light(commit: nil)
            }
        }
    }
}

/// What a block of a blame says about its commit, once clicked: its whole
/// message, its author and the agent that helped, when it was written, its
/// hash and lines, and the commands that go from there.
struct BlamePopover: View {
    let block: BlameBlock
    let commit: BlameCommit?
    let agent: AgentKind?
    /// The path of the version showing.
    let path: String?
    /// The path the lines had in the commit.
    let sourcePath: String?
    let session: RepositorySession
    let canBlameBefore: Bool
    let blameBefore: () -> Void
    let showCommit: () -> Void
    @State private var info: CommitInfo?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(info?.subject ?? commit?.summary ?? block.subject)
                    .font(.system(size: 13, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let body = info?.body, !body.isEmpty {
                    Text(Self.unwrapped(body))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.top, 12)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 4) {
                row("Author") {
                    HStack(spacing: 6) {
                        Text(commit?.author ?? block.author)
                        if let agent {
                            // The agent's icon says which (decision 161).
                            Text("with \(agent.icon.image)")
                                .foregroundStyle(.secondary)
                                .help("With \(agent.shortName)")
                                .accessibilityLabel("with \(agent.shortName)")
                        }
                    }
                }
                row("Date") { Text(date) }
                row("Commit") {
                    Text(commit?.id?.hex.prefix(12) ?? "")
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                }
                row("Lines") { Text(lines) }
                if let sourcePath, let path, sourcePath != path {
                    row("File") {
                        Text("was \(sourcePath)")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 8)
            Rectangle()
                .fill(Palette.separator)
                .frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                if canBlameBefore {
                    Button("Blame before this change", action: blameBefore)
                        .buttonStyle(PopoverCommandStyle())
                }
                Button("Show commit", action: showCommit)
                    .buttonStyle(PopoverCommandStyle())
            }
            .padding(6)
        }
        .frame(width: 340, alignment: .leading)
        .task {
            guard let id = commit?.id else { return }
            info = (try? await session.commits([id]))?.first ?? nil
        }
    }

    /// A message's body with the lines of each paragraph joined, since git
    /// messages are wrapped for a terminal and the popover is narrower. A line
    /// that starts a list item, or is indented, stays on its own.
    static func unwrapped(_ body: String) -> String {
        var result = ""
        var previousWasBlank = true
        for line in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                if !previousWasBlank { result += "\n\n" }
                previousWasBlank = true
                continue
            }
            let startsItem = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.first?.isNumber == true || line.first == " " || line.first == "\t"
            if !previousWasBlank { result += startsItem ? "\n" : " " }
            result += startsItem ? String(line) : trimmed
            previousWasBlank = false
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func row(_ title: String, @ViewBuilder value: () -> some View) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            value()
        }
    }

    private var date: String {
        guard let time = commit?.authorTime else { return block.date }
        return Date(timeIntervalSince1970: TimeInterval(time)).formatted(date: .abbreviated, time: .shortened)
    }

    /// Which lines, counting from 1.
    private var lines: String {
        let first = block.rows.lowerBound + 1
        return block.rows.count == 1 ? "\(first)" : "\(first)–\(block.rows.upperBound)"
    }
}

/// A command in a popover's list: its words on a row that fills with gray
/// under the pointer, as a menu's do.
private struct PopoverCommandStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PopoverCommandRow(isPressed: configuration.isPressed) {
            configuration.label
        }
    }
}

private struct PopoverCommandRow<Label: View>: View {
    let isPressed: Bool
    @ViewBuilder var label: Label
    @State private var isHovering = false

    var body: some View {
        label
            .font(.system(size: 13))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                isPressed ? Palette.buttonPressed : isHovering ? Palette.buttonHover : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }
}

extension RepositoryModel {
    /// What right-clicking a file's row in the panels offers: its history and
    /// blame, and where it is on disk.
    func fileMenu(for file: DiffFile) -> [RefMenu.Entry] {
        let hasHistory = !file.isSubmodule && file.status != .deleted && file.status != .untracked
        let url = URL(filePath: worktree).appending(path: file.path)
        let exists = FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        return [
            .command(
                "Show history of this file",
                isEnabled: hasHistory,
                shortcut: RefMenu.Shortcut("h", modifiers: [.shift, .command])
            ) { [weak self] in
                self?.showHistory(ofFile: file.path, showing: .diff)
            },
            .command(
                "Blame",
                isEnabled: hasHistory,
                shortcut: RefMenu.Shortcut("b", modifiers: [.option, .command])
            ) { [weak self] in
                self?.showHistory(ofFile: file.path, showing: .blame)
            },
            .divider,
            .command("Show in Finder", isEnabled: exists) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            },
            .command("Copy path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file.path, forType: .string)
            },
        ]
    }
}

extension EnvironmentValues {
    /// What right-clicking a file's row in the panels offers, or nil for no menu.
    @Entry var fileMenu: ((DiffFile) -> [RefMenu.Entry])? = nil
    /// What right-clicking a folder's row offers, by the folder's path, or nil
    /// for no menu, as in a commit's files.
    @Entry var folderMenu: ((String) -> [RefMenu.Entry])? = nil
}
