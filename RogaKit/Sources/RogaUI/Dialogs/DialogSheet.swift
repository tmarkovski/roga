import AppKit
import IconUI
import SwiftUI
import ThemeUI

/// The colors of a dialog, which are its own so that it reads the same over any
/// window: a plain surface, gray cards and a dark terminal block.
enum DialogColors {
    static let surface = Palette.gray(light: 1.0, dark: 0.165)
    static let card = Palette.gray(light: 0.949, dark: 0.208)
    static let secondaryButton = Palette.gray(light: 0.937, dark: 0.231)
    /// Darker than `Color.secondary`, which is too faint for small words on a card.
    static let note = Palette.gray(light: 0.42, dark: 0.663)
    static let ink = Palette.ink
    static let onInk = Palette.onInk
    static var danger: Color { Palette.red }
    static var onDanger: Color { Palette.themed(\.onDanger) }
    /// The color theme's terminal, which is dark in both appearances.
    static var terminal: Color { Palette.themed(\.terminal) }

    /// A color that's one hex value in light mode and another in dark mode.
    static func appearanceColor(light: Int, dark: Int) -> Color {
        func color(_ value: Int) -> NSColor {
            NSColor(
                srgbRed: CGFloat(value >> 16 & 0xFF) / 255,
                green: CGFloat(value >> 8 & 0xFF) / 255,
                blue: CGFloat(value & 0xFF) / 255,
                alpha: 1
            )
        }
        let (light, dark) = (color(light), color(dark))
        return Color(nsColor: NSColor(name: nil) { @Sendable appearance in appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }
}

/// What every dialog looks like: a title and an ×, what will happen, any cards, the
/// buttons, and the exact command along the bottom edge (decision 29). `extra` is
/// for what only one dialog needs, and goes after the cards.
///
/// Show one with `.dialog(_:)`, or with `.sheet(item:)` when it has an `extra`.
struct DialogSheet<Extra: View>: View {
    let content: DialogContent
    @ViewBuilder var extra: Extra
    /// The button the pointer is on, by its place along the row.
    @State private var pointedAt: Int?

    /// As wide as the longest commands Roga runs usually are, on one line.
    static var width: CGFloat { 520 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let message = content.message {
                    words(message)
                }
                ForEach(Array(content.cards.enumerated()), id: \.offset) { _, rows in
                    DialogCard(rows: rows)
                }
                if !content.switches.isEmpty {
                    DialogSwitchCard(switches: content.switches)
                }
                ForEach(Array(content.cardsAfterSwitches.enumerated()), id: \.offset) { _, rows in
                    DialogCard(rows: rows)
                }
                extra
                if let note = content.note {
                    words(note)
                        .font(.system(size: 12.5))
                        .foregroundStyle(DialogColors.note)
                }
            }
            .padding(EdgeInsets(top: 16, leading: 18, bottom: 14, trailing: 18))
            HStack(spacing: 8) {
                ForEach(Array(content.buttons.enumerated()), id: \.offset) { index, button in
                    DialogActionButton(button: button)
                        .onHover { if $0 { pointedAt = index } }
                }
            }
            // Only leaving the row ends this, so that crossing the gap between two
            // buttons doesn't flash what the block usually shows.
            .contentShape(Rectangle())
            .onHover { if !$0 { pointedAt = nil } }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(EdgeInsets(top: 0, leading: 18, bottom: hasTerminal ? 14 : 16, trailing: 18))
            if hasTerminal {
                CommandBlock(
                    lines: content.terminal(pointingAt: pointedAt),
                    fixedHeight: content.terminalHeight,
                    reserving: content.terminalRoom.isEmpty ? [] : [content.terminalRoom]
                )
                    .overlay(alignment: .top) {
                        if content.isWaitingForAgent {
                            AgentOutline(shape: .topEdge, showsLine: false, isWorking: true)
                                .frame(height: 3)
                        }
                    }
            }
        }
        .frame(width: Self.width)
        .background(DialogColors.surface)
        .font(.system(size: 13))
        .presentationSizing(.fitted)
    }

