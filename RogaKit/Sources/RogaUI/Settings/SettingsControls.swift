import AppKit
import IconUI
import SwiftUI

/// The colors of the Settings sheet, from the design canvas's Settings boards,
/// which use the dialogs' (decision 29) so that the two look like one family.
enum SettingsColors {
    static let surface = DialogColors.surface
    static let card = DialogColors.card
    /// The gray of help under a setting, and of icons that aren't selected.
    static let note = DialogColors.note
    static let ink = DialogColors.ink
    /// Behind a button that isn't the main one, as in a dialog.
    static let secondaryButton = DialogColors.secondaryButton
    /// Behind that button on a gray card, such as Remove… beside an agent's
    /// plugin, a step stronger than the card, as a dropdown on a card is.
    static let secondaryButtonOnCard = Palette.gray(light: 0.89, dark: 0.282)
    /// What failed, in the agent's own words.
    static var danger: Color { DialogColors.danger }
    /// A switch that's off, and the line around a destructive button.
    static let line = Palette.gray(light: 0.839, dark: 0.29)
    /// The line around a card in Settings, such as the agents' list, and
    /// between its rows.
    static let cardLine = Palette.gray(light: 0.86, dark: 0.263)
    /// The line beside the sidebar, and under the title bar while the page
    /// is scrolled.
    static let hairline = Palette.gray(light: 0.918, dark: 0.224)
    /// Behind the sidebar, a shade off the page beside it.
    static let sidebar = Palette.gray(light: 0.965, dark: 0.141)
    /// Under the page that's showing.
    static let selectedPage = Palette.gray(light: 0.898, dark: 0.227)
    /// Under a page while the pointer is over it, lighter than the selected one.
    static let hover = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.07)
            : NSColor(white: 0, alpha: 0.05)
    })
    /// Behind a field or a dropdown, the gray of the segments' strip, as in the
    /// Claude app's settings.
    static let field = card
    /// Behind a field or a dropdown while the pointer is over it.
    static let fieldHover = Palette.gray(light: 0.925, dark: 0.231)
    /// Behind a dropdown on a gray card, such as a program's row, a step
    /// stronger than the card, and while the pointer is over it. A custom
    /// agent's tag on the agents' card is the same gray.
    static let fieldOnCard = Palette.gray(light: 0.902, dark: 0.259)
    static let fieldOnCardHover = Palette.gray(light: 0.878, dark: 0.29)
    /// The ring around a field with focus or a dropdown whose list is open,
    /// and the check beside what's chosen in the list.
    static let focus = Color(nsColor: .controlAccentColor)
    /// Behind a dropdown's list.
    static let list = Palette.gray(light: 1.0, dark: 0.231)
    /// The line around a dropdown's list, and before its commands.
    static let listLine = Palette.gray(light: 0.86, dark: 0.263)
    /// Under the row of a dropdown's list that the pointer or the arrow keys
    /// are on.
    static let listHighlight = Palette.gray(light: 0.925, dark: 0.353)
}

extension VerticalAlignment {
    private enum SettingsRowMiddle: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat {
            context[VerticalAlignment.center]
        }
    }

    /// The middle of a row's words and of its control, which every row of
    /// Settings lines up, as other Mac apps' settings do. A control with more
    /// under it, such as the Key field and the line about its key, marks the
    /// middle of the field, so that the words line up with the field.
    static let settingsRowMiddle = VerticalAlignment(SettingsRowMiddle.self)
}

