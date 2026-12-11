import SwiftUI

nonisolated extension CommandLineTool {
    /// What the row's button does.
    enum Action: Hashable, Sendable {
        case install(Destination)
        /// Points a link to another copy, or to one that's gone, at this one.
        case update(link: String, needsPassword: Bool)
        /// Removes the link Roga made.
        case remove(link: String, needsPassword: Bool)

        var link: String {
            switch self {
            case .install(let destination): destination.link
            case .update(let link, _), .remove(let link, _): link
            }
        }

        var needsPassword: Bool {
            switch self {
            case .install(let destination): destination.needsPassword
            case .update(_, let needsPassword), .remove(_, let needsPassword): needsPassword
            }
        }

        /// The button's title, with an ellipsis when the administrator
        /// dialog asks for a password next.
        var title: String {
            let title = switch self {
            case .install: "Install"
            case .update: "Update Link"
            case .remove: "Remove"
            }
            return needsPassword ? title + "…" : title
        }
    }

    /// What the row says under its name, and what its button does.
    struct Row: Hashable {
        var help: String
        /// The names in `help` that are typed, such as paths, which the row
        /// sets in the code font.
        var typed: [String]
        /// The button's action, or nil for no button.
        var action: Action?
        /// Whether the button shows but can't be clicked yet, while the
        /// login shell's `PATH` hasn't been read.
        var isWaiting = false
    }

    /// What the row starts with while the command works, or will once it's
    /// installed: both ways to open a repository with it (decision 169).
    static let usage = "Type roga in a terminal to open the repository you're in, or roga -s to open it in a window of its own without adding it to the sidebar."

    /// What the row says and offers for `status`, which is nil until the
    /// login shell's `PATH` has been read, with `failure` after a change that
    /// didn't work.
    static func row(for status: Status?, failure: String? = nil, home: String = Self.home) -> Row {
        var row = row(for: status, home: home)
        if let failure {
            row.help = usage + " " + failure
        }
        return row
    }

    private static func row(for status: Status?, home: String) -> Row {
        let typed = ["roga -s", "roga", "PATH"]
        guard let status else {
            return Row(help: usage, typed: typed, action: .install(Destination(folder: "", needsPassword: false)), isWaiting: true)
        }
        switch status {
        case .notInstalled(let destination):
            let link = abbreviated(destination.link, home: home)
            let password = destination.needsPassword ? " and asks for an administrator password" : ""
            return Row(help: "\(usage) Install adds a link at \(link)\(password).", typed: typed + [link], action: .install(destination))
        case .installed(let link, let isOwn, let needsPassword):
            let shown = abbreviated(link, home: home)
            return Row(
                help: "\(usage) Installed at \(shown).",
                typed: typed + [shown],
                action: isOwn ? .remove(link: link, needsPassword: needsPassword) : nil
            )
        case .otherCopy(let link, let app, let needsPassword):
            let shown = abbreviated(link, home: home)
            let app = app.map { abbreviated($0, home: home) }
            let help = if let app {
                "\(shown) opens the copy of Roga at \(app)."
            } else {
                "\(shown) opens a copy of Roga that was moved or deleted."
            }
            return Row(help: help, typed: typed + [shown] + (app.map { [$0] } ?? []), action: .update(link: link, needsPassword: needsPassword))
        case .otherProgram(let path):
            let shown = abbreviated(path, home: home)
            return Row(help: "Another program named roga is first in PATH: \(shown).", typed: typed + [shown], action: nil)
        case .translocated:
            return Row(help: "To install the roga command, move Roga to Applications and open it again.", typed: typed, action: nil)
        case .noHelper:
            return Row(help: "This build doesn't include the roga helper.", typed: typed, action: nil)
        }
    }
}

