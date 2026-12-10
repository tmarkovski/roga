import CoreServices
import Darwin
import Foundation

/// `roga`, `roga <path>` and `roga --standalone <path>`, typed in a terminal
/// (decision 169).
///
/// The helper finds the repository the folder is in, without git, and asks
/// LaunchServices to open the folder with the copy of Roga the helper came
/// with, which launches Roga when it isn't running. Roga gets the folder as
/// an open-documents event, as it does for `open -a Roga .` or a folder
/// dropped on its Dock icon, and a standalone window is asked for with
/// `standaloneMarker` as the event's `keyAEPropData`.
///
/// It links nothing but Foundation and CoreServices, which Foundation loads
/// anyway, because every agent hook runs the same binary.
public enum OpenCommand {
    /// What the open-documents event carries as `keyAEPropData` when the
    /// folder is for a window of its own.
    public static let standaloneMarker = "standalone"

    /// Whether the helper was run to open a folder: with no arguments, with a
    /// path, or with this command's options. The other modes are asked for
    /// with `hook` or `worktree` first, with `--version` alone, or by git
    /// with askpass's environment, and `main.swift` looks for those first.
    public static func isAsked(arguments: [String] = CommandLine.arguments) -> Bool {
        let rest = Array(arguments.dropFirst())
        return rest.first != "hook" && rest.first != "worktree" && rest != ["--version"]
    }

    /// Opens the folder the arguments name, or prints why it can't, and
    /// exits. It never returns.
    public static func main() -> Never {
        let outcome = run(
            arguments: Array(CommandLine.arguments.dropFirst()),
            currentFolder: FileManager.default.currentDirectoryPath,
            executable: HookHelper.executablePath(),
            open: launch
        )
        switch outcome {
        case .opened:
            exit(0)
        case .printedHelp:
            FileHandle.standardOutput.write(Data((usage + "\n").utf8))
            exit(0)
        case .failed(let message, let status):
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(status)
        }
    }

    /// What a run did, for tests.
    enum Outcome: Hashable {
        case opened(folder: String, app: String, standalone: Bool)
        case printedHelp
        /// The message for standard error, and the status to exit with: 2
        /// for arguments it doesn't understand, 1 for anything else.
        case failed(String, status: Int32)
    }

    /// Everything `main` does, with what it reads passed in.
    ///
    /// - Parameters:
    ///   - executable: The helper's own path, with links resolved, which
    ///     says which app it's inside.
    ///   - open: Asks LaunchServices to open the folder with the app, and
    ///     returns its status, 0 when it did.
    static func run(
        arguments: [String],
        currentFolder: String,
        executable: String?,
        open: (_ folder: String, _ app: String, _ standalone: Bool) -> OSStatus
    ) -> Outcome {
        let request: Request
        switch Request.parse(arguments) {
        case .success(let parsed): request = parsed
        case .failure(let problem): return .failed("roga: \(problem.message)\n\n\(usage)", status: 2)
        }
        guard !request.asksForHelp else { return .printedHelp }

        let path = request.path ?? "."
        guard let folder = folder(for: path, in: currentFolder) else {
            return .failed("roga: Can't find \(path).", status: 1)
        }
        guard isInRepository(folder) else {
            return .failed("roga: \(folder) isn't in a git repository.", status: 1)
        }
        guard let executable, let app = HookHelper.app(containing: executable)?.folder else {
            return .failed("roga: This copy of roga isn't inside Roga.app, so it can't open Roga.", status: 1)
        }
        let status = open(folder, app, request.standalone)
        guard status == 0 else {
            return .failed("roga: macOS couldn't open \(app) (error \(status)).", status: 1)
        }
        return .opened(folder: folder, app: app, standalone: request.standalone)
    }

    static let usage = """
        Usage: roga [--standalone] [path]

        Opens the repository that path is in, or the current folder's, in Roga.
        Roga adds it to the sidebar if it isn't there.

          -s, --standalone  Open it in a window of its own, with no sidebar,
                            and leave the sidebar's list as it is.
          -h, --help        Show this help.
        """

    // MARK: - Arguments

    /// What the command line asks for.
    struct Request: Hashable {
        var path: String?
        var standalone = false
        var asksForHelp = false

        struct Problem: Error, Hashable {
            var message: String
        }

        init(path: String? = nil, standalone: Bool = false, asksForHelp: Bool = false) {
            self.path = path
            self.standalone = standalone
            self.asksForHelp = asksForHelp
        }

        /// Reads `[-s | --standalone] [-h | --help] [--] [path]`, in any order.
        static func parse(_ arguments: [String]) -> Result<Request, Problem> {
            var request = Request()
            var optionsEnded = false
            for argument in arguments {
                if !optionsEnded, argument.hasPrefix("-"), argument != "-" {
                    switch argument {
                    case "-s", "--standalone": request.standalone = true
                    case "-h", "--help": request.asksForHelp = true
                    case "--": optionsEnded = true
                    default: return .failure(Problem(message: "Unknown option \(argument)."))
                    }
                } else if request.path == nil {
                    request.path = argument
                } else {
                    return .failure(Problem(message: "Give only one folder."))
                }
            }
            return .success(request)
        }
    }