/// The spacing and the help's type on Settings' pages, measured from the
/// settings of GitHub's Copilot app (decision 129). Space rather than lines
/// separates things: a lot of it between groups, and less between the
/// settings in one.
enum SettingsMetrics {
    /// Between one group and the next: a setting on its own, a setting with
    /// the ones under it, or a heading with its rows.
    static let groupSpacing: CGFloat = 40
    /// Between the settings in a group, and between a heading, or the gray
    /// words under it, and its first row.
    static let rowSpacing: CGFloat = 24
    /// Between a heading's words and a card right under them, such as the
    /// agents' list, which belongs to the heading more closely than a row.
    static let cardSpacing: CGFloat = 12
    /// Between a regular name and its help, which puts the two lines as far
    /// apart as the help's.
    static let helpSpacing: CGFloat = 4
    /// Between a semibold name, a group's first setting's or a heading's,
    /// and the gray words under it.
    static let leadHelpSpacing: CGFloat = 6
    /// The help's size, which is the row's name's, with gray rather than a
    /// smaller size setting it apart.
    static let helpSize: CGFloat = 13
    /// Between the help's lines, which puts them 19.5 points apart.
    static let helpLineSpacing: CGFloat = 4
    /// A heading's height: one line of its words. A button beside it, such
    /// as Rescan, is taller and hangs over the space around it, so that every
    /// heading is as far from its rows.
    static let headingHeight: CGFloat = 16
}

extension EnvironmentValues {
    /// Whether a row is the first setting of its group, whose name is
    /// semibold, as a heading's is (decision 129).
    @Entry var leadsSettingsGroup = false
}

/// A setting on its own, or a setting with the ones that go with it under
/// it, such as Sign commits with its format and key: the first one's name is
/// semibold and stands for the group, and the rest are regular, closer
/// together than one group is to the next (decision 129).
struct SettingsLeadGroup<Lead: View, Rest: View>: View {
    /// The first setting, and anything that goes with it, such as Colors'
    /// preview.
    @ViewBuilder var lead: Lead
    /// The settings under it.
    @ViewBuilder var rest: Rest

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.rowSpacing) {
            lead
                .environment(\.leadsSettingsGroup, true)
            rest
                .environment(\.leadsSettingsGroup, false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SettingsLeadGroup where Rest == EmptyView {
    /// A setting on its own.
    init(@ViewBuilder lead: () -> Lead) {
        self.init(lead: lead, rest: { EmptyView() })
    }
}

extension View {
    /// Help under a setting or a heading: gray, as large as the setting's
    /// name, and wrapping onto as many lines as it needs.
    func settingsHelpStyle() -> some View {
        font(.system(size: SettingsMetrics.helpSize))
            .lineSpacing(SettingsMetrics.helpLineSpacing)
            .foregroundStyle(SettingsColors.note)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Settings that each lead a group of their own, with the settings they're
/// the `parent` of under them, 40 points from one group to the next
/// (decision 129).
struct SettingsLeadGroups<Row: View>: View {
    let items: [SettingsItem]
    @ViewBuilder var row: (SettingsItem) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.groupSpacing) {
            ForEach(leads, id: \.self) { lead in
                SettingsLeadGroup {
                    row(lead)
                } rest: {
                    ForEach(items.filter { $0.parent == lead }, id: \.self) { row($0) }
                }
            }
        }
    }

    /// The settings that lead a group: those without a parent, and those
    /// whose parent isn't among them.
    private var leads: [SettingsItem] {
        items.filter { item in item.parent.map { !items.contains($0) } ?? true }
    }
}

/// A group of settings under a heading, which stands for them as a group's
/// first setting does elsewhere, with regular rows under it and no card or
/// lines (decision 129). It's for a group whose heading says something its
/// rows need, such as Identity's description, or carries a command, such as
/// Rescan, and for what search found.
struct SettingsSection<Aside: View, Content: View>: View {
    let title: String
    /// Gray words under the heading that say what the whole group is about.
    var description: AttributedString?
    /// Between the heading, or its words, and what comes first under it:
    /// a row's 24 points, or a card's 12.
    var firstSpacing = SettingsMetrics.rowSpacing
    @ViewBuilder var aside: Aside
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                // As large as a row's name, and bold, so that the page's
                // title stays the largest words on it.
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                aside
            }
            .frame(height: SettingsMetrics.headingHeight)
            if let description {
                Text(description)
                    .settingsHelpStyle()
                    .padding(.top, SettingsMetrics.leadHelpSpacing)
            }
            SettingsRows {
                content
            }
            .padding(.top, firstSpacing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Rows with space between each rather than a line, each with a regular
/// name.
struct SettingsRows<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.rowSpacing) {
            content
        }
        .environment(\.leadsSettingsGroup, false)
    }
}

