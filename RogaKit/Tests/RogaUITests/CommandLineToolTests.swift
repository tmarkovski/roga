import Darwin
import Foundation
import SwiftUI
import Testing
import TestSupport
@testable import RogaUI

/// Settings › General › Command-line tool (decisions 172 and 173): which
/// folder Install links `roga` into, what it finds already in `PATH`, the links
/// it makes and removes, and the lines it gives for a terminal. Every folder is
/// a temporary one, standing in for the home folder and for `/usr/local/bin`,
/// so no test reads or changes the user's own.
@MainActor
@Suite(.timeLimit(.minutes(1)), .removesTemporaryFolders)
struct CommandLineToolTests {
    /// A home folder, a folder standing in for `/usr/local/bin`, and a copy
    /// of Roga with a helper, all in a new temporary folder.
    struct Mac {
        let root: String
        let home: String
        let system: String
        let helper: String

        init() throws {
            root = try AgentTestSupport.folder()
            home = root + "/home"
            system = root + "/usr-local-bin"
            try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(atPath: system, withIntermediateDirectories: true)
            helper = try Self.app(at: root + "/Applications/Roga.app")
        }

        /// Makes a copy of Roga at `app` with a helper, and returns the
        /// helper's path.
        static func app(at app: String) throws -> String {
            let helpers = app + "/Contents/Helpers"
            try FileManager.default.createDirectory(atPath: helpers, withIntermediateDirectories: true)
            return try AgentTestSupport.script("exit 0", named: "roga", in: helpers)
        }

        func status(_ searchPath: String, ownLink: String? = nil, helper: String? = nil) -> CommandLineTool.Status {
            CommandLineTool.status(
                helper: helper ?? self.helper,
                searchPath: searchPath,
                home: home,
                ownLink: ownLink,
                systemFolder: system
            )
        }

        func folder(_ path: String) throws -> String {
            try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            return path
        }

        func link(_ link: String, to target: String) throws {
            try FileManager.default.createDirectory(
                atPath: (link as NSString).deletingLastPathComponent,
                withIntermediateDirectories: true
            )
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
        }
    }

    // MARK: Choosing the folder

    @Test func installUsesTheLocalBinFolderInTheHomeFirst() throws {
        let mac = try Mac()
        // Neither folder exists yet, and ~/bin comes first in PATH.
        let status = mac.status("/usr/bin:\(mac.home)/bin:\(mac.home)/.local/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.home + "/.local/bin", isOnPath: true)))
    }

    @Test func installUsesBinInTheHomeWhenItsTheOneInPath() throws {
        let mac = try Mac()
        let status = mac.status("/usr/bin:\(mac.home)/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.home + "/bin", isOnPath: true)))
    }

    @Test func aHomeFolderThatCantBeWrittenIsPassedOver() throws {
        let mac = try Mac()
        let local = try mac.folder(mac.home + "/.local/bin")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: local)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: local) }
        let status = mac.status("\(local):\(mac.home)/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.home + "/bin", isOnPath: true)))
    }

