import GitCore
import RepositoryEngine
import SwiftUI

/// The keys this Mac can sign with in a format, as rows with a radio in one
/// card, under a heading: a row for each key with its name, its type, what
/// tells it apart and its fingerprint, and under the card a note on when the
/// pick is saved (decision 106). New SSH Key… and New OpenPGP Key… are only
/// under the field (decision 108). The key the field names has its radio
/// filled in. Picking one fills the field and closes it.
struct KeyPickerPopover: View {
    let format: CommitIdentity.SigningFormat
    let keys: [SigningKey]
    /// The listed key the field names, if any.
    let picked: SigningKey?
    /// Whether to offer leaving `user.signingkey` unset, for
    /// `gpg.ssh.defaultKeyCommand` to pick a key.
    let offersDefault: Bool
    /// Whether the field is empty, which is the default's pick.
    let isEmpty: Bool
    /// Whether a pick is saved at once, as in Settings.
    let savesAtOnce: Bool
    let pick: (String) -> Void
    let close: () -> Void

    /// As wide as the agents' popover and the program popover.
    static var width: CGFloat { AgentPopover.width }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(format.title) keys on this Mac")
                .font(.system(size: 13, weight: .semibold))
                .padding(EdgeInsets(top: 13, leading: 16, bottom: 8, trailing: 16))
                .accessibilityAddTraits(.isHeader)
            ChoiceCard(
                choices: choices,
                picked: pickedChoice,
                padding: EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12),
                radioInset: 2,
                pick: { choose($0.value) },
                label: KeyLabel.init
            )
            .padding(.horizontal, 10)
            Text(savesAtOnce ? "A key you pick is saved at once." : "Save writes the key you pick.")
                .font(.system(size: 12.5))
                .foregroundStyle(DialogColors.note)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 10, leading: 16, bottom: 12, trailing: 16))
        }
        .frame(width: Self.width)
        .font(.system(size: 13))
        .background {
            DialogColors.surface
                .padding(-24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(format.title) keys on this Mac")
    }

    /// What can be picked, starting with leaving the key to git's command.
    private var choices: [KeyChoice] {
        (offersDefault ? [.leftToCommand] : []) + keys.map(KeyChoice.init)
    }

    private var pickedChoice: KeyChoice? {
        isEmpty ? .leftToCommand : picked.map(KeyChoice.init)
    }

    private func choose(_ value: String) {
        pick(value)
        close()
    }
}

/// What a row of the keys picks, and what it says.
private struct KeyChoice: Hashable {
    let title: String
    var kind: String?
    var detail: String
    var fingerprint: String?
    /// What goes in the field.
    let value: String

    static let leftToCommand = KeyChoice(
        title: "Whatever gpg.ssh.defaultKeyCommand picks",
        detail: "Leaves user.signingkey unset",
        value: ""
    )
}

private extension KeyChoice {
    init(_ key: SigningKey) {
        self.init(
            title: key.title,
            kind: key.details.first,
            // Without an OpenPGP key's ID, which ends the fingerprint under it.
            detail: key.details.dropFirst().filter { !key.fingerprint.hasSuffix($0) }.joined(separator: " · "),
            fingerprint: key.fingerprint,
            value: key.value
        )
    }
}

/// One key beside its radio: its name with its type at the end, what else
/// tells it apart, and its fingerprint, which VoiceOver leaves out.
private struct KeyLabel: View {
    let choice: KeyChoice

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(verbatim: choice.title)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if let kind = choice.kind {
                    Text(verbatim: kind)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DialogColors.note)
                }
            }
            if !choice.detail.isEmpty {
                Text(verbatim: choice.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(DialogColors.note)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let fingerprint = choice.fingerprint {
                Text(verbatim: fingerprint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DialogColors.note)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityHidden(true)
            }
        }
    }
}