/// One setting: its name and gray help on the left, and its control on the
/// right, the two lined up on their middles. The name is semibold when the
/// setting leads its group (decision 129). Help that's more than words,
/// such as a program's path in the code font, goes in `detail`, and `help`
/// then says all of it in words. VoiceOver
/// reads the name and the detail as one element, with `help` as its value,
/// so it hears the whole sentence once rather than the detail's pieces.
///
/// VoiceOver calls the control by the setting's name, unless `namesControl`
/// is off, for buttons that say what they do, such as Choose….
struct SettingsRow<Detail: View, Control: View>: View {
    let title: String
    var help: String?
    let detail: Detail?
    var namesControl = true
    @ViewBuilder var control: Control
    @Environment(\.leadsSettingsGroup) private var isLead

    init(title: String, help: String?, namesControl: Bool = true, @ViewBuilder detail: () -> Detail, @ViewBuilder control: () -> Control) {
        self.title = title
        self.help = help
        self.namesControl = namesControl
        self.detail = detail()
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .settingsRowMiddle, spacing: 16) {
            if let spokenDetail {
                words
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title)
                    .accessibilityValue(spokenDetail)
            } else {
                words
            }
            if namesControl {
                control
                    .fixedSize()
                    .accessibilityLabel(title)
                    .accessibilityHint(help ?? "")
            } else {
                control
                    .fixedSize()
            }
        }
    }

    /// What VoiceOver reads after the name when a detail shows: `help`,
    /// which says in words what the detail draws. Without a detail, the help
    /// shows as it is and is read as it shows.
    var spokenDetail: String? {
        guard detail != nil, let help, !help.isEmpty else { return nil }
        return help
    }

    /// The name, and the help or the detail under it.
    private var words: some View {
        VStack(alignment: .leading, spacing: isLead ? SettingsMetrics.leadHelpSpacing : SettingsMetrics.helpSpacing) {
            Text(title)
                .fontWeight(isLead ? .semibold : nil)
            if let detail {
                detail
                    .settingsHelpStyle()
            } else if let help, !help.isEmpty {
                Text(help)
                    .settingsHelpStyle()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension SettingsRow where Detail == EmptyView {
    init(title: String, help: String?, namesControl: Bool = true, @ViewBuilder control: () -> Control) {
        self.title = title
        self.help = help
        self.namesControl = namesControl
        self.detail = nil
        self.control = control()
    }
}

/// A row that opens a page of its own, such as Repository overrides: its name
/// and gray help, then a short value and a chevron. The whole row is the
/// button.
struct SettingsLinkRow<Value: View>: View {
    let title: String
    var help: String?
    /// What VoiceOver reads as the value, for what `value` draws.
    var spokenValue = ""
    let action: () -> Void
    @ViewBuilder var value: Value
    @Environment(\.leadsSettingsGroup) private var isLead

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: isLead ? SettingsMetrics.leadHelpSpacing : SettingsMetrics.helpSpacing) {
                    Text(title)
                        .fontWeight(isLead ? .semibold : nil)
                    if let help, !help.isEmpty {
                        Text(help)
                            .settingsHelpStyle()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                value
                    .foregroundStyle(SettingsColors.note)
                    .fixedSize()
                Icon.chevronRight.image
                    .font(.system(size: 14))
                    .foregroundStyle(SettingsColors.note)
                    .frame(width: 20, height: 24)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(spokenValue)
        .accessibilityHint(help ?? "")
    }
}

/// A switch in ink, the color of what's on in a dialog, rather than the accent
/// color.
struct SettingsSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? SettingsColors.ink : SettingsColors.line)
                .frame(width: 34, height: 20)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(configuration.isOn ? SettingsColors.surface : .white)
                        .frame(width: 16, height: 16)
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                        .padding(2)
                }
                .animation(.snappy(duration: 0.15), value: configuration.isOn)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

extension ToggleStyle where Self == SettingsSwitchStyle {
    static var settings: SettingsSwitchStyle { SettingsSwitchStyle() }
}

/// Buttons side by side on a gray strip, each as wide as the widest, with the
/// one that's chosen raised in white. An icon before a button's title is gray
/// until it's chosen, as on the canvas.
struct SettingsSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    var icon: (Value) -> Icon? = { _ in nil }
    /// Whether the segments share all the width they're offered, as in the
    /// identity popover, where they line up with the fields above and below
    /// them, rather than each being as wide as the widest title.
    var fillsWidth = false
    /// Why an option can't be chosen, for its tooltip, or nil when it can.
    /// Such an option stays in its place, faded, so that nothing moves when
    /// it becomes one that can, as a signing format does once its program
    /// is found (decision 108).
    var unavailable: (Value) -> String? = { _ in nil }

    var body: some View {
        EqualWidths(spacing: 2, fillsWidth: fillsWidth) {
            ForEach(options, id: \.value) { option in
                let isOn = selection == option.value
                let reason = isOn ? nil : unavailable(option.value)
                Button {
                    // Rather than disabled, so that its tooltip still shows.
                    if reason == nil { selection = option.value }
                } label: {
                    if let icon = icon(option.value) {
                        HStack(spacing: 6) {
                            icon.image
                                .font(.system(size: 13))
                                .foregroundStyle(isOn ? Color.primary : SettingsColors.note)
                            Text(option.title)
                        }
                    } else {
                        Text(option.title)
                    }
                }
                .buttonStyle(SegmentStyle(isOn: isOn, isAvailable: reason == nil))
                .help(reason ?? "")
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityHint(reason ?? "")
            }
        }
        .padding(2)
        .background(SettingsColors.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

private struct SegmentStyle: ButtonStyle {
    let isOn: Bool
    var isAvailable = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isAvailable ? 1 : 0.4)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background {
                if isOn {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(SettingsColors.surface)
                        .shadow(color: .black.opacity(0.08), radius: 1, y: 1)
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(SettingsColors.line, lineWidth: 0.5)
                        }
                }
            }
            .opacity(configuration.isPressed && !isOn && isAvailable ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Lays its views out in a row, each as wide as the widest of them, or each
/// an equal share of the width offered when that's more.
private struct EqualWidths: Layout {
    var spacing: CGFloat
    var fillsWidth = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = sizes.map(\.width).max() ?? 0
        let height = sizes.map(\.height).max() ?? 0
        let natural = width * CGFloat(subviews.count) + spacing * CGFloat(max(0, subviews.count - 1))
        guard fillsWidth, let offered = proposal.width, offered.isFinite else {
            return CGSize(width: natural, height: height)
        }
        return CGSize(width: max(natural, offered), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = CGFloat(max(1, subviews.count))
        let width = (bounds.width - spacing * (count - 1)) / count
        for (index, subview) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index) * (width + spacing)
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// A thin track in ink with a white knob, and the value after it.
struct SettingsSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: (Double) -> String

    private static let trackWidth: CGFloat = 180
    private static let knob: CGFloat = 18

    var body: some View {
        HStack(spacing: 10) {
            track
            Text(label(value))
                .monospacedDigit()
                .foregroundStyle(SettingsColors.note)
                .frame(width: 36, alignment: .trailing)
        }
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: step)
                .accessibilityValue(label(value))
        }
    }

    private var fraction: CGFloat {
        CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    private var track: some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(SettingsColors.line)
                .frame(height: 4)
            Capsule()
                .fill(SettingsColors.ink)
                .frame(width: Self.trackWidth * fraction, height: 4)
            Circle()
                .fill(.white)
                .frame(width: Self.knob, height: Self.knob)
                .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                .overlay {
                    Circle().strokeBorder(.black.opacity(0.2), lineWidth: 0.5)
                }
                .offset(x: Self.trackWidth * fraction - Self.knob / 2)
        }
        .frame(width: Self.trackWidth, height: Self.knob)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { drag in set(fromX: drag.location.x) }
        )
    }

    private func set(fromX x: CGFloat) {
        let fraction = min(max(x / Self.trackWidth, 0), 1)
        let raw = range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
        let snapped = (raw / step).rounded() * step
        let clamped = min(max(snapped, range.lowerBound), range.upperBound)
        if clamped != value { value = clamped }
    }
}