/// Settings › General › Command-line tool: whether `roga` in a terminal opens
/// this copy of Roga, with Install, Update Link or Remove beside it
/// (decision 172).
///
/// It looks again each time it shows and after each change, from the
/// login shell's `PATH` that `GitProvider` read when Roga launched, or again
/// after Rescan.
struct CommandLineToolRow: View {
    let item: SettingsItem
    @Environment(GitProvider.self) private var gitProvider
    /// The link Roga made, which Remove can take away.
    @AppStorage(CommandLineTool.linkKey) private var ownLink: String?
    @State private var status: CommandLineTool.Status?
    /// Why the last change didn't work, until the next one.
    @State private var failure: String?
    @State private var isWorking = false

    var body: some View {
        let row = CommandLineTool.row(for: status, failure: failure)
        SettingsRow(title: item.title, help: row.help, namesControl: false) {
            Text(Self.words(row))
        } control: {
            if let action = row.action {
                Button(action.title) {
                    perform(action)
                }
                .buttonStyle(.settings())
                .disabled(isWorking || row.isWaiting)
            }
        }
        .task(id: gitProvider.searchPath?.path) {
            look()
        }
    }

    /// The row's words, with its commands and paths in the code font, each
    /// kept on one line, so that a line doesn't end inside `roga -s` or
    /// after `~/.local/`.
    static func words(_ row: CommandLineTool.Row) -> AttributedString {
        func unbroken(_ name: String) -> String {
            name.replacingOccurrences(of: " ", with: "\u{00A0}")
                .replacingOccurrences(of: "/", with: "/\u{2060}")
                .replacingOccurrences(of: "-", with: "-\u{2060}")
        }
        var help = row.help
        // Longest first, so that a path isn't split up by a shorter name
        // inside it, such as roga.
        let names = row.typed.sorted { $0.count > $1.count }
        for name in names where name.contains(where: { " /-".contains($0) }) {
            help = help.replacingOccurrences(of: name, with: unbroken(name))
        }
        return AttributedString.settingsWords(help, typedNames: names.map(unbroken))
    }

    private func look() {
        guard let searchPath = gitProvider.searchPath?.path else {
            status = nil
            return
        }
        status = CommandLineTool.status(
            helper: AgentProvider.bundledHelperPath,
            searchPath: searchPath,
            home: CommandLineTool.home,
            ownLink: ownLink,
            systemFolder: Self.systemFolder
        )
    }

    /// Where Install puts the link when no folder in the home is in `PATH`.
    /// A debug build takes another from `ROGA_COMMAND_LINE_SYSTEM_FOLDER`, so
    /// that a test copy can try the administrator dialog on a temporary
    /// folder rather than on `/usr/local/bin`.
    private static var systemFolder: String {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["ROGA_COMMAND_LINE_SYSTEM_FOLDER"], folder.hasPrefix("/") {
            return folder
        }
        #endif
        return CommandLineTool.systemFolder
    }

    private func perform(_ action: CommandLineTool.Action) {
        guard let helper = AgentProvider.bundledHelperPath else { return }
        failure = nil
        isWorking = true
        Task {
            defer {
                isWorking = false
                look()
            }
            let isRemoving = if case .remove = action { true } else { false }
            let lead = isRemoving ? "Couldn't remove the link:" : "Couldn't create the link:"
            let link = action.link
            if action.needsPassword {
                let folder = (link as NSString).deletingLastPathComponent
                let command = isRemoving ? CommandLineTool.removeCommand(link) : CommandLineTool.linkCommand(helper, at: link)
                switch await CommandLineTool.runAsAdministrator(command, prompt: CommandLineTool.prompt(removing: isRemoving, in: folder)) {
                case .done:
                    ownLink = isRemoving ? nil : link
                case .cancelled:
                    break
                case .failed(let words):
                    failure = "\(lead) \(words)"
                }
            } else {
                do throws(CommandLineTool.Failure) {
                    if isRemoving {
                        try CommandLineTool.removeLink(link)
                        ownLink = nil
                    } else {
                        try CommandLineTool.link(helper, at: link)
                        ownLink = link
                    }
                } catch {
                    failure = "\(lead) \(error.words)"
                }
            }
        }
    }
}
