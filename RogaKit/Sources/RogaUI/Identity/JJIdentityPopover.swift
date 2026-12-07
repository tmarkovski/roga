import GitCore
import GitRunner
import IconUI
import RepositoryEngine
import SwiftUI

/// Who jj makes changes as in a jj repository, in place of the identity
/// popover's fields (decision 142). Roga changes a jj workspace through jj,
/// which reads its own `user.name` and `user.email` rather than git's, so
/// git's settings would change nothing here. It shows jj's, where each comes
/// from, and the `jj config set` commands that change them, to run in a
/// terminal.
struct JJIdentityPopover: View {
    let repository: ListedRepository
    let identity: CommitIdentity
    /// The global git identity, whose name and email the commands suggest
    /// when jj has none.
    let defaultIdentity: CommitIdentity?
    let close: () -> Void

    private static let width = IdentityPopover.width
    private static let inset: CGFloat = 16

    var body: some View {
        let words = IdentityWords(identity: identity)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Commit identity")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("jj's user, for \(repository.name) and its workspaces")
                    .font(.system(size: 12))
                    .foregroundStyle(DialogColors.note)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(EdgeInsets(top: 13, leading: Self.inset, bottom: 14, trailing: Self.inset))
            VStack(alignment: .leading, spacing: 12) {
                value("Name", identity.name, words: words)
                value("Email", identity.email, words: words)
            }
            .padding(.horizontal, Self.inset)
            VStack(alignment: .leading, spacing: 12) {
                if let problem = identity.problem {
                    let warning = IdentityWords.problem(problem)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Icon.warning.image
                            .font(.system(size: 12 / 1.128, weight: .semibold))
                        Text(warning.detail)
                            .font(.system(size: 12))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(AgentColors.warn)
                }
                Text("Roga makes changes here through jj, which doesn't read git's name and email. The commands below set jj's.")
                    .font(.system(size: 12))
                    .foregroundStyle(DialogColors.note)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    DialogActionButton(button: DialogButton(title: "Done", kind: .primary, action: close))
                }
            }
            .padding(EdgeInsets(top: 24, leading: Self.inset, bottom: 14, trailing: Self.inset))
            CommandBlock(lines: Self.commands(identity, suggesting: defaultIdentity).map { .program($0) }, isCompact: true)
        }
        .frame(width: Self.width)
        .font(.system(size: 13))
        .background(DialogColors.surface)
    }

    /// A setting's label, where it comes from, and its value, which can be
    /// selected and copied.
    private func value(_ title: String, _ setting: CommitIdentity.Setting?, words: IdentityWords) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .fixedSize()
                if let setting, setting.value?.allSatisfy(\.isWhitespace) == false {
                    Text(IdentityWords.origin(setting.origin, globalFiles: words.globalFiles, isJJ: true))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DialogColors.note)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            if let text = setting?.value, !text.allSatisfy(\.isWhitespace) {
                Text(verbatim: text)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("Not set")
                    .foregroundStyle(DialogColors.note)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The commands that set jj's name and email: to what they are now, or
    /// what the global git identity has when jj has nothing, so someone can
    /// copy them as they are or change them first. Each writes where its
    /// setting is set now, since a repository's or a workspace's own value
    /// would hide one set for the user.
    static func commands(_ identity: CommitIdentity, suggesting defaultIdentity: CommitIdentity?) -> [ProgramCommand] {
        let settings: [(key: String, setting: CommitIdentity.Setting?, global: String?, placeholder: String)] = [
            ("user.name", identity.name, defaultIdentity?.shownName, "Your Name"),
            ("user.email", identity.email, defaultIdentity?.shownEmail, "you@example.com"),
        ]
        return settings.map { key, setting, global, placeholder in
            let current = setting?.value.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
            let place = switch setting?.origin.scope {
            case .local: "--repo"
            case .worktree: "--workspace"
            default: "--user"
            }
            return ProgramCommand("jj", ["config", "set", place, key, current ?? global ?? placeholder])
        }
    }
}