// MARK: Buttons

/// The canvas's buttons in Settings: soft gray, or solid ink for the one
/// that matters most on its row, such as Install…. The small ones sit inside
/// lists, beside an agent's name.
struct SettingsButtonStyle: ButtonStyle {
    enum Kind {
        case secondary
        case primary
        /// What can't be brought back, such as Delete Agent…: red words with
        /// a line around them, as the canvas draws it.
        case destructive
    }

    var kind = Kind.secondary
    var isSmall = false
    /// Whether it sits on a gray card, where a secondary button is a step
    /// stronger so that it shows.
    var isOnCard = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: isSmall ? 7 : 9, style: .continuous)
        configuration.label
            .font(.system(size: isSmall ? 12 : 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, isSmall ? 9 : 12)
            .frame(height: isSmall ? 24 : 28)
            .foregroundStyle(foreground)
            .background(background, in: shape)
            .overlay {
                if kind == .destructive {
                    shape.strokeBorder(SettingsColors.line, lineWidth: 1)
                }
            }
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }

    private var foreground: Color {
        switch kind {
        case .secondary: .primary
        case .primary: DialogColors.onInk
        case .destructive: SettingsColors.danger
        }
    }

    private var background: Color {
        switch kind {
        case .secondary: isOnCard ? SettingsColors.secondaryButtonOnCard : SettingsColors.secondaryButton
        case .primary: SettingsColors.ink
        case .destructive: .clear
        }
    }
}

