import Foundation
import GitCore
import GitRunner

/// The program git signs with for each format, and whether it's on this Mac
/// (decision 108): `ssh-keygen` for SSH, `gpg` for OpenPGP and `gpgsm` for
/// X.509, or whatever git config names instead. jj signs with the same
/// programs, and its own `signing.backends` settings name others
/// (decision 162). The identity popover and
/// Settings › Git look each time they show the format, so that a format
/// whose program isn't here can't be chosen, and a program installed later
/// counts at once. Setup's Look Around shows the same with versions.
///
/// It only looks for files, as git would find them, and runs nothing but
/// `git config`, so it's quick. It doesn't run the programs to see whether
/// they work.
public enum SigningPrograms {
    /// Whose settings name the programs: git's, or jj's in a jj repository.
    public enum Source: Sendable, Hashable {
        case git
        case jj

        /// The settings that name a format's program, by the keys they're
        /// listed under, the first that's set winning.
        public func keys(_ format: CommitIdentity.SigningFormat) -> [String] {
            switch (self, format) {
            case (.git, .ssh): ["gpg.ssh.program"]
            // git reads gpg.openpgp.program, and gpg.program for the same.
            case (.git, .openPGP): ["gpg.openpgp.program", "gpg.program"]
            case (.git, .x509): ["gpg.x509.program"]
            case (.jj, .ssh): ["signing.backends.ssh.program"]
            case (.jj, .openPGP): ["signing.backends.gpg.program"]
            case (.jj, .x509): ["signing.backends.gpgsm.program"]
            }
        }
    }

    /// One format's program.
    public struct Program: Sendable, Hashable {
        public var format: CommitIdentity.SigningFormat
        /// The name or path git config gives, or git's default.
        public var named: String
        /// The setting that names it, or nil for git's default.
        public var setting: String?
        /// Where Roga found it, or nil when it isn't on this Mac.
        public var path: String?

        public init(format: CommitIdentity.SigningFormat, named: String, setting: String? = nil, path: String?) {
            self.format = format
            self.named = named
            self.setting = setting
            self.path = path
        }

        public var isFound: Bool { path != nil }

        /// What a disabled format's tooltip says, or nil when it's found.
        public var hint: String? {
            guard !isFound else { return nil }
            if let setting { return "Can't find \(named) (set by \(setting))" }
            switch format {
            case .ssh: return "Can't find ssh-keygen"
            case .openPGP: return "Install GnuPG to sign with OpenPGP"
            case .x509: return "Install GnuPG, which has gpgsm, to sign with X.509"
            }
        }

        /// What the popover says when git already signs with a format whose
        /// program isn't here, or nil when it's found.
        public var warning: String? {
            guard !isFound else { return nil }
            let what = setting.map { "\(named) (set by \($0))" } ?? named
            let install = format == .ssh || setting != nil ? "" : " Install GnuPG or use SSH."
            return "Can't find \(what). Commits will fail at signing.\(install)"
        }
    }

    /// The three formats' programs.
    public struct Found: Sendable, Hashable {
        public var ssh: Program
        public var openPGP: Program
        public var x509: Program
        /// Whose settings named them.
        public var source: Source

        public init(ssh: Program, openPGP: Program, x509: Program, source: Source = .git) {
            self.ssh = ssh
            self.openPGP = openPGP
            self.x509 = x509
            self.source = source
        }

        public subscript(format: CommitIdentity.SigningFormat) -> Program {
            switch format {
            case .ssh: ssh
            case .openPGP: openPGP
            case .x509: x509
            }
        }
    }

    /// git's own name for each format's program when config names none.
    public static func defaultName(_ format: CommitIdentity.SigningFormat) -> String {
        switch format {
        case .ssh: "ssh-keygen"
        case .openPGP: "gpg"
        case .x509: "gpgsm"
        }
    }

    /// Each format's program, as git config in `directory` names it.
    ///
    /// - Parameter programs: Has git's `PATH`, which git looks in too.
    @concurrent
    public static func find(git: Git, programs: Programs, in directory: String) async -> Found {
        find(settings: await gpgSettings(git: git, in: directory), source: .git, programs: programs)
    }

    /// Each format's program, as settings from git or jj name it, by their
    /// keys in lowercase.
    ///
    /// - Parameter programs: Has git's `PATH`, which git and jj look in too.
    public static func find(settings: [String: String], source: Source, programs: Programs) -> Found {
        func program(_ format: CommitIdentity.SigningFormat) -> Program {
            let setting = source.keys(format).first { settings[$0] != nil }
            let named = setting.flatMap { settings[$0] } ?? defaultName(format)
            let wellKnown = format == .ssh ? ["/usr/bin/" + named] : []
            let path = SigningKeys.program(named, programs: programs) ?? wellKnown.first(where: ExecutableSearch.isExecutableFile)
            return Program(format: format, named: named, setting: setting, path: path)
        }
        return Found(ssh: program(.ssh), openPGP: program(.openPGP), x509: program(.x509), source: source)
    }

    /// The version setup's Look Around shows for SSH, from the `ssh` beside
    /// `ssh-keygen`, or for OpenPGP, from `gpg --version`. X.509 shows none,
    /// since `gpgsm` comes with GnuPG.
    @concurrent
    public static func version(of program: Program, programs: Programs) async -> String? {
        guard let path = program.path else { return nil }
        switch program.format {
        case .ssh:
            let ssh = ((path as NSString).deletingLastPathComponent as NSString).appendingPathComponent("ssh")
            guard ExecutableSearch.isExecutableFile(ssh) else { return nil }
            var command = ProgramCommand(ssh, ["-V"])
            command.timeout = .seconds(5)
            guard let result = try? await programs.run(command) else { return nil }
            // ssh prints its version to standard error.
            return ProgramVersionParser.openSSH(result.errorOutput) ?? ProgramVersionParser.openSSH(result.text)
        case .openPGP:
            var command = ProgramCommand(path, ["--version"])
            command.timeout = .seconds(5)
            guard let result = try? await programs.run(command), result.succeeded else { return nil }
            return ProgramVersionParser.gpg(result.text)
        case .x509:
            return nil
        }
    }

    /// Every `gpg.*` setting git reads in `directory`, by its key in
    /// lowercase, from one `git config --get-regexp`.
    static func gpgSettings(git: Git, in directory: String) async -> [String: String] {
        var command = GitCommand(["config", "--get-regexp", "^gpg\\."], in: directory)
        command.successStatuses = [0, 1]
        guard let output = try? await git.run(command).output else { return [:] }
        var settings: [String: String] = [:]
        for line in String(decoding: output, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", maxSplits: 1)
            guard let key = parts.first else { continue }
            let value = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            // The last one git reads wins, as it does for git.
            if !value.isEmpty { settings[key.lowercased()] = value }
        }
        return settings
    }
}

extension RepositorySession {
    /// The program git signs the repository's commits with for each format,
    /// and whether it's on this Mac (decision 108).
    @concurrent
    public nonisolated func signingPrograms() async -> SigningPrograms.Found {
        let programs = Programs(sharingWith: git)
        if location.jjRepository != nil {
            // Without jj to ask, jj's defaults.
            let settings = (try? await jjConfigReader()?.programSettings()) ?? [:]
            return SigningPrograms.find(settings: settings, source: .jj, programs: programs)
        }
        return await SigningPrograms.find(git: git, programs: programs, in: location.commonDirectory)
    }
}
