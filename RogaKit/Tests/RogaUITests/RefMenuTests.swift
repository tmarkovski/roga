import AppKit
@testable import MenuUI
import Testing

/// The menu for right-clicking a ref: how much room its rows get, and that its
/// items keep the titles and kinds that macOS reads, such as for typing to select.
@Suite(.timeLimit(.minutes(1)))
struct RefMenuTests {
    private func rows(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items
    }

    private func heights(_ menu: NSMenu) -> [CGFloat?] {
        rows(menu).map { item in item.view.map(\.frame.height) }
    }

    private func widths(_ menu: NSMenu) -> Set<CGFloat> {
        Set(rows(menu).compactMap { item in item.view.map(\.frame.width) })
    }

    /// Chooses a row the way a click would. `performActionForItem(at:)` sends the
    /// action through `NSApp`, which is nil until something in the process asks for
    /// `NSApplication.shared`, and then it does nothing. A test run that has already
    /// made a window has the application; one that runs these alone doesn't.
    private func choose(at index: Int, in menu: NSMenu) {
        _ = NSApplication.shared
        menu.performActionForItem(at: index)
    }

    @Test func aRowThatSaysWhatsChosenMakesRoomForItAndVoiceOverHearsIt() throws {
        let plain = RefMenu.make([.submenu("Sort by", entries: [.option("Name", isChecked: true) {}])])
        let chosen = RefMenu.make([.submenu("Sort by", value: "Uncommitted changes", entries: [.option("Name", isChecked: true) {}])])
        #expect(chosen.items[0].title == "Sort by, Uncommitted changes")
        #expect(try #require(chosen.items[0].view).frame.width > (try #require(plain.items[0].view)).frame.width)
    }

    @Test func aBranchNameIsBoldAndIsReadWithoutIt() throws {
        let title: RefMenu.Title = "Merge \(branch: "feature") into \(branch: "main")…"
        #expect(title.plain == "Merge feature into main…")
        let text = title.attributed(font: .systemFont(ofSize: 13), color: .labelColor)
        // M of Merge, f of feature, i of into, m of main, and the ellipsis.
        #expect([0, 6, 14, 19, 23].map { isBold(text, at: $0) } == [false, true, false, true, false])
        let bold = RefMenu.make([.command(title) {}])
        let plain = RefMenu.make([.command(RefMenu.Title(title.plain)) {}])
        #expect(bold.items[0].title == "Merge feature into main…")
        #expect(try #require(bold.items[0].view).frame.width > (try #require(plain.items[0].view)).frame.width)
    }

    @Test func aHeadingIsOnlyTheNameSoItsNotBold() {
        let text = RefMenu.Title.branch("feature").attributed(font: .systemFont(ofSize: 12, weight: .medium), color: .labelColor, isHeading: true)
        #expect(!isBold(text, at: 0))
    }

    private func isBold(_ text: NSAttributedString, at index: Int) -> Bool {
        let font = text.attribute(.font, at: index, effectiveRange: nil) as? NSFont
        return font?.fontDescriptor.symbolicTraits.contains(.bold) == true
    }

