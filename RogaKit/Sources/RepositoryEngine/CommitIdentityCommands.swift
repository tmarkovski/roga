import Foundation
import GitCore
import GitRunner

/// Reads who a repository's commits go out as, and changes it, with `git
/// config` alone (decision 103), or in a jj repository with `jj config set`
/// (decision 162). Roga keeps no profiles, so the command line and Roga
/// always agree.
public enum CommitIdentityCommands {
    /// What a change is written with: `git config`, or `jj config` in a jj
    /// repository, since jj reads none of git's settings.
    public enum Tool: Sendable, Hashable {
        case git
        case jj

        /// The tool that writes an identity's settings.
        public init(_ identity: CommitIdentity) {
            self = identity.isJJ ? .jj : .git
        }

        /// The command's name, as it's typed.
        public var name: String {
            switch self {
            case .git: "git"
            case .jj: "jj"
            }
        }
    }

    /// Where a change is written: the repository's own config, which is
    /// shared by all its worktrees or workspaces, or the user's config,
    /// which every repository that doesn't set its own reads.
    public enum Place: Sendable, Hashable {
        case repository
        case everyRepository

        func option(for tool: Tool) -> String {
            switch (self, tool) {
            case (.repository, .git): "--local"
            case (.everyRepository, .git): "--global"
            case (.repository, .jj): "--repo"
            case (.everyRepository, .jj): "--user"
            }
        }
    }

    /// The settings the identity popover changes, by git's keys.
    public enum Key: String, Sendable, Hashable, CaseIterable {
        case name = "user.name"
        case email = "user.email"
        case signsCommits = "commit.gpgsign"
        case signingFormat = "gpg.format"
        case signingKey = "user.signingkey"

        /// The key in a tool's config.
        public func name(for tool: Tool) -> String {
            guard tool == .jj else { return rawValue }
            return switch self {
            case .name, .email: rawValue
            case .signsCommits: "signing.behavior"
            case .signingFormat: "signing.backend"
            case .signingKey: "signing.key"
            }
        }

        /// A value as git writes it, as jj writes it: signing on is `own`,
        /// which signs the changes you make, and off is `drop`, which signs
        /// none, as git doesn't sign a commit it rebases while signing is
        /// off. A format is the program that signs it, and an SSH key that's
        /// only in an agent is the key alone, without git's `key::`.
        public func jjValue(_ value: String) -> String {
            switch self {
            case .name, .email: value
            case .signsCommits: CommitIdentity.isTrue(value) ? "own" : "drop"
            case .signingFormat: CommitIdentity.SigningFormat(rawValue: value.lowercased())?.jjBackend ?? value
            case .signingKey: value.hasPrefix("key::") ? String(value.dropFirst("key::".count)) : value
            }
        }
    }

    /// One change to a setting, in one place.
    public struct Change: Sendable, Hashable {
        public enum Action: Sendable, Hashable {
            case set(String)
            /// Removes the setting from its place, which lets whatever comes
            /// before it count, such as the global value once the
            /// repository's own is gone.
            case unset
        }

        public var key: Key
        /// The value as git writes it, whatever the tool.
        public var action: Action
        public var place: Place
        public var tool: Tool

        public static func set(_ key: Key, _ value: String, in place: Place, tool: Tool = .git) -> Change {
            Change(key: key, action: .set(value), place: place, tool: tool)
        }

        public static func unset(_ key: Key, in place: Place, tool: Tool = .git) -> Change {
            Change(key: key, action: .unset, place: place, tool: tool)
        }

        /// What it runs, by its arguments after `git` or `jj`.
        public var arguments: [String] {
            let option = place.option(for: tool)
            let name = key.name(for: tool)
            switch (action, tool) {
            case (.set(let value), .git): return ["config", option, name, value]
            case (.unset, .git): return ["config", option, "--unset", name]
            case (.set(let value), .jj): return ["config", "set", option, name, CommitIdentityCommands.tomlValue(key.jjValue(value))]
            case (.unset, .jj): return ["config", "unset", option, name]
            }
        }
    }