extension ButtonStyle where Self == SettingsButtonStyle {
    static func settings(_ kind: SettingsButtonStyle.Kind = .secondary, small: Bool = false, onCard: Bool = false) -> SettingsButtonStyle {
        SettingsButtonStyle(kind: kind, isSmall: small, isOnCard: onCard)
    }
}

/// Words in gray that do something, such as Reset to Roga's, without a button
/// around them.
struct SettingsLinkStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(SettingsColors.note)
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// Words in the accent that act on what they sit beside, without a button
/// around them: Use Global beside a field, Trust This Key… under a signature,
/// New SSH Key… at the end of the line under the Key field, and Add Custom
/// Agent… under the agents (decision 108).
struct ContextualActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.action)
            .lineLimit(1)
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

extension ButtonStyle where Self == ContextualActionStyle {
    static var contextual: ContextualActionStyle { ContextualActionStyle() }
}

// MARK: Choosing and typing

/// The chosen value and a chevron in a box as wide as the value, which opens
/// a list of the choices with a check beside the chosen one.
struct SettingsPopup<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    /// Gray words after a value's title, as in "Default · gpt-6-astra", where
    /// Default means something only the agent knows.
    var detail: (Value) -> String? = { _ in nil }
    /// A command after the choices, for a value that isn't one of them, such
    /// as a model's name to type.
    var more: (title: String, action: () -> Void)?
    /// Whether the gray words show only in the list, for a popup beside
    /// another, where both saying Default would say it twice on one row.
    var detailInMenuOnly = false

    var body: some View {
        SettingsDropdown(items: items) {
            label
        }
        .settingsAdjustable($selection, options)
        .accessibilityValue(title(of: selection))
    }

    private var items: [DropdownItem] {
        var items = DropdownItem.choices($selection, options, detail: detail)
        if let more {
            items.append(DropdownItem(title: more.title, isCommand: true, choose: more.action))
        }
        return items
    }

    private var label: Text {
        let title = Text(title(of: selection))
        guard !detailInMenuOnly, let detail = detail(selection) else { return title }
        return Text("\(title) \(Text("· \(detail)").foregroundStyle(SettingsColors.note))")
    }

    private func title(of value: Value) -> String {
        options.first { $0.value == value }?.title ?? ""
    }
}

