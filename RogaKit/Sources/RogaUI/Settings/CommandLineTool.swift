import Darwin
import Foundation
import GitRunner

/// The `roga` command in the user's `PATH`, which Settings › General
/// installs for a copy from the download (decisions 172 and 173). Homebrew's
/// cask links it itself.
///
/// Install links the helper, `Contents/Helpers/roga`, into the first folder of
/// `~/.local/bin`, `~/bin` and `/usr/local/bin` that's in the login shell's
/// `PATH` and can be written without a password. Without one, the link goes
/// into `~/.local/bin`, and the row gives the line that puts that folder in
/// `PATH`. Nothing runs as root, and no shell profile is edited.
///
/// Everything here reads and writes the folders it's given, so the tests
/// point it at temporary folders and never at the user's own.
nonisolated enum CommandLineTool {
    /// The command's name, and the link's.
    static let name = "roga"

    /// Where Roga keeps the path of the link it made. Remove is offered for
    /// that link only, because Homebrew's link points at the same helper, and
    /// so might one someone made by hand.
    static let linkKey = "commandLineToolLink"

    /// The folder Install tries after the ones in the user's home. A stock
    /// Mac lists it in `/etc/paths` and keeps it for root, so Install uses it
    /// only where it's writable, as Homebrew leaves it on an Intel Mac.
    static let systemFolder = "/usr/local/bin"

    /// Where Install puts the link.
    struct Destination: Hashable, Sendable {
        var folder: String
        /// Whether `folder` is in the login shell's `PATH`, so that a new
        /// terminal finds `roga` once the link is there.
        var isOnPath: Bool

        var link: String {
            (folder as NSString).appendingPathComponent(CommandLineTool.name)
        }
    }

    /// What `roga` in a terminal runs, as far as this copy of Roga can tell.
    enum Status: Hashable, Sendable {
        /// Nothing called `roga` in `PATH`. Install puts the link at the
        /// destination.
        case notInstalled(Destination)
        /// `roga` runs this copy's helper through the link at `link`. `isOwn`
        /// says whether it's the link Roga made, which Remove can take away.
        case installed(link: String, isOwn: Bool)
        /// The link Roga made is at `link`, in a folder that isn't in `PATH`,
        /// so a terminal doesn't find `roga` until it is.
        case offPath(link: String)
        /// `roga` is a link to another copy of Roga's helper, or to one that
        /// was moved or deleted, when `app` is nil. Update Link points it here
        /// when `canChange` says its folder can be written without a
        /// password. Otherwise only an administrator can change it.
        case otherCopy(link: String, app: String?, canChange: Bool)
        /// Another program called `roga` comes first in `PATH`, and is left
        /// alone.
        case otherProgram(path: String)
        /// macOS runs this copy from a temporary folder, as it does for an
        /// app opened where it was downloaded, so a link to it would break.
        case translocated
        /// This copy has no helper, as in a development build from before
        /// the helper's target.
        case noHelper
    }

    /// Something that went wrong while changing the link, in words for the
    /// row, after "Couldn't create the link:" or "Couldn't remove the link:".
    struct Failure: Error, Hashable, Sendable {
        var words: String
    }

    // MARK: Looking

    /// What `roga` runs now.
    ///
    /// - Parameters:
    ///   - helper: This copy's helper, or nil when it has none.
    ///   - searchPath: The login shell's `PATH`.
    ///   - home: The user's home folder.
    ///   - ownLink: The link Roga made, from `linkKey`.
    ///   - systemFolder: The folder Install tries after the ones in the home,
    ///     which the tests replace.
    static func status(
        helper: String?,
        searchPath: String,
        home: String,
        ownLink: String?,
        systemFolder: String = systemFolder
    ) -> Status {
        guard let helper else { return .noHelper }
        if helper.contains("/AppTranslocation/") { return .translocated }
        let helperRealPath = ExecutableSearch.realPath(helper)
        let folders = folders(in: searchPath, home: home)

        // A shell passes over a link that leads nowhere, so one to a copy
        // that's gone counts only when nothing else is called roga.
        var goneCopy: String?
        for folder in folders {
            let path = (folder as NSString).appendingPathComponent(name)
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            guard (info.st_mode & S_IFMT) == S_IFLNK else {
                if ExecutableSearch.isExecutableFile(path) { return .otherProgram(path: path) }
                continue
            }
            let real = realPathIfExists(path)
            if real == helperRealPath {
                return .installed(link: path, isOwn: path == ownLink)
            }
            let target = linkTarget(path)
            if let real, ExecutableSearch.isExecutableFile(real) {
                // The app as the link names it, which is how people know it,
                // and as it really is when the link goes through others.
                if let app = target.flatMap(appFolder(ofHelper:)) ?? appFolder(ofHelper: real) {
                    return .otherCopy(link: path, app: app, canChange: isWritable(folder))
                }
                return .otherProgram(path: path)
            }
            if goneCopy == nil, let target, appFolder(ofHelper: target) != nil {
                goneCopy = path
            }
        }
        if let goneCopy {
            let folder = (goneCopy as NSString).deletingLastPathComponent
            return .otherCopy(link: goneCopy, app: nil, canChange: isWritable(folder))
        }
        // The link Roga made, in a folder that isn't in PATH yet, or has
        // left it.
        if let ownLink, realPathIfExists(ownLink) == helperRealPath, isLink(ownLink) {
            return .offPath(link: ownLink)
        }
        return .notInstalled(destination(folders: folders, home: home, systemFolder: systemFolder))
    }

    /// Where Install puts the link: the first of `~/.local/bin`, `~/bin` and
    /// `systemFolder` that's in `PATH` and can be written to, or made,
    /// without a password. Without one, it's the first of the home's folders
    /// that can be, which then has to be put in `PATH`.
    static func destination(folders: [String], home: String, systemFolder: String = systemFolder) -> Destination {
        for candidate in homeFolders(home) + [systemFolder] where folders.contains(candidate) && canWrite(candidate) {
            return Destination(folder: candidate, isOnPath: true)
        }
        let folder = homeFolders(home).first(where: canWrite) ?? homeFolders(home)[0]
        return Destination(folder: folder, isOnPath: false)
    }

    /// The folders in the user's home that Install looks for in `PATH`, in
    /// the order it tries them. Claude Code's installer puts `claude` in the
    /// first.
    static func homeFolders(_ home: String) -> [String] {
        [home + "/.local/bin", home + "/bin"]
    }

    /// The absolute folders of `searchPath`, in order, each once, with a
    /// leading `~` as the home folder and no slash at the end.
    static func folders(in searchPath: String, home: String) -> [String] {
        var seen: Set<String> = []
        var folders: [String] = []
        for part in searchPath.split(separator: ":") {
            var folder = String(part)
            if folder == "~" {
                folder = home
            } else if folder.hasPrefix("~/") {
                folder = home + folder.dropFirst()
            }
            guard folder.hasPrefix("/") else { continue }
            while folder.count > 1, folder.hasSuffix("/") {
                folder.removeLast()
            }
            if seen.insert(folder).inserted { folders.append(folder) }
        }
        return folders
    }

    /// The app that `path` is the `roga` helper of, as in
    /// `/Applications/Roga.app` for `Roga.app/Contents/Helpers/roga`, or nil
    /// for any other path.
    static func appFolder(ofHelper path: String) -> String? {
        let suffix = "/Contents/Helpers/" + name
        guard path.hasSuffix(suffix) else { return nil }
        let app = String(path.dropLast(suffix.count))
        return app.hasSuffix(".app") ? app : nil
    }

    /// Whether `folder` can be written to, or, while it doesn't exist, made in
    /// the nearest folder above it that does.
    static func canWrite(_ folder: String) -> Bool {
        var path = folder
        while true {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) {
                return isFolder.boolValue && access(path, W_OK) == 0
            }
            let parent = (path as NSString).deletingLastPathComponent
            guard parent != path, !parent.isEmpty else { return false }
            path = parent
        }
    }

    private static func isWritable(_ folder: String) -> Bool {
        access(folder, W_OK) == 0
    }

    private static func isLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    /// Where the link at `path` points, made absolute from its folder.
    private static func linkTarget(_ path: String) -> String? {
        guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else { return nil }
        if target.hasPrefix("/") { return target }
        let folder = (path as NSString).deletingLastPathComponent
        return ((folder as NSString).appendingPathComponent(target) as NSString).standardizingPath
    }

    /// The real path of what `path` leads to, or nil when it leads nowhere.
    private static func realPathIfExists(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // MARK: Changing

    /// Links `helper` at `link`, in a folder this process can write to,
    /// making the folder first if it isn't there. A link that's there already
    /// is replaced only when it's a link to a copy of Roga's helper.
    ///
    /// The new link is made beside the old one and renamed over it, so that
    /// `roga` never goes missing in between.
    static func link(_ helper: String, at link: String) throws(Failure) {
        let folder = (link as NSString).deletingLastPathComponent
        if lstatExists(link), !isLinkToAHelper(link) {
            throw Failure(words: "\(abbreviated(link)) already exists.")
        }
        do {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        } catch {
            throw Failure(words: words(for: error))
        }
        let temporary = (folder as NSString).appendingPathComponent(".\(name)-\(UUID().uuidString)")
        guard symlink(helper, temporary) == 0 else {
            throw Failure(words: String(cString: strerror(errno)) + ".")
        }
        guard rename(temporary, link) == 0 else {
            let words = String(cString: strerror(errno)) + "."
            unlink(temporary)
            throw Failure(words: words)
        }
    }

    /// Removes the link at `link`, but only while it's still a link.
    static func removeLink(_ link: String) throws(Failure) {
        guard isLink(link) else { return }
        guard unlink(link) == 0 else {
            throw Failure(words: String(cString: strerror(errno)) + ".")
        }
    }

    // MARK: Commands for a terminal

    /// What puts a folder in `PATH` for a shell: a line for the shell's own
    /// file, or for fish, a command to run once.
    struct PathLine: Hashable, Sendable {
        /// The file the line goes in, as Settings writes paths, or nil when
        /// `text` is a command to run.
        var file: String?
        var text: String
    }

    /// What puts `folder` in `PATH` for `shell`, or nil for a shell other
    /// than zsh, bash and fish.
    static func pathLine(for folder: String, shell: String, home: String = Self.home) -> PathLine? {
        let inHome = folder.hasPrefix(home + "/") ? "$HOME" + folder.dropFirst(home.count) : folder
        let export = "export PATH=\"\(inHome):$PATH\""
        return switch (shell as NSString).lastPathComponent {
        case "zsh": PathLine(file: "~/.zshrc", text: export)
        case "bash": PathLine(file: "~/.bash_profile", text: export)
        case "fish": PathLine(file: nil, text: "fish_add_path " + shellWord(abbreviated(folder, home: home)))
        default: nil
        }
    }

    /// The command that points the link at `link` to `helper`, for a link
    /// in a folder only an administrator can change. Roga shows it for
    /// someone to run, and never runs it itself (decision 173).
    static func administratorCommand(linking helper: String, at link: String) -> String {
        "sudo ln -sfh \(shellWord(helper)) \(shellWord(link))"
    }

    /// `text` as one word for `sh`: as it is when nothing in it means
    /// anything to the shell, and otherwise in single quotes.
    static func shellWord(_ text: String) -> String {
        let plain = !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/._-+@%:,~".contains($0)) }
        guard plain, !text.dropFirst().contains("~") else { return quoted(text) }
        return text
    }

    /// `text` in single quotes for `sh`, which leaves everything inside as
    /// it is.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: Words

    /// The home folder as the login shell knows it: `HOME`, which Roga
    /// passes on to the shell, and which `~` in its `PATH` stands for.
    static var home: String {
        if let home = ProcessInfo.processInfo.environment["HOME"], home.hasPrefix("/") { return home }
        return NSHomeDirectory()
    }

    /// `path` with the home folder as `~`, as Settings writes paths.
    static func abbreviated(_ path: String, home: String = Self.home) -> String {
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    private static func lstatExists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private static func isLinkToAHelper(_ path: String) -> Bool {
        isLink(path) && linkTarget(path).flatMap(appFolder(ofHelper:)) != nil
    }

    private static func words(for error: any Error) -> String {
        if let error = error as? CocoaError, let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain {
            return String(cString: strerror(Int32(underlying.code))) + "."
        }
        let text = error.localizedDescription
        return text.hasSuffix(".") ? text : text + "."
    }
}
