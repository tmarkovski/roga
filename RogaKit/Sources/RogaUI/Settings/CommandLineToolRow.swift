import AppKit
import GitRunner
import SwiftUI

nonisolated extension CommandLineTool {
    /// What the row's button does.
    enum Action: Hashable, Sendable {
        case install(Destination)
        /// Points a link to another copy, or to one that's gone, at this one.
        case update(link: String)
        /// Removes the link Roga made.
        case remove(link: String)
        /// Copies the line that puts a folder in `PATH`.
        case copyLine(String)
        /// Copies a command for someone to run in a terminal.
        case copyCommand(String)

        var title: String {
            switch self {
            case .install: "Install"
            case .update: "Update Link"
            case .remove: "Remove"
            case .copyLine: "Copy Line"
            case .copyCommand: "Copy Command"
            }
        }

        /// What a copy button puts on the pasteboard, or nil for the others.
        var copiedText: String? {
            switch self {
            case .copyLine(let text), .copyCommand(let text): text
            case .install, .update, .remove: nil
            }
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
    ///
    /// - Parameters:
    ///   - helper: This copy's helper, for the command that points a link
    ///     only an administrator can change at it.
    ///   - shell: The login shell, whose file the line that puts a folder in
    ///     `PATH` goes in.
    static func row(
        for status: Status?,
        failure: String? = nil,
        helper: String? = nil,
        shell: String = LoginShellPath.userShell,
        home: String = Self.home
    ) -> Row {
        var row = row(for: status, helper: helper, shell: shell, home: home)
        if let failure {
            row.help = usage + " " + failure
        }
        return row
    }

    private static func row(for status: Status?, helper: String?, shell: String, home: String) -> Row {
        let typed = ["roga -s", "roga", "PATH"]
        guard let status else {
            return Row(help: usage, typed: typed, action: .install(Destination(folder: "", isOnPath: true)), isWaiting: true)
        }
        switch status {
        case .notInstalled(let destination):
            let link = abbreviated(destination.link, home: home)
            guard !destination.isOnPath else {
                return Row(help: "\(usage) Install adds a link at \(link).", typed: typed + [link], action: .install(destination))
            }
            let folder = abbreviated(destination.folder, home: home)
            return Row(
                help: "\(usage) Install adds a link at \(link). \(folder) isn't on your PATH yet.",
                typed: typed + [link, folder],
                action: .install(destination)
            )
        case .installed(let link, let isOwn):
            let shown = abbreviated(link, home: home)
            return Row(help: "\(usage) Installed at \(shown).", typed: typed + [shown], action: isOwn ? .remove(link: link) : nil)
        case .offPath(let link):
            let folder = (link as NSString).deletingLastPathComponent
            let shownLink = abbreviated(link, home: home)
            let shownFolder = abbreviated(folder, home: home)
            let start = "Installed at \(shownLink), but \(shownFolder) isn't on your PATH."
            let named = typed + [shownLink, shownFolder]
            guard let line = pathLine(for: folder, shell: shell, home: home) else {
                return Row(help: "\(start) Add it to your shell's PATH, then open a new terminal.", typed: named, action: .remove(link: link))
            }
            if let file = line.file {
                return Row(
                    help: "\(start) Add this line to \(file), then open a new terminal: \(line.text)",
                    typed: named + [file, line.text],
                    action: .copyLine(line.text)
                )
            }
            return Row(help: "\(start) Run this once in a terminal: \(line.text)", typed: named + [line.text], action: .copyCommand(line.text))
        case .otherCopy(let link, let app, let canChange):
            let shown = abbreviated(link, home: home)
            let app = app.map { abbreviated($0, home: home) }
            let start = if let app {
                "\(shown) opens the copy of Roga at \(app)."
            } else {
                "\(shown) opens a copy of Roga that was moved or deleted."
            }
            let named = typed + [shown] + (app.map { [$0] } ?? [])
            if canChange {
                return Row(help: start, typed: named, action: .update(link: link))
            }
            guard let helper else { return Row(help: start, typed: named, action: nil) }
            let command = administratorCommand(linking: helper, at: link)
            return Row(
                help: "\(start) To make it open this copy, run this in a terminal: \(command)",
                typed: named + [command],
                action: .copyCommand(command)
            )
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
/// this copy of Roga, with Install, Update Link, Remove or a line to copy
/// beside it (decisions 172 and 173).
///
/// It looks again each time it shows and after each change, from the
/// login shell's `PATH` that `GitProvider` read when Roga launched, or again
/// after Rescan. While a folder still has to be put in `PATH`, the shell is
/// read again each time Roga becomes active, as it does after someone has
/// added the line in a terminal.
struct CommandLineToolRow: View {
    let item: SettingsItem
    @Environment(GitProvider.self) private var gitProvider
    /// The link Roga made, which Remove can take away.
    @AppStorage(CommandLineTool.linkKey) private var ownLink: String?
    @State private var status: CommandLineTool.Status?
    /// Why the last change didn't work, until the next one.
    @State private var failure: String?
    /// What the copy button copied last, so that it says Copied.
    @State private var copied: String?

    var body: some View {
        let row = CommandLineTool.row(for: status, failure: failure, helper: AgentProvider.bundledHelperPath)
        SettingsRow(title: item.title, help: row.help, namesControl: false) {
            Text(Self.words(row))
        } control: {
            if let action = row.action {
                Button(action.copiedText != nil && action.copiedText == copied ? "Copied" : action.title) {
                    perform(action)
                }
                .buttonStyle(.settings())
                .disabled(row.isWaiting)
            }
        }
        .task(id: gitProvider.searchPath?.path) {
            look()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if waitsForPath { gitProvider.lookAgain() }
        }
    }

    /// Whether `roga` only needs its folder in `PATH` to work.
    private var waitsForPath: Bool {
        switch status {
        case .offPath: true
        case .notInstalled(let destination): !destination.isOnPath
        default: false
        }
    }

    /// The row's words, with its commands and paths in the code font. A
    /// short one is kept on one line, so that a line doesn't end inside
    /// `roga -s`, after `~/.local/` or after the colon in `bin:$PATH`. A long
    /// command can still break between its words, or it wouldn't fit.
    static func words(_ row: CommandLineTool.Row) -> AttributedString {
        func unbroken(_ name: String) -> String {
            let joined = name.replacingOccurrences(of: "/", with: "/\u{2060}")
                .replacingOccurrences(of: "-", with: "-\u{2060}")
                .replacingOccurrences(of: ":", with: ":\u{2060}")
            return name.count > longestUnbroken ? joined : joined.replacingOccurrences(of: " ", with: "\u{00A0}")
        }
        var help = row.help
        // Longest first, so that a path isn't split up by a shorter name
        // inside it, such as roga.
        let names = row.typed.sorted { $0.count > $1.count }
        for name in names where name.contains(where: { " /-:".contains($0) }) {
            help = help.replacingOccurrences(of: name, with: unbroken(name))
        }
        return AttributedString.settingsWords(help, typedNames: names.map(unbroken))
    }

    /// The longest command or path the row keeps on one line, which fits
    /// the line that puts `~/.local/bin` in `PATH`.
    private static let longestUnbroken = 48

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

    /// The folder Install tries after the ones in the home. A debug build
    /// takes another from `ROGA_COMMAND_LINE_SYSTEM_FOLDER`, so that a test
    /// copy can try a writable or a read-only one rather than
    /// `/usr/local/bin`.
    private static var systemFolder: String {
        #if DEBUG
        if let folder = ProcessInfo.processInfo.environment["ROGA_COMMAND_LINE_SYSTEM_FOLDER"], folder.hasPrefix("/") {
            return folder
        }
        #endif
        return CommandLineTool.systemFolder
    }

    private func perform(_ action: CommandLineTool.Action) {
        if let text = action.copiedText {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = text
            return
        }
        guard let helper = AgentProvider.bundledHelperPath else { return }
        failure = nil
        do throws(CommandLineTool.Failure) {
            switch action {
            case .install(let destination):
                try CommandLineTool.link(helper, at: destination.link)
                ownLink = destination.link
            case .update(let link):
                try CommandLineTool.link(helper, at: link)
                ownLink = link
            case .remove(let link):
                try CommandLineTool.removeLink(link)
                ownLink = nil
            case .copyLine, .copyCommand:
                break
            }
        } catch {
            let lead = if case .remove = action { "Couldn't remove the link:" } else { "Couldn't create the link:" }
            failure = "\(lead) \(error.words)"
        }
        look()
    }
}