    @Test func pathsWithATildeOrASlashAtTheEndCount() throws {
        let mac = try Mac()
        #expect(CommandLineTool.folders(in: "~/.local/bin/:/usr/bin//:relative/bin:/usr/bin", home: mac.home)
            == [mac.home + "/.local/bin", "/usr/bin"])
        let status = mac.status("~/.local/bin/:/usr/bin")
        #expect(status == .notInstalled(.init(folder: mac.home + "/.local/bin", isOnPath: true)))
    }

    /// As Homebrew leaves /usr/local/bin on an Intel Mac.
    @Test func withoutAHomeFolderInPathTheSystemFolderIsUsedWhenWritable() throws {
        let mac = try Mac()
        let status = mac.status("/usr/bin:/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.system, isOnPath: true)))
    }

    /// Nothing runs as root, so without a folder in PATH that can be written,
    /// the link goes into ~/.local/bin, which then has to be put in PATH.
    @Test func withoutAWritableFolderInPathTheLinkGoesIntoLocalBin() throws {
        let mac = try Mac()
        let offPath = CommandLineTool.Destination(folder: mac.home + "/.local/bin", isOnPath: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: mac.system)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mac.system) }
        #expect(mac.status("/usr/bin:/bin:\(mac.system)") == .notInstalled(offPath))
        // A stock Mac may have no /usr/local/bin yet, and /usr/local is
        // root's.
        let missing = mac.system + "/missing/bin"
        #expect(CommandLineTool.destination(folders: ["/usr/bin", missing], home: mac.home, systemFolder: missing) == offPath)
        // A writable system folder that isn't in PATH wouldn't work either.
        #expect(CommandLineTool.destination(folders: ["/usr/bin"], home: mac.home, systemFolder: mac.root) == offPath)
    }

    // MARK: Finding what's there

    @Test func aLinkToThisCopyIsInstalledAndOnlyRogasOwnCanBeRemoved() throws {
        let mac = try Mac()
        let local = mac.home + "/.local/bin"
        try mac.link(local + "/roga", to: mac.helper)
        let searchPath = "/usr/bin:\(local)"
        #expect(mac.status(searchPath) == .installed(link: local + "/roga", isOwn: false))
        #expect(mac.status(searchPath, ownLink: local + "/roga") == .installed(link: local + "/roga", isOwn: true))
    }

    /// Someone who ran 0.0.19's sudo command, or has Homebrew's link, sees it
    /// as installed, with nothing to click.
    @Test func aLinkSomeoneElseMadeHasNoButton() throws {
        let mac = try Mac()
        try mac.link(mac.system + "/roga", to: mac.helper)
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .installed(link: mac.system + "/roga", isOwn: false))
        let row = CommandLineTool.row(for: status, home: mac.home)
        #expect(row.action == nil)
        #expect(row.help == "\(CommandLineTool.usage) Installed at \(mac.system)/roga.")
    }

    @Test func aLinkThroughAnotherLinkToThisCopyIsInstalled() throws {
        let mac = try Mac()
        // As when /Applications is reached through a link, or the app
        // through a relative one.
        try mac.link(mac.root + "/Apps", to: mac.root + "/Applications")
        try mac.link(mac.system + "/roga", to: "../Apps/Roga.app/Contents/Helpers/roga")
        #expect(mac.status(mac.system) == .installed(link: mac.system + "/roga", isOwn: false))
    }

    @Test func aLinkToAnotherCopyOffersToUpdateIt() throws {
        let mac = try Mac()
        let beta = try Mac.app(at: mac.root + "/Downloads/Roga Beta.app")
        try mac.link(mac.system + "/roga", to: beta)
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .otherCopy(link: mac.system + "/roga", app: mac.root + "/Downloads/Roga Beta.app", canChange: true))
        let row = CommandLineTool.row(for: status, helper: mac.helper, home: mac.home)
        #expect(row.action == .update(link: mac.system + "/roga"))
        #expect(row.help == "\(mac.system)/roga opens the copy of Roga at \(mac.root)/Downloads/Roga Beta.app.")
    }

    @Test func aLinkToACopyThatWasMovedOffersToUpdateIt() throws {
        let mac = try Mac()
        try mac.link(mac.system + "/roga", to: "/Applications/Moved Away \(UUID().uuidString).app/Contents/Helpers/roga")
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .otherCopy(link: mac.system + "/roga", app: nil, canChange: true))
        let row = CommandLineTool.row(for: status, helper: mac.helper, home: mac.home)
        #expect(row.action?.title == "Update Link")
        #expect(row.help == "\(mac.system)/roga opens a copy of Roga that was moved or deleted.")
    }

    /// Someone who ran 0.0.19's sudo command and then moved Roga out of
    /// Applications. Only an administrator can change that link, so the row
    /// gives the command and leaves running it to them.
    @Test func aLinkOnlyAnAdministratorCanChangeGetsACommandToCopy() throws {
        let mac = try Mac()
        let link = mac.system + "/roga"
        try mac.link(link, to: "/Applications/Moved Away \(UUID().uuidString).app/Contents/Helpers/roga")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: mac.system)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mac.system) }
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .otherCopy(link: link, app: nil, canChange: false))
        let row = CommandLineTool.row(for: status, helper: mac.helper, home: mac.home)
        let command = CommandLineTool.administratorCommand(linking: mac.helper, at: link)
        #expect(command == "sudo ln -sfh \(CommandLineTool.shellWord(mac.helper)) \(CommandLineTool.shellWord(link))")
        #expect(row.action == .copyCommand(command))
        #expect(row.action?.title == "Copy Command")
        #expect(row.help == "\(link) opens a copy of Roga that was moved or deleted. To make it open this copy, run this in a terminal: \(command)")
        // Without a helper there's nothing to point it at.
        #expect(CommandLineTool.row(for: status, helper: nil, home: mac.home).action == nil)
    }

    @Test func anotherProgramFirstInPathIsLeftAlone() throws {
        let mac = try Mac()
        let other = try mac.folder(mac.root + "/other")
        try AgentTestSupport.script("exit 0", named: "roga", in: other)
        try mac.link(mac.system + "/roga", to: mac.helper)
        let status = mac.status("\(other):\(mac.system)")
        #expect(status == .otherProgram(path: other + "/roga"))
        let row = CommandLineTool.row(for: status, home: mac.home)
        #expect(row.action == nil)
        #expect(row.help == "Another program named roga is first in PATH: \(other)/roga.")
        // A link to some other program counts as one too.
        try FileManager.default.removeItem(atPath: other + "/roga")
        try mac.link(other + "/roga", to: "/bin/echo")
        #expect(mac.status("\(other):\(mac.system)") == .otherProgram(path: other + "/roga"))
    }

    /// A shell passes over a link that leads nowhere, and so does the row,
    /// until nothing else is called roga.
    @Test func linksThatLeadNowhereComeLast() throws {
        let mac = try Mac()
        let gone = try mac.folder(mac.root + "/gone")
        try mac.link(gone + "/roga", to: "/Applications/Gone \(UUID().uuidString).app/Contents/Helpers/roga")
        try mac.link(mac.system + "/roga", to: mac.helper)
        #expect(mac.status("\(gone):\(mac.system)") == .installed(link: mac.system + "/roga", isOwn: false))
        // A broken link to something that isn't Roga is passed over for good.
        let junk = try mac.folder(mac.root + "/junk")
        try mac.link(junk + "/roga", to: "/nowhere/roga")
        #expect(mac.status("\(junk):/usr/bin") == .notInstalled(.init(folder: mac.home + "/.local/bin", isOnPath: false)))
    }

    @Test func rogasOwnLinkOutsidePathWaitsForItsFolderInPath() throws {
        let mac = try Mac()
        let local = mac.home + "/.local/bin"
        try mac.link(local + "/roga", to: mac.helper)
        #expect(mac.status("/usr/bin", ownLink: local + "/roga") == .offPath(link: local + "/roga"))
        // Once the folder is in PATH, the command works.
        #expect(mac.status("\(local):/usr/bin", ownLink: local + "/roga") == .installed(link: local + "/roga", isOwn: true))
        // Without it recorded, it's just a file outside PATH, which Install
        // replaces.
        #expect(mac.status("/usr/bin") == .notInstalled(.init(folder: local, isOnPath: false)))
    }

    @Test func aCopyRunFromATemporaryFolderOrWithoutAHelperCantInstall() throws {
        let mac = try Mac()
        let translocated = "/private/var/folders/x/AppTranslocation/1234/d/Roga.app/Contents/Helpers/roga"
        #expect(mac.status("/usr/bin", helper: translocated) == .translocated)
        #expect(CommandLineTool.status(helper: nil, searchPath: "/usr/bin", home: mac.home, ownLink: nil) == .noHelper)
        #expect(CommandLineTool.row(for: .translocated).action == nil)
        #expect(CommandLineTool.row(for: .noHelper).action == nil)
    }

    @Test func theAppOfAHelperIsTheFolderEndingInApp() {
        #expect(CommandLineTool.appFolder(ofHelper: "/Applications/Roga.app/Contents/Helpers/roga") == "/Applications/Roga.app")
        #expect(CommandLineTool.appFolder(ofHelper: "/opt/tools/Contents/Helpers/roga") == nil)
        #expect(CommandLineTool.appFolder(ofHelper: "/Applications/Roga.app/Contents/MacOS/Roga") == nil)
    }

    // MARK: Changing the link

    @Test func linkingMakesTheFolderAndTheLink() throws {
        let mac = try Mac()
        let link = mac.home + "/.local/bin/roga"
        try CommandLineTool.link(mac.helper, at: link)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == mac.helper)
        #expect(mac.status(mac.home + "/.local/bin", ownLink: link) == .installed(link: link, isOwn: true))
        // Nothing is left behind beside it.
        #expect(try FileManager.default.contentsOfDirectory(atPath: mac.home + "/.local/bin") == ["roga"])
        try CommandLineTool.removeLink(link)
        #expect(!FileManager.default.fileExists(atPath: link))
    }

    @Test func linkingReplacesALinkToAnotherCopyButNotAFile() throws {
        let mac = try Mac()
        let link = mac.system + "/roga"
        try mac.link(link, to: "/Applications/Old.app/Contents/Helpers/roga")
        try CommandLineTool.link(mac.helper, at: link)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == mac.helper)

        try FileManager.default.removeItem(atPath: link)
        try AgentTestSupport.script("exit 0", named: "roga", in: mac.system)
        #expect(throws: CommandLineTool.Failure(words: "\(link) already exists.")) {
            try CommandLineTool.link(mac.helper, at: link)
        }
        // Remove leaves anything that isn't a link alone.
        try CommandLineTool.removeLink(link)
        #expect(FileManager.default.fileExists(atPath: link))
    }

    // MARK: Commands for a terminal

    /// The line for each shell, and that the zsh and bash one does put the
    /// folder in PATH.
    @Test func thePathLineSuitsTheShell() throws {
        let mac = try Mac()
        let local = mac.home + "/.local/bin"
        let export = #"export PATH="$HOME/.local/bin:$PATH""#
        #expect(CommandLineTool.pathLine(for: local, shell: "/bin/zsh", home: mac.home) == .init(file: "~/.zshrc", text: export))
        #expect(CommandLineTool.pathLine(for: local, shell: "/opt/homebrew/bin/bash", home: mac.home) == .init(file: "~/.bash_profile", text: export))
        #expect(CommandLineTool.pathLine(for: local, shell: "/opt/homebrew/bin/fish", home: mac.home) == .init(file: nil, text: "fish_add_path ~/.local/bin"))
        #expect(CommandLineTool.pathLine(for: local, shell: "/bin/tcsh", home: mac.home) == nil)

        try CommandLineTool.link(mac.helper, at: local + "/roga")
        let found = try sh("HOME=\(CommandLineTool.quoted(mac.home)); PATH=/usr/bin:/bin; \(export); command -v roga")
        #expect(found.status == 0)
        #expect(found.output.trimmingCharacters(in: .whitespacesAndNewlines) == local + "/roga")
    }

    /// The command for a link only an administrator can change, run here
    /// without sudo, as the user, in temporary folders with a quote and a
    /// space in every path.
    @Test func theAdministratorsCommandQuotesEveryPath() throws {
        let mac = try Mac()
        let helper = try Mac.app(at: mac.root + "/It's Roga.app")
        let link = try mac.folder(mac.root + "/a 'b' $(touch pwned)/bin") + "/roga"
        try mac.link(link, to: "/Applications/Old.app/Contents/Helpers/roga")
        let command = CommandLineTool.administratorCommand(linking: helper, at: link)
        #expect(command.hasPrefix("sudo "))
        #expect(try sh(String(command.dropFirst("sudo ".count))).status == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == helper)
        #expect(!FileManager.default.fileExists(atPath: mac.root + "/pwned"))
        #expect(!FileManager.default.fileExists(atPath: "pwned"))
    }

    @Test func aPathIsQuotedOnlyWhenTheShellWouldReadSomethingInIt() {
        #expect(CommandLineTool.shellWord("/Applications/Roga.app/Contents/Helpers/roga") == "/Applications/Roga.app/Contents/Helpers/roga")
        #expect(CommandLineTool.shellWord("~/.local/bin") == "~/.local/bin")
        #expect(CommandLineTool.shellWord("/Applications/Roga Beta.app") == "'/Applications/Roga Beta.app'")
        #expect(CommandLineTool.shellWord("/tmp/a~b") == "'/tmp/a~b'")
        #expect(CommandLineTool.shellWord("/tmp/it's") == #"'/tmp/it'\''s'"#)
        #expect(CommandLineTool.shellWord("") == "''")
    }

    // MARK: Words

    @Test func theRowSaysWhereInstallPutsTheLink() {
        let home = "/Users/someone"
        let local = CommandLineTool.row(for: .notInstalled(.init(folder: home + "/.local/bin", isOnPath: true)), home: home)
        #expect(local.help == "\(CommandLineTool.usage) Install adds a link at ~/.local/bin/roga.")
        #expect(local.action?.title == "Install")
        #expect(local.typed.contains("~/.local/bin/roga"))

        let offPath = CommandLineTool.row(for: .notInstalled(.init(folder: home + "/.local/bin", isOnPath: false)), home: home)
        #expect(offPath.help == "\(CommandLineTool.usage) Install adds a link at ~/.local/bin/roga. ~/.local/bin isn't on your PATH yet.")
        #expect(offPath.action?.title == "Install")

        let own = CommandLineTool.row(for: .installed(link: home + "/.local/bin/roga", isOwn: true), home: home)
        #expect(own.help == "\(CommandLineTool.usage) Installed at ~/.local/bin/roga.")
        #expect(own.action == .remove(link: home + "/.local/bin/roga"))
        #expect(own.action?.title == "Remove")
    }

    /// After Install puts the link in a folder that isn't in PATH, the row
    /// gives what puts it there, for the shell in use.
    @Test func aLinkOutsidePathComesWithTheLineThatPutsItThere() {
        let home = "/Users/someone"
        let link = home + "/.local/bin/roga"
        let start = "Installed at ~/.local/bin/roga, but ~/.local/bin isn't on your PATH."

        let zsh = CommandLineTool.row(for: .offPath(link: link), shell: "/bin/zsh", home: home)
        let export = #"export PATH="$HOME/.local/bin:$PATH""#
        #expect(zsh.help == "\(start) Add this line to ~/.zshrc, then open a new terminal: \(export)")
        #expect(zsh.action == .copyLine(export))
        #expect(zsh.action?.title == "Copy Line")
        #expect(zsh.action?.copiedText == export)

        let bash = CommandLineTool.row(for: .offPath(link: link), shell: "/bin/bash", home: home)
        #expect(bash.help == "\(start) Add this line to ~/.bash_profile, then open a new terminal: \(export)")

        let fish = CommandLineTool.row(for: .offPath(link: link), shell: "/opt/homebrew/bin/fish", home: home)
        #expect(fish.help == "\(start) Run this once in a terminal: fish_add_path ~/.local/bin")
        #expect(fish.action == .copyCommand("fish_add_path ~/.local/bin"))

        let other = CommandLineTool.row(for: .offPath(link: link), shell: "/bin/tcsh", home: home)
        #expect(other.help == "\(start) Add it to your shell's PATH, then open a new terminal.")
        #expect(other.action == .remove(link: link))
        #expect(other.action?.copiedText == nil)
    }

    @Test func theRowTeachesBothWaysToOpenARepository() {
        #expect(CommandLineTool.usage == "Type roga in a terminal to open the repository you're in, or roga -s to open it in a window of its own without adding it to the sidebar.")
        // Wherever the command works, or will once it's installed.
        let home = "/Users/someone"
        let states: [CommandLineTool.Status] = [
            .notInstalled(.init(folder: home + "/.local/bin", isOnPath: true)),
            .notInstalled(.init(folder: home + "/.local/bin", isOnPath: false)),
            .installed(link: "/opt/homebrew/bin/roga", isOwn: false),
        ]
        for status in states {
            #expect(CommandLineTool.row(for: status, home: home).help.hasPrefix(CommandLineTool.usage))
        }
    }

    /// Commands and paths are in the code font, and none of them is split
    /// across two lines.
    @Test func commandsAndPathsAreInTheCodeFontOnOneLine() {
        let home = "/Users/someone"
        let row = CommandLineTool.row(for: .notInstalled(.init(folder: home + "/.local/bin", isOnPath: true)), home: home)
        let words = CommandLineToolRow.words(row)
        let typed = words.runs.filter { $0.font != nil }.map { String(words[$0.range].characters) }
        #expect(typed == ["roga", "roga\u{00A0}-\u{2060}s", "~/\u{2060}.local/\u{2060}bin/\u{2060}roga"])
        // The words read the same as the help, which VoiceOver reads.
        let plain = String(words.characters).replacingOccurrences(of: "\u{2060}", with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
        #expect(plain == row.help)

        let other = CommandLineTool.row(for: .otherProgram(path: "/opt/tools/roga"), home: home)
        let otherWords = CommandLineToolRow.words(other)
        let otherTyped = otherWords.runs.filter { $0.font != nil }.map { String(otherWords[$0.range].characters) }
        #expect(otherTyped == ["roga", "PATH", "/\u{2060}opt/\u{2060}tools/\u{2060}roga"])

        // The line for PATH stays on one line too.
        let line = CommandLineToolRow.words(CommandLineTool.row(for: .offPath(link: home + "/.local/bin/roga"), shell: "/bin/zsh", home: home))
        let lineTyped = line.runs.filter { $0.font != nil }.map { String(line[$0.range].characters) }
        #expect(lineTyped.last == "export\u{00A0}PATH=\"$HOME/\u{2060}.local/\u{2060}bin:\u{2060}$PATH\"")
    }

    /// A long command can break between its words, or it wouldn't fit.
    @Test func aLongCommandBreaksBetweenItsWords() {
        let command = CommandLineTool.administratorCommand(linking: "/Applications/Roga.app/Contents/Helpers/roga", at: "/usr/local/bin/roga")
        let row = CommandLineTool.row(
            for: .otherCopy(link: "/usr/local/bin/roga", app: nil, canChange: false),
            helper: "/Applications/Roga.app/Contents/Helpers/roga",
            home: "/Users/someone"
        )
        let words = CommandLineToolRow.words(row)
        let typed = words.runs.filter { $0.font != nil }.map { String(words[$0.range].characters) }
        let shown = typed.first { $0.hasPrefix("sudo") }
        #expect(shown?.replacingOccurrences(of: "\u{2060}", with: "") == command)
        #expect(shown?.contains("\u{00A0}") == false)
        let plain = String(words.characters).replacingOccurrences(of: "\u{2060}", with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
        #expect(plain == row.help)
    }

    @Test func untilPathIsReadInstallWaits() {
        let row = CommandLineTool.row(for: nil)
        #expect(row.help == CommandLineTool.usage)
        #expect(row.isWaiting)
        #expect(row.action?.title == "Install")
    }

    @Test func aFailureFollowsWhatTheCommandDoes() {
        let row = CommandLineTool.row(for: .notInstalled(.init(folder: "/usr/local/bin", isOnPath: true)), failure: "Couldn't create the link: Permission denied.")
        #expect(row.help == "\(CommandLineTool.usage) Couldn't create the link: Permission denied.")
        #expect(row.action?.title == "Install")
    }

    @Test func searchFindsTheCommandLineTool() {
        #expect(SettingsItem.commandLineTool.group == .commandLine)
        #expect(SettingsGroup.commandLine.page == .general)
        for word in ["roga", "PATH", "Install", "CLI", "command-line", "/usr/local/bin", "Copy Line", "~/.zshrc"] {
            #expect(SettingsItem.commandLineTool.matches(word), "\(word)")
        }
    }

    /// Runs a command with `sh -c`, as a terminal would, and returns how it
    /// ended and what it printed.
    private func sh(_ command: String) throws -> (status: Int32, output: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