/// A dropdown as wide as it's asked to be, with the chosen value at its start
/// and the chevron at its end, for a choice that matters more than a popup's.
struct SettingsSelect<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    /// What it says when there's nothing to choose.
    var emptyTitle = ""
    var width: CGFloat = 200
    /// The icon before an option's title, if it has one, such as an agent's.
    var icon: (Value) -> Icon? = { _ in nil }

    /// What it shows: the chosen value's title, or `emptyTitle`. VoiceOver
    /// reads it as the value too, because the row names the select by its
    /// setting, which hides the box's own label.
    var shownTitle: String {
        options.first { $0.value == selection }?.title ?? emptyTitle
    }

    var body: some View {
        SettingsDropdown(items: DropdownItem.choices($selection, options, icon: icon), width: width) {
            DropdownItem.words(shownTitle, icon: options.contains { $0.value == selection } ? icon(selection) : nil)
                .foregroundStyle(options.isEmpty ? SettingsColors.note : .primary)
        }
        .disabled(options.isEmpty)
        .settingsAdjustable($selection, options)
        .accessibilityValue(shownTitle)
    }
}

/// The chevron at the end of a dropdown.
struct SettingsChevron: View {
    var body: some View {
        Icon.dropdown.image
            .font(.system(size: 14))
            .foregroundStyle(SettingsColors.note)
            .accessibilityHidden(true)
    }
}

/// A one-line box to type in, in the code font for what's typed as
/// arguments. It's the dropdowns' box without the chevron: a gray fill that
/// lightens under the pointer, and the accent ring while it has focus.
struct SettingsTextField: View {
    @Binding var text: String
    var placeholder = ""
    var width: CGFloat = 240
    var isMonospaced = false
    /// Room kept at the field's end for a button drawn over it, such as the
    /// Key field's menu of keys.
    var trailingRoom: CGFloat = 0
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(SettingsColors.note))
            .textFieldStyle(.plain)
            .font(isMonospaced ? .system(size: 12, design: .monospaced) : .system(size: 13))
            .autocorrectionDisabled()
            .focused($isFocused)
            .padding(.leading, 12)
            .padding(.trailing, 12 + trailingRoom)
            .frame(width: width, height: SettingsBoxMetrics.height)
            .settingsBox(isHovering: isHovering, isFocused: isFocused)
            .onHover { isHovering = $0 }
    }
}

/// A box for a paragraph, as wide as its row, that grows with what's typed in
/// it from the height of four lines, drawn as the one-line fields are.
///
/// It's a text editor rather than a field, so that Return starts a new line,
/// as in the canvas's textarea: in a field, Return would end the editing and
/// type nothing. It shows every line rather than scroll, and it works out
/// their height itself, because in the Settings sheet the text view reports
/// the height it had before its text was laid out, and the box would cut the
/// fourth line in half with no way to scroll to the rest.
struct SettingsTextArea: View {
    @Binding var text: String
    let label: String

    @State private var width: CGFloat = 0
    @State private var isHovering = false
    @FocusState private var isFocused: Bool