    // MARK: - The folder

    /// The folder a path stands for, as an absolute path without `.`, `..`
    /// or a trailing slash: the path itself for a folder, and the folder it's
    /// in for a file. It's nil when nothing is there.
    static func folder(for path: String, in currentFolder: String) -> String? {
        let absolute = path.hasPrefix("/") ? path : (currentFolder as NSString).appendingPathComponent(path)
        let standardized = (absolute as NSString).standardizingPath
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized, isDirectory: &isFolder) else { return nil }
        return isFolder.boolValue ? standardized : (standardized as NSString).deletingLastPathComponent
    }

    /// Whether a folder is in a git repository, found the way git finds
    /// one: the folder or a folder above it has a `.git` that is a git
    /// directory, or is a git directory itself, as a bare repository is.
    /// A `.git` file, which a linked worktree has, names its git directory,
    /// and git refuses the folder when that isn't one, as when the main
    /// repository has moved. It's a look at files that runs no git, so that
    /// `roga` can say so before it launches anything. Roga asks git, and says
    /// in a dialog if git still refuses.
    static func isInRepository(_ folder: String) -> Bool {
        let files = FileManager.default
        var current = folder
        while true {
            let dotGit = (current as NSString).appendingPathComponent(".git")
            var isFolder: ObjCBool = false
            if files.fileExists(atPath: dotGit, isDirectory: &isFolder) {
                guard isFolder.boolValue else {
                    return gitDirectory(namedIn: dotGit).map(isGitDirectory) ?? false
                }
                if isGitDirectory(dotGit) { return true }
            }
            if isGitDirectory(current) { return true }
            let parent = (current as NSString).deletingLastPathComponent
            if parent == current || parent.isEmpty { return false }
            current = parent
        }
    }

    /// The git directory a `.git` file names in its `gitdir:` line, which
    /// may be relative to the folder the file is in.
    private static func gitDirectory(namedIn file: String) -> String? {
        guard let text = try? String(contentsOfFile: file, encoding: .utf8),
              let line = text.split(whereSeparator: \.isNewline).first,
              line.hasPrefix("gitdir:") else { return nil }
        let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        return path.isEmpty ? nil : resolve(path, from: (file as NSString).deletingLastPathComponent)
    }

    /// Whether a folder has what git looks for in a git directory: a `HEAD`
    /// file, and `objects` and `refs` folders. A linked worktree's git
    /// directory has those two in the main repository's, which its
    /// `commondir` file names.
    private static func isGitDirectory(_ folder: String) -> Bool {
        let files = FileManager.default
        let head = (try? files.attributesOfItem(atPath: (folder as NSString).appendingPathComponent("HEAD")))?[.type] as? FileAttributeType
        guard head == .typeRegular || head == .typeSymbolicLink else { return false }
        var common = folder
        if let text = try? String(contentsOfFile: (folder as NSString).appendingPathComponent("commondir"), encoding: .utf8) {
            let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty { common = resolve(path, from: folder) }
        }
        return ["objects", "refs"].allSatisfy { name in
            var isFolder: ObjCBool = false
            return files.fileExists(atPath: (common as NSString).appendingPathComponent(name), isDirectory: &isFolder) && isFolder.boolValue
        }
    }

    /// `path`, or `path` taken from `folder` when it's relative.
    private static func resolve(_ path: String, from folder: String) -> String {
        path.hasPrefix("/") ? path : ((folder as NSString).appendingPathComponent(path) as NSString).standardizingPath
    }

    // MARK: - Opening

    /// Asks LaunchServices to open `folder` with the app at `app`, and
    /// brings the app to the front. LaunchServices launches the app when it
    /// isn't running, and hands `passThruParams` to it untouched, as the
    /// open-documents event's `keyAEPropData`.
    static func launch(folder: String, app: String, standalone: Bool) -> OSStatus {
        let items = [URL(filePath: folder, directoryHint: .isDirectory)] as CFArray
        let appURL = URL(filePath: app, directoryHint: .isDirectory) as CFURL
        let marker = standalone ? NSAppleEventDescriptor(string: standaloneMarker) : nil
        return withExtendedLifetime(marker) {
            var spec = LSLaunchURLSpec(
                appURL: Unmanaged.passUnretained(appURL),
                itemURLs: Unmanaged.passUnretained(items),
                passThruParams: marker?.aeDesc,
                launchFlags: [.defaults],
                asyncRefCon: nil
            )
            return LSOpenFromURLSpec(&spec, nil)
        }
    }
}