    @Test func macOSAddsNothingOfItsOwnToAMenu() throws {
        let menu = RefMenu.make([.submenu("Create", entries: [.command("Branch Here…") {}])])
        let inner = try #require(menu.items[0].submenu)
        for level in [menu, inner] {
            #expect(!level.allowsContextMenuPlugIns)
            if #available(macOS 15.2, *) {
                #expect(!level.automaticallyInsertsWritingToolsItems)
            }
        }
    }

    @Test func aSubmenuHoldsItsRowsAndLeavesRoomForItsArrow() throws {
        var runs = 0
        let menu = RefMenu.make([
            .command("Revert…") {},
            .submenu("Create", entries: [.command("Branch Here…") { runs += 1 }, .command("Tag Here…") {}]),
        ])
        let item = menu.items[1]
        let inner = try #require(item.submenu)
        #expect(item.title == "Create")
        #expect(inner.items.map(\.title) == ["Branch Here…", "Tag Here…"])
        choose(at: 0, in: inner)
        #expect(runs == 1)
    }

    @Test func aSubmenuCanBeDisabled() {
        let menu = RefMenu.make([.submenu("Create", isEnabled: false, entries: [.command("Branch Here…") {}])])
        #expect(!menu.items[0].isEnabled)
    }

    @Test func returnLeavesARowWithASubmenuToOpen() throws {
        let menu = RefMenu.make([.submenu("Create", entries: [.command("Branch Here…") {}])])
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        #expect(RefMenu.itemToChoose(after: event, highlighted: menu.items[0]) == nil)
    }

    @Test func aHeaderIsShorterThanTheCommandsUnderIt() {
        let menu = RefMenu.make([.header("main"), .command("Copy Name") {}, .divider, .command("Delete Branch") {}])
        #expect(heights(menu) == [24, 28, nil, 28])
    }

    @Test func itemsKeepTheirTitlesAndKinds() {
        let menu = RefMenu.make([.header("main"), .command("Copy Name") {}, .divider])
        #expect(rows(menu).map(\.title) == ["main", "Copy Name", ""])
        #expect(rows(menu).map(\.isSectionHeader) == [true, false, false])
        #expect(rows(menu).map(\.isSeparatorItem) == [false, false, true])
    }

    @Test func itLeavesOutTheColumnForCheckmarks() {
        #expect(!RefMenu.make([.command("Copy Name") {}]).showsStateColumn)
    }

    private func textWidth(_ text: String) -> Double {
        (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
    }

    @Test func aMenuIsAsWideAsItsRowsNeed() throws {
        let menu = RefMenu.make([.command("Open in New Window") {}, .command("Show in Finder") {}])
        let width = try #require(widths(menu).first)
        #expect(widths(menu).count == 1)
        #expect(Double(width) == (16 + textWidth("Open in New Window")).rounded(.up) + 16)
    }

    @Test func aMenuOfAWordOrTwoIsntASliver() {
        #expect(widths(RefMenu.make([.command("Revert…") {}, .command("Delete…") {}])) == [120])
        #expect(widths(RefMenu.make([.header("v1"), .command("Copy Name") {}])) == [120])
    }

    @Test func aLongNameWidensEveryRowUpToALimit() throws {
        let medium = RefMenu.make([.header(RefMenu.Title(String(repeating: "m", count: 30))), .command("Copy Name") {}])
        let width = try #require(widths(medium).first)
        #expect(widths(medium).count == 1)
        #expect(width > 120 && width < 480)

        let long = RefMenu.make([.header(RefMenu.Title(String(repeating: "m", count: 200))), .command("Copy Name") {}])
        #expect(widths(long) == [480])
    }

    @Test func choosingACommandRunsItsAction() {
        var runs = 0
        let menu = RefMenu.make([.header("main"), .command("Copy Name") { runs += 1 }])
        choose(at: 1, in: menu)
        #expect(runs == 1)
    }

    @Test func aDisabledCommandSaysSo() {
        let menu = RefMenu.make([.command("Delete Branch", isEnabled: false) {}, .command("Copy Name") {}])
        #expect(!menu.autoenablesItems)
        #expect(rows(menu).map(\.isEnabled) == [false, true])
    }

    // MARK: Choices

    private func choice(_ title: String, details: [RefMenu.Detail] = [], isCurrent: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void = {}) -> RefMenu.Entry {
        .choice(RefMenu.Choice(title: title, details: details, isCurrent: isCurrent, isEnabled: isEnabled, action: action))
    }

    @Test func aChoiceTakesTwoLines() {
        let menu = RefMenu.make([choice("main"), choice("agent/fix-login"), .divider, .command("Show in Finder") {}])
        #expect(heights(menu) == [44, 44, nil, 28])
    }

    @Test func aChoiceKeepsItsTitleForTypingToSelectAndSaysWhetherItsCurrent() {
        let menu = RefMenu.make([choice("main", isCurrent: true), choice("agent/fix-login")])
        #expect(rows(menu).map(\.title) == ["main", "agent/fix-login"])
        #expect(rows(menu).map(\.state) == [.on, .off])
    }

    @Test func choosingAChoiceRunsItsAction() {
        var chosen: [String] = []
        let menu = RefMenu.make([choice("main") { chosen.append("main") }, choice("agent/fix-login") { chosen.append("agent/fix-login") }])
        choose(at: 1, in: menu)
        #expect(chosen == ["agent/fix-login"])
    }

    @Test func anOptionSaysWhetherItsChosenAndRunsItsAction() {
        var chosen: [String] = []
        let menu = RefMenu.make([
            .header("Sort By"),
            .option("Name", isChecked: true) { chosen.append("Name") },
            .option("Uncommitted Changes", isChecked: false) { chosen.append("Uncommitted Changes") },
        ])
        #expect(rows(menu).map(\.title) == ["Sort By", "Name", "Uncommitted Changes"])
        #expect(rows(menu).map(\.state) == [.off, .on, .off])
        #expect(heights(menu) == [24, 28, 28])
        choose(at: 2, in: menu)
        #expect(chosen == ["Uncommitted Changes"])
    }

    @Test func anOptionLeavesRoomForItsCheckmark() throws {
        let options = RefMenu.make([.option("Name", isChecked: true) {}, .option("None", isChecked: false) {}])
        #expect(widths(options) == [120])
        let command = try #require(widths(RefMenu.make([.command("Uncommitted Changes") {}])).first)
        let option = try #require(widths(RefMenu.make([.option("Uncommitted Changes", isChecked: true) {}])).first)
        #expect(option == command + 30)
        // A long option still leaves room for its checkmark after it.
        let long = RefMenu.make([.option(RefMenu.Title(String(repeating: "Uncommitted Changes ", count: 8)), isChecked: true) {}])
        #expect(widths(long) == [480])
    }

    @Test func aChoiceIsAsWideAsItsSecondLineUpToTheLimit() throws {
        let short = RefMenu.make([choice("main")])
        #expect(widths(short) == [120])
        let folder = "~/" + String(repeating: "m", count: 24)
        let medium = RefMenu.make([choice("main", details: [RefMenu.Detail(folder)])])
        let width = try #require(widths(medium).first)
        #expect(width > 120 && width < 480)
        let long = RefMenu.make([choice("main", details: [RefMenu.Detail(String(repeating: "m", count: 200))])])
        #expect(widths(long) == [480])
    }

    @Test func aChoicesSecondLineReadsAsOnePieceOfText() {
        let choice = RefMenu.Choice(title: "agent/add-tests", details: [RefMenu.Detail("Rebasing main · 2 conflicts", color: .red), RefMenu.Detail("~/agents/add-tests")]) {}
        #expect(choice.detailText == "Rebasing main · 2 conflicts · ~/agents/add-tests")
        #expect(choice.details.allSatisfy { !$0.canBeCutShort })
    }

    // MARK: Shortcuts

    private let showInFinder = RefMenu.Shortcut("r", modifiers: [.option, .command])

    @Test func aShortcutReadsTheWayMacOSShowsIt() {
        #expect(showInFinder.modifierSymbols + showInFinder.keySymbol == "⌥⌘R")
        let newWorktree = RefMenu.Shortcut("b", modifiers: [.command, .shift, .option])
        #expect(newWorktree.modifierSymbols + newWorktree.keySymbol == "⌥⇧⌘B")
        let terminal = RefMenu.Shortcut("`", modifiers: .control)
        #expect(terminal.modifierSymbols + terminal.keySymbol == "⌃`")
        #expect(RefMenu.Shortcut("1").modifierSymbols + RefMenu.Shortcut("1").keySymbol == "⌘1")
        #expect(RefMenu.Shortcut("\u{8}").keySymbol == "⌫")
        #expect(RefMenu.Shortcut("\r").keySymbol == "↩")
    }

    @Test func aShortcutTakesRoomAtTheRightOfItsRow() throws {
        let plain = try #require(widths(RefMenu.make([.command("Show in Finder") {}])).first)
        let withShortcut = try #require(widths(RefMenu.make([.command("Show in Finder", shortcut: showInFinder) {}])).first)
        #expect(withShortcut > plain + 24 + textWidth("⌥⌘R") - 1)
    }

    @Test func anItemKeepsItsShortcutForVoiceOverAndTheKeyboard() throws {
        var runs = 0
        let menu = RefMenu.make([
            .command("Show in Finder") {},
            .command("Copy Name") {},
            .choice(RefMenu.Choice(title: "main", shortcut: RefMenu.Shortcut("1")) { runs += 1 }),
        ])
        #expect(rows(menu).map(\.keyEquivalent) == ["", "", "1"])
        #expect(rows(menu)[2].keyEquivalentModifierMask == .command)
        // Pressing it while the menu is open chooses the row.
        _ = NSApplication.shared
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "1", charactersIgnoringModifiers: "1", isARepeat: false, keyCode: 18
        ))
        #expect(menu.performKeyEquivalent(with: event))
        #expect(runs == 1)
    }

    @Test func aChoiceWithoutAShortcutKeepsRoomForTheColumnSoTheCountsLineUp() throws {
        let count = RefMenu.Count("12", color: .orange)
        let without = RefMenu.Choice(title: "agent/fix-login", count: count) {}
        let with = RefMenu.Choice(title: "agent/fix-login", count: count, shortcut: RefMenu.Shortcut("9")) {}
        let alone = try #require(widths(RefMenu.make([.choice(without)])).first)
        let beside = try #require(widths(RefMenu.make([.choice(without), .choice(with)])).first)
        #expect(beside > alone + 24 + textWidth("⌘9") - 1)
        #expect(RefMenu.textRoom(inRow: 300, count: count, shortcutRoom: 40) == RefMenu.textRoom(inRow: 300, count: count) - 40)
    }

    /// An agent's icon in the second line is as dark as the words after it,
    /// though the dim color is partly clear and a symbol's palette applies a
    /// color's opacity a second time (decision 161).
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func anIconInTheSecondLineIsAsDarkAsItsWords(_ appearance: NSAppearance.Name) throws {
        let circle = try #require(NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil))
        let line = RefMenu.detailIcons([circle], color: .secondaryLabelColor, lineBreak: .byClipping, text: "H")
        let attachment = try #require(line.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        let size = line.size()
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width)) * 2, pixelsHigh: Int(ceil(size.height)) * 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = NSSize(width: ceil(size.width), height: ceil(size.height))
        let background: NSColor = appearance == .aqua ? .white : .black
        try #require(NSAppearance(named: appearance)).performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            background.setFill()
            NSRect(origin: .zero, size: rep.size).fill()
            line.draw(at: .zero)
            NSGraphicsContext.restoreGraphicsState()
        }
        // The most ink in a range of columns, as how far a pixel's gray is from
        // the background's, out of 255.
        func ink(_ columns: Range<Int>) -> Int {
            var most = 0
            for x in columns {
                for y in 0..<rep.pixelsHigh {
                    guard let gray = rep.colorAt(x: x, y: y)?.usingColorSpace(.genericGray)?.whiteComponent else { continue }
                    most = max(most, Int(abs(gray - (appearance == .aqua ? 1 : 0)) * 255))
                }
            }
            return most
        }
        let split = Int(attachment.bounds.width) * 2
        let icon = ink(0..<split)
        let words = ink(split..<rep.pixelsWide)
        #expect(words > 60)
        #expect(abs(icon - words) <= 6, "icon \(icon), words \(words)")
    }

    // MARK: Cutting the second line short

    /// With parts as wide as they say, and separators 10 wide.
    private func widths(_ parts: [(Double, Bool)], in room: Double) -> [Double]? {
        RefMenu.detailWidths(of: parts.map { (width: $0.0, canBeCutShort: $0.1) }, separator: 10, in: room)
    }

    @Test func aLineThatFitsIsDrawnAsAlways() {
        // The folder gets what's left, even when a part before it could be cut.
        #expect(widths([(200, true), (30, false), (99, false)], in: 391) == nil)
        // With nothing that can be cut, a line too long is drawn as always too.
        #expect(widths([(400, false), (30, false), (99, false)], in: 391) == nil)
        #expect(widths([(400, true)], in: 391) == nil)
        #expect(widths([], in: 391) == nil)
    }

    @Test func onlyThePartsThatCanBeCutGetShorter() {
        // What can't be cut takes 265 with its separators, the folder keeps 80,
        // and the words get the 46 that's left.
        #expect(widths([(700, true), (56, false), (152, false), (17, false), (300, false)], in: 391) == [46, 56, 152, 17, 80])
        // Words that fit, but leave the folder less than its room, are cut too.
        #expect(widths([(250, true), (30, false), (99, false)], in: 360) == [230, 30, 80])
        // A short folder keeps only what it needs.
        #expect(widths([(400, true), (40, false)], in: 300) == [250, 40])
        // Several parts that can be cut share what's left by their widths.
        #expect(widths([(300, true), (100, true), (99, false)], in: 300) == [150, 50, 80])
    }

    @Test func whatCantBeCutComesBeforeTheFolder() {
        // The words keep a few characters, and the folder gets what's left.
        #expect(widths([(300, true), (330, false), (99, false)], in: 391) == [24, 330, 17])
        // When even that doesn't fit, the line is drawn as always.
        #expect(widths([(300, true), (350, false), (99, false)], in: 391) == nil)
        #expect(widths([(300, true), (400, false), (99, false)], in: 391) == nil)
    }

    // MARK: Cutting a branch's name short

    private let rowFont = NSFont.systemFont(ofSize: 13)
    private let boldFont = NSFont.systemFont(ofSize: 13, weight: .bold)

    private func width(_ title: RefMenu.Title, isHeading: Bool = false) -> Double {
        title.attributed(font: rowFont, color: .labelColor, isHeading: isHeading).size().width
    }

    private func boldWidth(_ text: String) -> Double {
        (text as NSString).size(withAttributes: [.font: boldFont]).width
    }

    private func name(_ part: RefMenu.Title.Part) -> String? {
        if case let .branch(name) = part { name } else { nil }
    }

    private let rebase: RefMenu.Title = "Rebase \(branch: "tm/view-models-exploration") onto \(branch: "tm/relaxed-sammet-e59d15")…"

    @Test func aTitleThatFitsIsAsItWas() {
        #expect(rebase.fitting(width(rebase), font: rowFont).parts == rebase.parts)
        #expect(rebase.fitting(1000, font: rowFont).parts == rebase.parts)
    }

    /// Cutting the whole row in its middle took the space after a name with it,
    /// as in "tm/view-models-explorati…onto".
    @Test func aRowTooLongCutsItsLongestNameAndKeepsTheWordsAroundIt() throws {
        let room = width(rebase) - 12
        let fitted = rebase.fitting(room, font: rowFont)
        #expect(width(fitted) <= room)
        #expect(fitted.parts.count == 5)
        #expect(fitted.parts[0] == .text("Rebase "))
        #expect(fitted.parts[2] == .text(" onto "))
        #expect(fitted.parts[4] == .text("…"))
        // Only the wider name is cut, though that leaves it the narrower one.
        #expect(fitted.parts[3] == .branch("tm/relaxed-sammet-e59d15"))
        let cut = try #require(name(fitted.parts[1]))
        #expect(cut.hasPrefix("tm/view-mod") && cut.hasSuffix("ration") && cut.contains("…"))
        #expect(cut.count < "tm/view-models-exploration".count)
    }

    @Test func aRowFarTooLongCutsBothNamesToTheSameRoom() throws {
        let room = width(rebase) - 160
        let fitted = rebase.fitting(room, font: rowFont)
        #expect(width(fitted) <= room)
        #expect(fitted.plain.hasPrefix("Rebase tm/") && fitted.plain.contains(" onto tm/") && fitted.plain.hasSuffix("15…"))
        let names = fitted.parts.compactMap(name)
        #expect(names.count == 2)
        #expect(names.allSatisfy { $0.contains("…") })
        // Each kept as much as fits in its half, so they're within a letter or two.
        let widths = names.map { boldWidth($0) }
        #expect(abs(widths[0] - widths[1]) < 16)
    }

    @Test func aNameKeepsAFewLettersHoweverLittleRoomThereIs() throws {
        let fitted = rebase.fitting(40, font: rowFont)
        #expect(fitted.parts[0] == .text("Rebase "))
        #expect(fitted.parts[2] == .text(" onto "))
        for cut in fitted.parts.compactMap(name) {
            #expect(cut.contains("…") && cut.count >= 2)
            #expect(boldWidth(cut) <= 24)
        }
    }

    @Test func aTitleWithoutABranchIsLeftForTheRowToCut() {
        let subject = RefMenu.Title("Keep a diff's band headers and buttons in place as the view resizes")
        #expect(subject.fitting(100, font: rowFont).parts == subject.parts)
    }

    @Test func aHeadingCutsItsNameInTheHeadingsFont() throws {
        let heading = RefMenu.Title.branch("tm/view-models-exploration")
        let room = width(heading, isHeading: true) - 30
        let fitted = heading.fitting(room, font: rowFont, isHeading: true)
        #expect(width(fitted, isHeading: true) <= room)
        let cut = try #require(fitted.parts.first.flatMap(name))
        #expect(cut.hasPrefix("tm/view") && cut.hasSuffix("ation") && cut.contains("…"))
        // In a row the same name is bold, so wider, and loses more.
        let inARow = try #require(heading.fitting(room, font: rowFont).parts.first.flatMap(name))
        #expect(inARow.count < cut.count)
    }

    @Test func theLongestNameIsCutAloneWhileItKeepsMostOfItself() {
        // They fit.
        #expect(RefMenu.nameWidths(of: [200, 100], in: 300) == [200, 100])
        #expect(RefMenu.nameWidths(of: [], in: 300) == [])
        // One cut, even when that leaves the longest shorter than the next.
        #expect(RefMenu.nameWidths(of: [183, 182], in: 353) == [171, 182])
        #expect(RefMenu.nameWidths(of: [182, 183], in: 353) == [182, 171])
        // Down to two thirds of itself.
        #expect(RefMenu.nameWidths(of: [180, 180], in: 300) == [120, 180])
    }

    @Test func pastThatTheNamesComeDownToOneWidth() {
        #expect(RefMenu.nameWidths(of: [180, 180], in: 298) == [149, 149])
        // A name narrower than that width stays whole.
        #expect(RefMenu.nameWidths(of: [300, 100], in: 250) == [150, 100])
        #expect(RefMenu.nameWidths(of: [100, 300, 200], in: 400) == [100, 150, 150])
        #expect(RefMenu.nameWidths(of: [200], in: 120) == [120])
        #expect(RefMenu.nameWidths(of: [200, 100], in: -20) == [0, 0])
    }

    @Test func aNameIsCutToAsManyLettersAsFit() {
        let room = boldWidth("ab…yz")
        #expect(RefMenu.cutInMiddle("abcdefxyz", to: room, font: boldFont) == "ab…yz")
        // An odd letter goes to the start.
        #expect(RefMenu.cutInMiddle("abcdefxyz", to: boldWidth("abc…yz"), font: boldFont) == "abc…yz")
        #expect(RefMenu.cutInMiddle("abcdefxyz", to: 0, font: boldFont) == "…")
    }

    // MARK: Return

    private func key(_ code: UInt16) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code
        ))
    }

    @Test func returnChoosesTheHighlightedRow() throws {
        let menu = RefMenu.make([choice("main"), choice("agent/fix-login"), .divider, .command("Show in Finder") {}])
        #expect(RefMenu.itemToChoose(after: try key(36), highlighted: menu.items[1]) === menu.items[1])
        // Enter on the number pad does the same.
        #expect(RefMenu.itemToChoose(after: try key(76), highlighted: menu.items[1]) === menu.items[1])
        #expect(RefMenu.itemToChoose(after: try key(36), highlighted: menu.items[3]) === menu.items[3])
    }

    @Test func otherKeysOrNothingHighlightedChooseNothing() throws {
        let menu = RefMenu.make([choice("main"), choice("agent/fix-login")])
        #expect(RefMenu.itemToChoose(after: try key(36), highlighted: nil) == nil)
        // Escape, and the down arrow.
        #expect(RefMenu.itemToChoose(after: try key(53), highlighted: menu.items[0]) == nil)
        #expect(RefMenu.itemToChoose(after: try key(125), highlighted: menu.items[0]) == nil)
    }

    /// The menu hands the keys to the highlighted row's view only when it takes
    /// them, and that's how a row hears Return.
    @Test func everyRowCanTakeTheKeyboard() {
        let menu = RefMenu.make([.header("main"), choice("agent/fix-login", isCurrent: true), .divider, .command("Delete…", isDestructive: true) {}])
        #expect(menu.items.map { $0.view?.acceptsFirstResponder } == [true, true, nil, true])
    }

    @Test func returnDoesntChooseADisabledRowOrAHeader() throws {
        let menu = RefMenu.make([.header("main"), choice("agent/old-spike", isEnabled: false)])
        for item in menu.items {
            #expect(RefMenu.itemToChoose(after: try key(36), highlighted: item) == nil)
        }
    }

    /// A menu's place lasts while it's open and a moment after, which is when its
    /// commands run, and only while its view is in a window (decision 83).
    @Test func aMenusPlaceLastsAMomentAfterItCloses() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        let left = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 28))
        let right = NSView(frame: NSRect(x: 600, y: 0, width: 200, height: 28))
        window.contentView?.addSubview(left)
        window.contentView?.addSubview(right)

        // A popover opens toward the middle of the window.
        MenuAnchor.opened(in: right, at: right.bounds)
        #expect(MenuAnchor.current(at: .now)?.view === right)
        #expect(MenuAnchor.current(at: .now)?.edgeTowardMiddle == .minX)
        MenuAnchor.opened(in: left, at: left.bounds)
        #expect(MenuAnchor.current(at: .now)?.edgeTowardMiddle == .maxX)

        // It's still there while the menu is open, however long, and for a
        // second once it closes.
        #expect(MenuAnchor.current(at: .now + 60)?.view === left)
        MenuAnchor.closed()
        #expect(MenuAnchor.current(at: .now + 0.5)?.view === left)
        #expect(MenuAnchor.current(at: .now + MenuAnchor.lifetime + 0.5) == nil)

        MenuAnchor.opened(in: left, at: left.bounds)
        left.removeFromSuperview()
        #expect(MenuAnchor.current(at: .now) == nil)
    }
}
