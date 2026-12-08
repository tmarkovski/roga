import Foundation

/// Who a repository's commits go out as, and whether they're signed, as git's
/// config says for it (decision 103). Roga reads it with one `git config` and
/// changes it with `git config`, so it keeps no profiles of its own. In a jj
/// repository it's jj's user and how jj signs, which jj's config says and
/// `jj config set` changes (decisions 142 and 162).
public struct CommitIdentity: Sendable, Hashable {
    /// A setting's value, and where git found it.
    public struct Setting: Sendable, Hashable {
        /// The value as git printed it, or nil for a key with no `=` after
        /// it, which git reads as true.
        public var value: String?
        public var origin: ConfigOrigin

        public init(_ value: String?, origin: ConfigOrigin) {
            self.value = value
            self.origin = origin
        }

        /// The value, unless it's missing or only spaces.
        var text: String? {
            guard let value, !value.allSatisfy(\.isWhitespace) else { return nil }
            return value
        }
    }

    /// How commits are signed, from `gpg.format`.
    public enum SigningFormat: String, Sendable, Hashable, CaseIterable {
        case openPGP = "openpgp"
        case ssh
        case x509

        /// What the format is called.
        public var title: String {
            switch self {
            case .openPGP: "OpenPGP"
            case .ssh: "SSH"
            case .x509: "X.509"
            }
        }

        /// jj's `signing.backend` for the format, which names the program
        /// rather than the format: gpg signs OpenPGP and gpgsm signs X.509.
        public var jjBackend: String {
            switch self {
            case .openPGP: "gpg"
            case .ssh: "ssh"
            case .x509: "gpgsm"
            }
        }

        /// The format a `signing.backend` signs in, or nil for `none` and
        /// anything jj doesn't know.
        public init?(jjBackend: String) {
            guard let format = Self.allCases.first(where: { $0.jjBackend == jjBackend.lowercased() }) else { return nil }
            self = format
        }
    }

    /// What would go wrong with a commit made now.
    public enum Problem: Sendable, Hashable {
        /// No `user.email`, so git refuses to commit or makes one up from
        /// the login and the Mac's name.
        case noEmail
        /// Commits are signed with SSH, but nothing says which key, so a
        /// commit would stop at signing. OpenPGP and X.509 pick a key from
        /// the committer's email, so they don't need one.
        case noSigningKey
        /// jj has no `user.name` or no `user.email`, so the changes it makes
        /// have none, and it won't push them.
        case noJJUser
        /// jj signs with SSH, but `signing.key` names no key, so every jj
        /// command that records the files or writes a change fails.
        case noJJSigningKey
    }

    /// `user.name`
    public var name: Setting?
    /// `user.email`
    public var email: Setting?
    /// `user.signingkey`, or jj's `signing.key`.
    public var signingKey: Setting?
    /// `commit.gpgsign`, or jj's `signing.behavior`, which says when jj signs.
    public var signsCommits: Setting?
    /// `gpg.format`, or jj's `signing.backend`, which names the program.
    public var signingFormat: Setting?
    /// `gpg.ssh.defaultKeyCommand`, which picks an SSH key when no key is set.
    public var defaultKeyCommand: Setting?
    /// What makes the commits: git, or jj in a jj repository.
    public var maker: Maker

    /// What makes a repository's commits.
    public indirect enum Maker: Sendable, Hashable {
        case git
        /// jj, which reads its own `user.name` and `user.email` rather than
        /// git's, and signs as its own config says (decisions 142 and 162).
        ///
        /// - Parameters:
        ///   - userConfig: The file `jj config set --user` writes to, when
        ///     jj says.
        ///   - user: What jj's user config alone says, which a repository
        ///     gets when it sets nothing of its own, as git's global config
        ///     is for git. Nil when it wasn't read.
        case jj(userConfig: String?, user: CommitIdentity? = nil)
    }

    public init(
        name: Setting? = nil,
        email: Setting? = nil,
        signingKey: Setting? = nil,
        signsCommits: Setting? = nil,
        signingFormat: Setting? = nil,
        defaultKeyCommand: Setting? = nil,
        maker: Maker = .git
    ) {
        self.name = name
        self.email = email
        self.signingKey = signingKey
        self.signsCommits = signsCommits
        self.signingFormat = signingFormat
        self.defaultKeyCommand = defaultKeyCommand
        self.maker = maker
    }

