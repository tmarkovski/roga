import Darwin
import Foundation
import SwiftUI
import Testing
import TestSupport
@testable import RogaUI

/// Settings › General › Command-line tool (decision 172): which folder Install
/// links `roga` into, what it finds already in `PATH`, and the links it makes
/// and removes. Every folder is a temporary one, standing in for the home
/// folder and for `/usr/local/bin`, so no test reads or changes the user's own.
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
        #expect(status == .notInstalled(.init(folder: mac.home + "/.local/bin", needsPassword: false)))
    }

    @Test func installUsesBinInTheHomeWhenItsTheOneInPath() throws {
        let mac = try Mac()
        let status = mac.status("/usr/bin:\(mac.home)/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.home + "/bin", needsPassword: false)))
    }

    @Test func aHomeFolderThatCantBeWrittenIsPassedOver() throws {
        let mac = try Mac()
        let local = try mac.folder(mac.home + "/.local/bin")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: local)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: local) }
        let status = mac.status("\(local):\(mac.home)/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.home + "/bin", needsPassword: false)))
    }

    @Test func pathsWithATildeOrASlashAtTheEndCount() throws {
        let mac = try Mac()
        #expect(CommandLineTool.folders(in: "~/.local/bin/:/usr/bin//:relative/bin:/usr/bin", home: mac.home)
            == [mac.home + "/.local/bin", "/usr/bin"])
        let status = mac.status("~/.local/bin/:/usr/bin")
        #expect(status == .notInstalled(.init(folder: mac.home + "/.local/bin", needsPassword: false)))
    }

    @Test func withoutAHomeFolderInPathTheSystemFolderIsUsedWithoutAPasswordWhenWritable() throws {
        let mac = try Mac()
        let status = mac.status("/usr/bin:/bin:\(mac.system)")
        #expect(status == .notInstalled(.init(folder: mac.system, needsPassword: false)))
    }

    @Test func theSystemFolderAsksForAPasswordWhenItCantBeWritten() throws {
        let mac = try Mac()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: mac.system)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mac.system) }
        #expect(mac.status("/usr/bin:/bin:\(mac.system)") == .notInstalled(.init(folder: mac.system, needsPassword: true)))
        // A stock Mac may have no /usr/local/bin yet, and /usr/local is
        // root's, so making it takes a password too.
        let missing = mac.system + "/missing/bin"
        #expect(CommandLineTool.destination(folders: ["/usr/bin"], home: mac.home, systemFolder: missing)
            == .init(folder: missing, needsPassword: true))
    }

    // MARK: Finding what's there

    @Test func aLinkToThisCopyIsInstalledAndOnlyRogasOwnCanBeRemoved() throws {
        let mac = try Mac()
        let local = mac.home + "/.local/bin"
        try mac.link(local + "/roga", to: mac.helper)
        let searchPath = "/usr/bin:\(local)"
        #expect(mac.status(searchPath) == .installed(link: local + "/roga", isOwn: false, needsPassword: false))
        #expect(mac.status(searchPath, ownLink: local + "/roga") == .installed(link: local + "/roga", isOwn: true, needsPassword: false))
    }

    /// Someone who ran 0.0.19's sudo command, or has Homebrew's link, sees it
    /// as installed, with nothing to click.
    @Test func aLinkSomeoneElseMadeHasNoButton() throws {
        let mac = try Mac()
        try mac.link(mac.system + "/roga", to: mac.helper)
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .installed(link: mac.system + "/roga", isOwn: false, needsPassword: false))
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
        #expect(mac.status(mac.system) == .installed(link: mac.system + "/roga", isOwn: false, needsPassword: false))
    }

    @Test func aLinkToAnotherCopyOffersToUpdateIt() throws {
        let mac = try Mac()
        let beta = try Mac.app(at: mac.root + "/Downloads/Roga Beta.app")
        try mac.link(mac.system + "/roga", to: beta)
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .otherCopy(link: mac.system + "/roga", app: mac.root + "/Downloads/Roga Beta.app", needsPassword: false))
        let row = CommandLineTool.row(for: status, home: mac.home)
        #expect(row.action == .update(link: mac.system + "/roga", needsPassword: false))
        #expect(row.help == "\(mac.system)/roga opens the copy of Roga at \(mac.root)/Downloads/Roga Beta.app.")
    }

    /// Someone who ran 0.0.19's sudo command and then moved Roga out of
    /// Applications.
    @Test func aLinkToACopyThatWasMovedOffersToUpdateIt() throws {
        let mac = try Mac()
        try mac.link(mac.system + "/roga", to: "/Applications/Moved Away \(UUID().uuidString).app/Contents/Helpers/roga")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: mac.system)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mac.system) }
        let status = mac.status("/usr/bin:\(mac.system)")
        #expect(status == .otherCopy(link: mac.system + "/roga", app: nil, needsPassword: true))
        let row = CommandLineTool.row(for: status, home: mac.home)
        #expect(row.action?.title == "Update Link…")
        #expect(row.help == "\(mac.system)/roga opens a copy of Roga that was moved or deleted.")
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
        #expect(mac.status("\(gone):\(mac.system)") == .installed(link: mac.system + "/roga", isOwn: false, needsPassword: false))
        // A broken link to something that isn't Roga is passed over for good.
        let junk = try mac.folder(mac.root + "/junk")
        try mac.link(junk + "/roga", to: "/nowhere/roga")
        #expect(mac.status("\(junk):/usr/bin") == .notInstalled(.init(folder: mac.system, needsPassword: false)))
    }

    @Test func rogasOwnLinkOutsidePathCanStillBeRemoved() throws {
        let mac = try Mac()
        let local = mac.home + "/.local/bin"
        try mac.link(local + "/roga", to: mac.helper)
        #expect(mac.status("/usr/bin", ownLink: local + "/roga") == .installed(link: local + "/roga", isOwn: true, needsPassword: false))
        // Without it recorded, it's just a file outside PATH.
        #expect(mac.status("/usr/bin") == .notInstalled(.init(folder: mac.system, needsPassword: false)))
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
        #expect(mac.status(mac.home + "/.local/bin", ownLink: link) == .installed(link: link, isOwn: true, needsPassword: false))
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

    /// The commands the administrator dialog runs, run here as the user in
    /// temporary folders, with a quote and a space in every path.
    @Test func theAdministratorsCommandsQuoteEveryPath() throws {
        let mac = try Mac()
        let helper = try Mac.app(at: mac.root + "/It's Roga.app")
        let link = mac.root + "/a 'b' $(touch pwned)/bin/roga"
        #expect(try sh(CommandLineTool.linkCommand(helper, at: link)) == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == helper)
        #expect(!FileManager.default.fileExists(atPath: mac.root + "/pwned"))
        #expect(!FileManager.default.fileExists(atPath: "pwned"))
        // Running it again replaces the link rather than following it.
        #expect(try sh(CommandLineTool.linkCommand(mac.helper, at: link)) == 0)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == mac.helper)
        #expect(try sh(CommandLineTool.removeCommand(link)) == 0)
        #expect(!FileManager.default.fileExists(atPath: link))

        let file = try AgentTestSupport.script("exit 0", named: "roga", in: mac.system)
        #expect(try sh(CommandLineTool.removeCommand(file)) == 0)
        #expect(FileManager.default.fileExists(atPath: file))
    }

    @Test func osascriptsErrorsSayWhatWentWrong() {
        #expect(CommandLineTool.administratorResult(errorOutput: "0:110: execution error: User canceled. (-128)\n") == .cancelled)
        #expect(CommandLineTool.administratorResult(errorOutput: "0:110: execution error: ln: /usr/local/bin/roga: Read-only file system (1)\n")
            == .failed("ln: /usr/local/bin/roga: Read-only file system."))
        #expect(CommandLineTool.administratorResult(errorOutput: "") == .failed("osascript failed."))
    }

    @Test func theDialogNamesTheFolder() {
        #expect(CommandLineTool.prompt(removing: false, in: "/usr/local/bin") == "Roga wants to install the roga command in /usr/local/bin.")
        #expect(CommandLineTool.prompt(removing: true, in: "/usr/local/bin") == "Roga wants to remove the roga command from /usr/local/bin.")
    }

    // MARK: Words

    @Test func theRowSaysWhereInstallPutsTheLink() {
        let home = "/Users/someone"
        let local = CommandLineTool.row(for: .notInstalled(.init(folder: home + "/.local/bin", needsPassword: false)), home: home)
        #expect(local.help == "\(CommandLineTool.usage) Install adds a link at ~/.local/bin/roga.")
        #expect(local.action?.title == "Install")
        #expect(local.typed.contains("~/.local/bin/roga"))

        let system = CommandLineTool.row(for: .notInstalled(.init(folder: "/usr/local/bin", needsPassword: true)), home: home)
        #expect(system.help == "\(CommandLineTool.usage) Install adds a link at /usr/local/bin/roga and asks for an administrator password.")
        #expect(system.action?.title == "Install…")

        let own = CommandLineTool.row(for: .installed(link: home + "/.local/bin/roga", isOwn: true, needsPassword: false), home: home)
        #expect(own.help == "\(CommandLineTool.usage) Installed at ~/.local/bin/roga.")
        #expect(own.action == .remove(link: home + "/.local/bin/roga", needsPassword: false))
        #expect(own.action?.title == "Remove")
        let ownSystem = CommandLineTool.row(for: .installed(link: "/usr/local/bin/roga", isOwn: true, needsPassword: true), home: home)
        #expect(ownSystem.action?.title == "Remove…")
    }

    @Test func theRowTeachesBothWaysToOpenARepository() {
        #expect(CommandLineTool.usage == "Type roga in a terminal to open the repository you're in, or roga -s to open it in a window of its own without adding it to the sidebar.")
        // Wherever the command works, or will once it's installed.
        let home = "/Users/someone"
        let states: [CommandLineTool.Status] = [
            .notInstalled(.init(folder: home + "/.local/bin", needsPassword: false)),
            .installed(link: "/opt/homebrew/bin/roga", isOwn: false, needsPassword: false),
        ]
        for status in states {
            #expect(CommandLineTool.row(for: status, home: home).help.hasPrefix(CommandLineTool.usage))
        }
    }

    /// Commands and paths are in the code font, and none of them is split
    /// across two lines.
    @Test func commandsAndPathsAreInTheCodeFontOnOneLine() {
        let home = "/Users/someone"
        let row = CommandLineTool.row(for: .notInstalled(.init(folder: home + "/.local/bin", needsPassword: false)), home: home)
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
    }

    @Test func untilPathIsReadInstallWaits() {
        let row = CommandLineTool.row(for: nil)
        #expect(row.help == CommandLineTool.usage)
        #expect(row.isWaiting)
        #expect(row.action?.title == "Install")
    }

    @Test func aFailureFollowsWhatTheCommandDoes() {
        let row = CommandLineTool.row(for: .notInstalled(.init(folder: "/usr/local/bin", needsPassword: true)), failure: "Couldn't create the link: Permission denied.")
        #expect(row.help == "\(CommandLineTool.usage) Couldn't create the link: Permission denied.")
        #expect(row.action?.title == "Install…")
    }

    @Test func searchFindsTheCommandLineTool() {
        #expect(SettingsItem.commandLineTool.group == .commandLine)
        #expect(SettingsGroup.commandLine.page == .general)
        for word in ["roga", "PATH", "Install", "CLI", "command-line", "/usr/local/bin"] {
            #expect(SettingsItem.commandLineTool.matches(word), "\(word)")
        }
    }

    /// Runs a command with `sh -c`, as `do shell script` does.
    private func sh(_ command: String) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