    /// Whether there's a block, which stays while every switch is off.
    private var hasTerminal: Bool {
        !content.terminal.isEmpty || !content.terminalRoom.isEmpty
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            AgentWords(icon: content.titleIcon, words: content.title, spoken: content.spokenTitle ?? content.title).text
                .font(.system(size: 15, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(content.spokenTitle ?? content.title)
                .accessibilityAddTraits(.isHeader)
            Button(action: content.dismiss) {
                Icon.x.image
                    .font(.system(size: 13))
            }
            .buttonStyle(.icon(size: 24))
            .keyboardShortcut(.cancelAction)
            .help("Close")
            .accessibilityLabel("Close")
            .padding(EdgeInsets(top: -2, leading: 0, bottom: 0, trailing: -4))
        }
    }

    private func words(_ text: DialogText) -> some View {
        Text(text.attributed)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension DialogSheet where Extra == EmptyView {
    init(content: DialogContent) {
        self.init(content: content) { EmptyView() }
    }
}

/// A gray card of rows, such as the commits something would lose.
struct DialogCard: View {
    let rows: [DialogRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                self.row(row)
            }
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DialogColors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @ViewBuilder private func row(_ row: DialogRow) -> some View {
        switch row {
        case .commit(let hash, let subject):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: hash)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(DialogColors.note)
                Text(verbatim: subject)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .fact(let name, let what):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(name)
                    .fontWeight(.medium)
                    .frame(width: 136, alignment: .leading)
                Text(what)
                    .foregroundStyle(DialogColors.note)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .name(let name):
            Text(verbatim: name)
                .font(.system(size: 12, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
        case .more(let text):
            Text(text)
                .foregroundStyle(DialogColors.note)
        case .heading(let text, let isLost):
            // One line whatever it names, because these words change while a sheet can't
            // change size. The name is in full on its switch.
            Text(text)
                .font(.system(size: 12.5, weight: isLost ? .medium : .regular))
                .foregroundStyle(isLost ? DialogColors.danger : DialogColors.note)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// A gray card of what's up to the user, with a line between each switch. It scrolls
/// rather than growing past a limit, because a commit can have any number of branches.
struct DialogSwitchCard: View {
    let switches: [DialogSwitch]

    /// Five and a half rows of the usual height, so that the cut says there's more.
    private static let maximumHeight: CGFloat = 280

    var body: some View {
        ClampedHeight(maximum: Self.maximumHeight) {
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    ForEach(Array(switches.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider() }
                        DialogSwitchRow(item: item)
                            .padding(EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14))
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(DialogColors.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A switch with its words, for a card of them, or on its own in a dialog.
struct DialogSwitchRow: View {
    let item: DialogSwitch

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.attributed)
                    .fontWeight(.medium)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.detail.attributed)
                    .font(.system(size: 12.5))
                    .foregroundStyle(DialogColors.note)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            toggle
        }
    }

    @ViewBuilder private var toggle: some View {
        let toggle = Toggle(item.title.plain, isOn: Binding { item.isOn } set: { _ in item.flip() })
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(DialogColors.ink)
            .fixedSize()
        if let key = item.key {
            toggle
                .keyboardShortcut(KeyEquivalent(key), modifiers: [])
                .help("\(item.help ?? item.title.plain) (\(String(key).uppercased()))")
        } else {
            toggle
        }
    }
}

/// Choices, of which one is picked, in one outline with a line between each, as
/// the cards in Settings have. It marks the one that's picked with the radio the
/// agents have (decision 91), beside what `label` draws. All of a row can be
/// clicked, and the pointer shades one that isn't picked, and its radio.
struct ChoiceCard<Choice: Hashable, Label: View>: View {
    let choices: [Choice]
    let picked: Choice?
    var padding = EdgeInsets(top: 9, leading: 14, bottom: 9, trailing: 14)
    /// How far down a row the radio is, to line up with the label's first line.
    var radioInset: CGFloat = 1
    let pick: (Choice) -> Void
    @ViewBuilder let label: (Choice) -> Label
    @State private var hovered: Choice?

    private let cornerRadius: CGFloat = 12

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(choices.enumerated()), id: \.element) { index, choice in
                if index > 0 {
                    Rectangle()
                        .fill(SettingsColors.cardLine)
                        .frame(height: 1)
                }
                row(choice, isFirst: index == 0, isLast: index == choices.count - 1)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(SettingsColors.cardLine, lineWidth: 1)
        }
    }

    private func row(_ choice: Choice, isFirst: Bool, isLast: Bool) -> some View {
        let isPicked = choice == picked
        return Button {
            pick(choice)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                AgentRadio(isOn: isPicked, isHovering: hovered == choice)
                    .padding(.top, radioInset)
                label(choice)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(padding)
            .background {
                if hovered == choice, !isPicked {
                    // The shade keeps inside the outline's corners.
                    let (top, bottom) = (isFirst ? cornerRadius : 0, isLast ? cornerRadius : 0)
                    UnevenRoundedRectangle(
                        topLeadingRadius: top, bottomLeadingRadius: bottom,
                        bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous
                    )
                    .fill(SettingsColors.hover)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(AgentCardStyle())
        .onHover { isHovering in
            if isHovering {
                hovered = choice
            } else if hovered == choice {
                hovered = nil
            }
        }
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// A dialog's choices, each a title over what picking it means.
struct DialogChoiceCard<Choice: Hashable, Title: View>: View {
    let choices: [Choice]
    let picked: Choice?
    let summary: (Choice) -> String
    let pick: (Choice) -> Void
    @ViewBuilder let title: (Choice) -> Title

    var body: some View {
        ChoiceCard(choices: choices, picked: picked, pick: pick) { choice in
            VStack(alignment: .leading, spacing: 2) {
                title(choice)
                Text(summary(choice))
                    .font(.system(size: 12.5))
                    .foregroundStyle(DialogColors.note)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// One of the buttons along the bottom of a dialog, or of a popover that's
/// drawn like one, such as the identity popover's Cancel and Save.
struct DialogActionButton: View {
    let button: DialogButton
    @State private var isHovering = false

    var body: some View {
        if button.kind == .agent, let agent = button.agent, let choice = button.agentChoice {
            // The agent's icon opens the agent popover (decisions 91 and 192).
            AgentSplitButton(title: button.words, agent: agent, look: .dialog, choice: choice, isEnabled: button.isEnabled, action: button.action)
        } else {
            switch button.kind {
            case .secondary, .partlyDestructive, .agent:
                base
            case .primary where button.pressesWithReturn:
                base.keyboardShortcut(.defaultAction)
            case .primary:
                base
            case .destructive:
                base.keyboardShortcut(.return, modifiers: .command)
            }
        }
    }

    private var base: some View {
        Button(action: button.action) { button.words.text }
            .accessibilityLabel(button.words.spoken)
            .buttonStyle(DialogButtonStyle(kind: button.kind, isHovering: isHovering))
            .disabled(!button.isEnabled)
            .onHover { isHovering = $0 }
    }
}

/// The soft rectangles along the bottom of a dialog.
private struct DialogButtonStyle: ButtonStyle {
    let kind: DialogButton.Kind
    let isHovering: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                if kind == .partlyDestructive {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(DialogColors.danger, lineWidth: 1)
                } else if kind == .agent {
                    AgentOutline(shape: .outline(cornerRadius: 9), isEnabled: isEnabled, isHovering: isHovering)
                }
            }
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var foreground: Color {
        switch kind {
        case .secondary, .agent: .primary
        case .primary: DialogColors.onInk
        case .destructive: DialogColors.onDanger
        case .partlyDestructive: DialogColors.danger
        }
    }

    private var background: Color {
        switch kind {
        case .secondary, .agent: DialogColors.secondaryButton
        case .primary: DialogColors.ink
        case .destructive: DialogColors.danger
        case .partlyDestructive: .clear
        }
    }
}

extension View {
    /// Shows a dialog for as long as there's one to show, and keeps it up to date
    /// while it shows, for a dialog with switches.
    func dialog(_ content: @escaping () -> DialogContent?) -> some View {
        sheet(item: Binding {
            content()
        } set: { newValue in
            if newValue == nil { content()?.dismiss() }
        }) { shown in
            LiveDialogSheet(content: content, shown: shown)
        }
    }
}

/// Reads its dialog in its own body, because a sheet's item doesn't update what the
/// sheet shows while its `id` stays the same.
private struct LiveDialogSheet: View {
    let content: () -> DialogContent?
    /// The dialog as it was shown, for while the sheet closes and it's gone.
    let shown: DialogContent

    var body: some View {
        DialogSheet(content: content() ?? shown)
    }
}