    /// Whether jj makes the commits, so the settings are jj's.
    public var isJJ: Bool {
        if case .jj = maker { true } else { false }
    }

    /// What jj's user config alone says, in a jj repository.
    public var jjUser: CommitIdentity? {
        if case .jj(_, let user) = maker { user } else { nil }
    }

    /// The name commits carry, when one is set.
    public var shownName: String? { name?.text }
    /// The email commits carry, when one is set.
    public var shownEmail: String? { email?.text }
    /// The key that signs, when one is set.
    public var key: String? { signingKey?.text }
    /// Whether `gpg.ssh.defaultKeyCommand` picks an SSH key when none is set.
    public var hasDefaultKeyCommand: Bool { defaultKeyCommand?.text != nil }

    /// Whether commits are signed, as git reads `commit.gpgsign`. jj signs
    /// the changes it makes when `signing.backend` names a program and
    /// `signing.behavior` is `own`, which signs your own, or `force`, which
    /// signs every one. Its default, `keep`, only signs again what was
    /// signed, and `drop` signs nothing.
    public var signs: Bool {
        guard let signsCommits else { return false }
        if isJJ {
            guard configuredFormat != nil, let behavior = signsCommits.text?.lowercased() else { return false }
            return behavior == "own" || behavior == "force"
        }
        return Self.isTrue(signsCommits.value)
    }

    /// The format a config names: `gpg.format`, which is OpenPGP when it's
    /// not set, or jj's `signing.backend`, which is nil until it names a
    /// program, since jj's default is `none`.
    public var configuredFormat: SigningFormat? {
        let text = signingFormat?.text
        if isJJ { return text.flatMap(SigningFormat.init(jjBackend:)) }
        return text.flatMap { SigningFormat(rawValue: $0.lowercased()) } ?? .openPGP
    }

    /// How commits would be signed, which is OpenPGP unless the config says
    /// otherwise.
    public var format: SigningFormat {
        configuredFormat ?? .openPGP
    }

    /// What would go wrong with a commit made now, or nil when nothing would.
    public var problem: Problem? {
        // jj needs both. It has no command that picks an SSH key, as
        // gpg.ssh.defaultKeyCommand does for git.
        if isJJ {
            if shownName == nil || shownEmail == nil { return .noJJUser }
            if signs, format == .ssh, key == nil { return .noJJSigningKey }
            return nil
        }
        if shownEmail == nil { return .noEmail }
        if signs, format == .ssh, key == nil, !hasDefaultKeyCommand { return .noSigningKey }
        return nil
    }

    /// Whether commits made with `other` would carry the same name and email.
    /// Emails compare without case, as hosting sites match them.
    public func commitsAsSame(as other: CommitIdentity) -> Bool {
        shownName == other.shownName && shownEmail?.lowercased() == other.shownEmail?.lowercased()
    }

    /// How git reads a boolean: a key with no `=` is true, and so are `true`,
    /// `yes`, `on` and any number but 0.
    public static func isTrue(_ value: String?) -> Bool {
        guard let value else { return true }
        switch value.trimmingCharacters(in: .whitespaces).lowercased() {
        case "true", "yes", "on": return true
        case "false", "no", "off", "": return false
        default: return Int(value.trimmingCharacters(in: .whitespaces)).map { $0 != 0 } ?? false
        }
    }
}

/// Where git found a setting, as `git config --show-scope --show-origin` says.
public struct ConfigOrigin: Sendable, Hashable {
    /// Which of git's places the setting comes from. A file that another
    /// includes has the scope of the one that includes it.
    public enum Scope: String, Sendable, Hashable {
        case system
        case global
        /// The repository's own config.
        case local
        /// A worktree's `config.worktree`, with `extensions.worktreeConfig`.
        case worktree
        /// `git -c` or `GIT_CONFIG_PARAMETERS`.
        case command
        case unknown
    }

    public var scope: Scope
    /// The file the setting is in, as git names it, or nil when it isn't in a
    /// file, as for `git -c`. git names the repository's own config by a path
    /// from where it runs, such as `config` in the git directory.
    public var file: String?

    public init(scope: Scope, file: String? = nil) {
        self.scope = scope
        self.file = file
    }
}