    static let fontSize: CGFloat = 13
    /// The canvas's lines are 1.45 times the font apart.
    static let lineSpacing: CGFloat = 3.3
    /// The room the text view keeps beside each line.
    static let linePadding: CGFloat = 5

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: Self.fontSize))
            .lineSpacing(Self.lineSpacing)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .focused($isFocused)
            .frame(height: Self.textHeight(text, width: width))
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .accessibilityLabel(label)
            // The text view keeps 5 points beside each line, so the text
            // starts 12 points in, as on the canvas.
            .padding(EdgeInsets(top: 9, leading: 7, bottom: 9, trailing: 7))
            .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
            .settingsBox(cornerRadius: 10, isHovering: isHovering, isFocused: isFocused)
            .onHover { isHovering = $0 }
    }

    /// How tall `text` is in a text view `width` points wide, with a line
    /// for the empty one after a final new line, where the insertion point
    /// goes. Before the box knows its width, it's one line.
    static func textHeight(_ text: String, width: CGFloat) -> CGFloat {
        let font = NSFont.systemFont(ofSize: fontSize)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
        let lineWidth = width - 2 * linePadding
        guard lineWidth > fontSize else {
            return ceil(NSAttributedString(string: " ", attributes: attributes).size().height + lineSpacing)
        }
        let measured = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let bounds = NSAttributedString(string: measured, attributes: attributes).boundingRect(
            with: CGSize(width: lineWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        // The last line's spacing too, so its descenders are never cut.
        return ceil(bounds.height + lineSpacing)
    }
}

// MARK: Cards and lists

/// The exact command something on the page runs (decision 29), in the
/// dialogs' dark block, with the rounded corners the canvas gives it in
/// Settings, where it sits among the rows rather than along an edge.
struct SettingsCommand: View {
    let lines: [TerminalLine]

    var body: some View {
        CommandBlock(lines: lines)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A gray card of facts, each a name in the code font and what it means,
/// such as the flags Roga always gives an agent.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            content
        }
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsColors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A fact on a `SettingsCard`: its name in the code font in a column of its
/// own, and what it means in gray beside it.
struct SettingsCardRow<Value: View>: View {
    let name: String
    var nameWidth: CGFloat = 200
    /// Whether the two sit on one line's middle rather than on its baseline,
    /// for a value that starts with a mark.
    var centersValue = false
    @ViewBuilder var value: Value

    var body: some View {
        HStack(alignment: centersValue ? .center : .firstTextBaseline, spacing: 12) {
            Text(verbatim: name)
                .font(.system(size: 11.5, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: nameWidth, alignment: .leading)
            value
                .font(.system(size: 12.5))
                .foregroundStyle(SettingsColors.note)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The canvas's lines are 1.4 times the font apart.
        .lineSpacing(2.5)
        .accessibilityElement(children: .combine)
    }
}

extension SettingsCardRow where Value == Text {
    init(_ name: String, nameWidth: CGFloat = 200, _ value: String) {
        self.init(name: name, nameWidth: nameWidth) { Text(value) }
    }
}

/// Something worth knowing about a page, on a gray card with an icon, such as
/// why the sidebar can't show marks. The icon lines up with the first line of
/// the words, and the actions are in the middle of them, however many lines
/// they take.
struct SettingsNotice<Actions: View>: View {
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Icon.info.image
                    .font(.system(size: 11.5))
                    .foregroundStyle(SettingsColors.note)
                Text(text)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(SettingsColors.note)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .background(SettingsColors.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension AttributedString {
    /// Words with names in them that are typed rather than said, such as
    /// PATH, each set in the code font as the canvas's `.mono` sets them. They
    /// keep the words' size and color and have no gray ground, which the
    /// canvas keeps for a key, such as a command to run.
    static func settingsWords(_ text: String, typedNames names: [String]) -> AttributedString {
        var words = AttributedString(text)
        for name in names {
            var start = words.startIndex
            while let found = words[start...].range(of: name) {
                words[found].font = .system(size: SettingsMetrics.helpSize, design: .monospaced)
                start = found.upperBound
            }
        }
        return words
    }

    /// Words with short commands in them, each set as the canvas sets a key:
    /// in the code font on a gray ground, as in "Each hook runs `roga hook`".
    static func settingsWords(_ parts: [(text: String, isCode: Bool)]) -> AttributedString {
        var words = AttributedString()
        for part in parts {
            guard part.isCode else {
                words += AttributedString(part.text)
                continue
            }
            // A word joiner after each hyphen, so that a line doesn't break
            // inside an option and look like two words.
            var code = AttributedString("\u{2009}" + part.text.replacingOccurrences(of: "-", with: "-\u{2060}") + "\u{2009}")
            code.font = .system(size: 11.5, design: .monospaced)
            code.backgroundColor = SettingsColors.card
            words += code
        }
        return words
    }
}