    /// A value as `jj config set` needs it. jj reads a value as TOML when it
    /// can, and as a string when it can't, so a key ID such as `0x4ED5`
    /// would be a number and `true` a boolean. Those are quoted as a TOML
    /// string. The rest, such as a name, an email, a path or a backend, stay
    /// as they are, since TOML can't read them.
    static func tomlValue(_ value: String) -> String {
        guard let first = value.unicodeScalars.first else { return #""""# }
        let readsAsTOML = "\"'[{+-0123456789".unicodeScalars.contains(first)
            || CharacterSet.whitespacesAndNewlines.contains(first)
            || ["true", "false", "inf", "nan"].contains(value)
        guard readsAsTOML else { return value }
        var quoted = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": quoted += "\\\""
            case "\\": quoted += "\\\\"
            case "\n": quoted += "\\n"
            case "\t": quoted += "\\t"
            case "\r": quoted += "\\r"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    quoted += String(format: "\\u%04X", scalar.value)
                } else {
                    quoted.unicodeScalars.append(scalar)
                }
            }
        }
        return quoted + "\""
    }

    /// Reads the identity of the repository in `directory`, which takes about
    /// 10 milliseconds, nearly all of it starting git.
    static func read(git: Git, in directory: String) async throws -> CommitIdentity {
        var command = GitCommand(CommitIdentityParser.arguments, in: directory)
        command.successStatuses = [0, 1]
        let output = try await git.run(command).output
        do {
            return try CommitIdentityParser.parse(output)
        } catch {
            throw RepositoryError.unexpectedOutput(command, error.description)
        }
    }

    /// Reads the identity that a repository gets when it sets nothing of its
    /// own: the system's and the user's global config, with what they include
    /// for every repository. git reads it outside any repository, from `/`,
    /// so that a rule such as `includeIf "gitdir:~/work/"` doesn't apply.
    public static func readDefault(git: Git) async throws -> CommitIdentity {
        try await read(git: git, in: "/")
    }

    /// Writes changes to the user's global config, outside any repository,
    /// as Settings does. Each change's place should be `.everyRepository`.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    public static func writeGlobal(_ changes: [Change], git: Git) async throws {
        try await write(changes, git: git, directory: "/")
    }

    /// Writes each change, in order, stopping at the first one git refuses.
    /// A change that unsets what isn't set does nothing, rather than failing.
    ///
    /// - Throws: `GitError` when git refuses, which says why.
    static func write(_ changes: [Change], git: Git, directory: String) async throws {
        for change in changes {
            var command = GitCommand(change.arguments, in: directory)
            if change.action == .unset {
                // git exits with 5 when the setting isn't there to remove.
                command.successStatuses = [0, 5]
            }
            _ = try await git.run(command)
        }
    }
}

extension RepositorySession {
    /// Who the repository's commits go out as, read in the git directory that
    /// every worktree shares (decision 103). In a jj repository it's who jj
    /// makes changes as, read in jj's first workspace, since Roga changes a jj
    /// workspace through jj (decision 142).
    ///
    /// - Throws: `JJUnavailable` in a jj repository without a jj Roga can run.
    @concurrent
    public nonisolated func identity() async throws -> CommitIdentity {
        if let reader = try await jjConfigReader() { return try await reader.identity() }
        return try await CommitIdentityCommands.read(git: git, in: location.commonDirectory)
    }

    /// A reader in jj's first workspace, whose config every workspace reads,
    /// or nil in a repository jj doesn't share.
    ///
    /// - Throws: `JJUnavailable` in a jj repository without a jj Roga can run.
    nonisolated func jjConfigReader() async throws -> JJReader? {
        guard let jjRepository = location.jjRepository else { return nil }
        // `<folder>/.jj/repo`
        let folder = ((jjRepository as NSString).deletingLastPathComponent as NSString).deletingLastPathComponent
        guard let reader = await jjAccess?.reader(in: folder) else { throw JJUnavailable.notFound }
        return reader
    }

    /// Checks a commit's signature with gpg or ssh-keygen, as git's config
    /// says to (decision 104). It takes from a few milliseconds to a second,
    /// so only the commit the panels show is checked.
    ///
    /// - Throws: `GitError` when git can't read the commit.
    @concurrent
    public nonisolated func checkSignature(of commit: ObjectID) async throws -> SignatureCheck {
        let command = GitCommand(SignatureCheckParser.arguments(commit), in: location.commonDirectory)
        let output = try await git.run(command).output
        do {
            return try SignatureCheckParser.parse(output)
        } catch {
            throw RepositoryError.unexpectedOutput(command, error.description)
        }
    }

    /// The key that made a commit's signature, as git's `%GK` names it once
    /// it's checked, with an SSH key's public half, read from the commit's
    /// own `gpgsig` header without running gpg or ssh-keygen (decisions 109
    /// and 116). It's nil for X.509, and when git can't read the commit.
    @concurrent
    public nonisolated func signatureKey(of commit: ObjectID) async -> SignatureKey? {
        guard let raw = try? await git.run(GitCommand(["cat-file", "commit", commit.hex], in: location.commonDirectory)).output else { return nil }
        return CommitSignatureParser.signatureKey(inCommit: String(decoding: raw, as: UTF8.self))
    }

    /// Changes who the repository's commits go out as, in its own config or
    /// in the user's global config, in order, with jj's config in a jj
    /// repository (decision 162).
    ///
    /// - Throws: `GitError` or `JJError` when git or jj refuses, which says
    ///   why.
    @concurrent
    public nonisolated func changeIdentity(_ changes: [CommitIdentityCommands.Change]) async throws {
        if let reader = try await jjConfigReader() { return try await reader.changeConfig(changes) }
        try await CommitIdentityCommands.write(changes, git: git, directory: location.commonDirectory)
    }
}
