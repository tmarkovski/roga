import AppKit
import GitRunner
import SwiftUI
import ThemeUI

/// About Roga in the app menu, which opens Roga's own About window in place of
/// the standard panel (decision 130).
public struct AboutCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Roga") { openWindow(id: AboutView.windowID) }
        }
    }
}

/// The About window: the house on a hill at dusk on the left, which shuffles
/// or turns around now and then and turns around when it's clicked, and what
/// Roga is on the right (decision 130). The window can't be resized.
public struct AboutView: View {
    /// The window's identifier, for opening it.
    public static let windowID = "about"
    static let size = CGSize(width: 800, height: 540)

    /// How tall the title bar is, which the window's top runs under.
    static let titleBarHeight: CGFloat = {
        let content = CGRect(origin: .zero, size: size)
        return NSWindow.frameRect(forContentRect: content, styleMask: [.titled, .closable]).height - content.height
    }()

    public init() {}

    public var body: some View {
        HStack(spacing: 0) {
            // The hills and the sun's glow reach past the stage, as they do
            // past the landing page's, and stop at its edge.
            AboutStage()
                .frame(width: AboutScene.size.width, height: AboutScene.size.height)
                .clipped()
            AboutDetails()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(AboutColors.paper)
        .ignoresSafeArea()
        // SwiftUI makes the window as tall as this view plus the title bar,
        // though the view runs under the title bar. Laid out as tall as the
        // rest of the window, it fills the window, with nothing left over at
        // the bottom.
        .frame(height: Self.size.height - Self.titleBarHeight)
    }
}

// MARK: The stage

/// The dusk of the landing page, with the house standing on the near hill as
/// one shape against the sky, which shows through its windows. Every so often,
/// while the window is in front, the house turns around or shuffles, taking
/// turns, and a click turns it around. Someone who asked for less motion, or
/// turned the house's animations off, sees it stand still, and a click turns
/// it straight round.
struct AboutStage: View {
    /// How long after the window opens the first move plays, and how long
    /// apart the rest are.
    static let firstWait: Duration = .seconds(1.6)
    static let interval: Duration = .seconds(9)

    @AppStorage(UserDefaults.animatesHouseKey) private var animatesHouse = true
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.appearsActive) private var appearsActive

    @State private var facing = 1.0
    @State private var move: AboutHouseMove?
    @State private var moveStart = Date.distantPast
    /// How many moves have played by themselves, which says which is next.
    @State private var played = 0
    /// How many times the house was clicked, so that after a click the next
    /// move waits a whole interval.
    @State private var clicks = 0

    private var moves: Bool {
        animatesHouse && !reducesMotion
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: move == nil)) { timeline in
                let moment = moment(at: timeline.date)
                Canvas { context, size in
                    AboutScene.drawSky(in: context, size: size)
                    AboutScene.drawHouse(moment, in: context)
                }
            }
            .accessibilityHidden(true)

            Button(action: clicked) {
                Color.clear
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(width: AboutScene.houseTarget.width, height: AboutScene.houseTarget.height)
            .offset(x: AboutScene.houseTarget.minX, y: AboutScene.houseTarget.minY)
            .accessibilityLabel("Turn the House Around")

            // South Slavic parents warn children that Baba Roga comes at night
            // for those who misbehave. This is that warning, turned to git,
            // without naming her.
            Text("Commit before dark,\nor I’ll come and take your changes.")
                .font(.system(size: 11).italic())
                .lineSpacing(2)
                .foregroundStyle(AboutColors.caption)
                .frame(width: 236, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(EdgeInsets(top: 0, leading: 22, bottom: 18, trailing: 0))
                .allowsHitTesting(false)
        }
        .task(id: Schedule(clicks: clicks, plays: moves && appearsActive)) {
            guard moves, appearsActive else { return }
            var wait = played == 0 && clicks == 0 ? Self.firstWait : Self.interval
            while (try? await Task.sleep(for: wait)) != nil {
                wait = Self.interval
                guard move == nil else { continue }
                played += 1
                start(played.isMultiple(of: 2) ? .shuffle : .turn)
            }
        }
        .task(id: moveStart) {
            guard let move, (try? await Task.sleep(for: .seconds(move.duration))) != nil else { return }
            facing = move.facing(after: facing)
            self.move = nil
        }
    }

    private struct Schedule: Hashable {
        var clicks: Int
        var plays: Bool
    }

    private func moment(at date: Date) -> AboutHouseMoment {
        guard let move, moves else { return .standing(facing: facing) }
        return move.moment(at: date.timeIntervalSince(moveStart), facing: facing)
    }

    private func clicked() {
        clicks += 1
        guard moves else {
            facing = -facing
            return
        }
        if move == nil {
            start(.turn)
        }
    }

    private func start(_ move: AboutHouseMove) {
        self.move = move
        moveStart = .now
    }
}

/// How the stage is drawn: the landing page's dusk, from its hero's sky, sun
/// and hills, and where the house stands in it.
enum AboutScene {
    static let size = CGSize(width: 440, height: 540)

    /// Where on the stage the house's feet stand, which is on the near hill,
    /// and how much smaller than the mark's coordinates it's drawn.
    static let foot = CGPoint(x: 150, y: 458)
    static let scale: CGFloat = 1.0 / 3
    /// The point of the mark that stands on `foot`. The house turns around it.
    static let pivot = CGPoint(x: 615, y: HouseRig.floor)

    /// Where a click turns the house around: wherever the house is drawn,
    /// facing either way, but not the air it hops into.
    static let houseTarget = CGRect(x: 60, y: 262, width: 180, height: 200)

    /// The hills, from the furthest to the nearest, as ellipses whose middles
    /// and half sizes are shares of the stage, as the landing page draws them.
    static let hills: [(middle: CGPoint, radii: CGSize, color: Color)] = [
        (CGPoint(x: 0.34, y: 1.16), CGSize(width: 1.2, height: 0.34), AboutColors.farHill),
        (CGPoint(x: 0.98, y: 1.10), CGSize(width: 0.6, height: 0.30), AboutColors.middleHill),
        (CGPoint(x: 0.06, y: 1.08), CGSize(width: 0.7, height: 0.26), AboutColors.nearHill),
    ]

    /// Where the mark's coordinates go on the stage for this moment.
    static func transform(for moment: AboutHouseMoment) -> CGAffineTransform {
        // A scale of nothing has no way back, so it stops just short of edge
        // on, as setup's house does.
        let facing = moment.facing < 0 ? min(moment.facing, -0.04) : max(moment.facing, 0.04)
        return CGAffineTransform(translationX: -pivot.x, y: -pivot.y)
            .concatenating(CGAffineTransform(scaleX: facing, y: moment.squash))
            .concatenating(CGAffineTransform(translationX: 0, y: -moment.lift))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: foot.x, y: foot.y))
    }

    static func drawSky(in context: GraphicsContext, size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        context.fill(
            Path(bounds),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: AboutColors.skyTop, location: 0),
                    .init(color: AboutColors.skyMiddle, location: 0.48),
                    .init(color: AboutColors.skyLow, location: 0.8),
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )

        // The sun, low on the right, as a soft glow that's taller than it's
        // wide.
        var sun = context
        let radius = size.width * 0.3
        sun.translateBy(x: size.width * 0.9, y: size.height * 0.62)
        sun.scaleBy(x: 1, y: size.height * 0.36 / radius)
        sun.fill(
            Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: AboutColors.sun, location: 0),
                    .init(color: AboutColors.sun.opacity(0), location: 0.7),
                ]),
                center: .zero,
                startRadius: 0,
                endRadius: radius
            )
        )

        for hill in hills {
            let middle = CGPoint(x: hill.middle.x * size.width, y: hill.middle.y * size.height)
            let radii = CGSize(width: hill.radii.width * size.width, height: hill.radii.height * size.height)
            let oval = CGRect(x: middle.x - radii.width, y: middle.y - radii.height, width: radii.width * 2, height: radii.height * 2)
            context.fill(Path(ellipseIn: oval), with: .color(hill.color))
        }
    }

    static func drawHouse(_ moment: AboutHouseMoment, in context: GraphicsContext) {
        var context = context
        context.concatenate(transform(for: moment))
        HouseFigure.draw(moment.pose, color: AboutColors.nearHill, rearColor: AboutColors.nearHill, thickness: 1, in: context)
    }
}

// MARK: The details

/// What Roga is: its name, its version, the git it runs and its license, with
/// the links people look for in an About window.
struct AboutDetails: View {
    @Environment(GitProvider.self) private var gitProvider
    @Environment(Updates.self) private var updates
    @Environment(\.openURL) private var openURL
    @State private var showsAcknowledgements = false

    private let version = AboutLinks.version(info: Bundle.main.infoDictionary)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The wordmark's own file leaves a margin around the letters, and
            // the letters line up with the words under them.
            Wordmark(width: 128, color: AboutColors.ink)
                .padding(.leading, -4)
                .padding(.top, -4)
            Text("Rather Opinionated Git App")
                .font(.system(size: 13))
                .foregroundStyle(AboutColors.muted)
                .padding(.top, 8)

            HStack(spacing: 8) {
                Text(version.map { "Version \($0)" } ?? "Development Build")
                    .font(.system(size: 15, weight: .semibold))
                if AboutLinks.isBeta(version) {
                    Text("Beta")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AboutColors.muted)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .overlay {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(AboutColors.badge, lineWidth: 1)
                        }
                }
            }
            .padding(.top, 26)
            Text("A fast, native Git client for the Mac, made for reviewing what your agents wrote.")
                .font(.system(size: 13))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 0) {
                AboutLine()
                AboutFact(title: "Git") { gitText }
                AboutLine()
                AboutFact(title: "License") {
                    Text("Apache License 2.0")
                }
                AboutLine()
            }
            .padding(.top, 22)

            HStack(spacing: 8) {
                if updates.canUpdate {
                    Button("Check for Updates…") { updates.checkForUpdates() }
                        .buttonStyle(AboutButtonStyle(isPrimary: true))
                }
                Button("Release Notes") { openURL(AboutLinks.releaseNotes(for: version)) }
                    .buttonStyle(AboutButtonStyle(isPrimary: false))
            }
            .padding(.top, 20)

            Spacer(minLength: 16)

            HStack(spacing: 14) {
                AboutLink(title: "roga.sh") { openURL(AboutLinks.website) }
                AboutLink(title: "GitHub") { openURL(AboutLinks.repository) }
                AboutLink(title: "Acknowledgements") { showsAcknowledgements = true }
                    .popover(isPresented: $showsAcknowledgements, arrowEdge: .top) {
                        AboutAcknowledgements()
                    }
            }
        }
        .foregroundStyle(AboutColors.ink)
        .padding(EdgeInsets(top: 48, leading: 40, bottom: 24, trailing: 40))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var gitText: some View {
        switch gitProvider.state {
        case .ready(let git):
            VStack(alignment: .leading, spacing: 2) {
                Text(git.installation.version.description)
                Text(git.installation.executable)
                    .foregroundStyle(AboutColors.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.system(size: 11.5, design: .monospaced))
            .textSelection(.enabled)
        case .locating:
            Text("Looking for git…")
                .foregroundStyle(AboutColors.muted)
        case .failed:
            Text("Not found")
                .foregroundStyle(AboutColors.muted)
        }
    }
}

/// A line between the facts.
private struct AboutLine: View {
    var body: some View {
        Rectangle()
            .fill(AboutColors.line)
            .frame(height: 1)
    }
}

/// A fact about this copy of Roga, with its name in a column of its own.
private struct AboutFact<Value: View>: View {
    let title: String
    @ViewBuilder var value: Value

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(AboutColors.muted)
                .frame(width: 56, alignment: .leading)
            value
        }
        .font(.system(size: 12))
        .padding(.vertical, 9)
    }
}

/// Small gray words that open something, which darken and underline under
/// the pointer.
private struct AboutLink: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11))
                .underline(isHovered)
                .foregroundStyle(isHovered ? AboutColors.ink : AboutColors.muted)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// What Roga is built with that others made.
private struct AboutAcknowledgements: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Acknowledgements")
                .font(.system(size: 13, weight: .semibold))
            ForEach(AboutLinks.acknowledgements, id: \.name) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Button(item.name) { openURL(item.address) }
                        .buttonStyle(.link)
                        .font(.system(size: 13, weight: .medium))
                    Text("\(item.use) · \(item.license)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(width: 260, alignment: .leading)
    }
}

/// The About window's two buttons, shaped as a dialog's are, in the paper and
/// ink of the window's side.
private struct AboutButtonStyle: ButtonStyle {
    let isPrimary: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .foregroundStyle(isPrimary ? AboutColors.onInk : AboutColors.ink)
            .background(isPrimary ? AboutColors.ink : AboutColors.well, in: shape)
            .opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.75 : 1)
            .contentShape(shape)
    }
}

// MARK: Links and colors

/// Where the About window's links go, and what it says about the version.
nonisolated enum AboutLinks {
    static let website = URL(string: "https://roga.sh")!
    static let repository = URL(string: "https://github.com/tmarkovski/roga")!

    struct Acknowledgement {
        let name: String
        let use: String
        let license: String
        let address: URL
    }

    static let acknowledgements = [
        Acknowledgement(name: "Sparkle", use: "Updates", license: "MIT License", address: URL(string: "https://sparkle-project.org")!),
        Acknowledgement(name: "Lucide", use: "Icons", license: "ISC License", address: URL(string: "https://lucide.dev")!),
    ]

    /// The version a release was built with, or nil for a development build,
    /// whose version is 0.0.0.
    static func version(info: [String: Any]?) -> String? {
        guard let version = info?["CFBundleShortVersionString"] as? String, !version.isEmpty, version != "0.0.0" else { return nil }
        return version
    }

    /// Roga is in beta until 1.0.0.
    static func isBeta(_ version: String?) -> Bool {
        guard let version, let major = version.split(separator: ".").first.flatMap({ Int($0) }) else { return true }
        return major < 1
    }

    /// The release's notes on GitHub, which every tag from `v0.0.1` has, or
    /// the list of releases for a development build.
    static func releaseNotes(for version: String?) -> URL {
        guard let version else { return repository.appending(path: "releases") }
        return repository.appending(path: "releases/tag/v\(version)")
    }
}

/// The About window's colors: the landing page's paper and ink on the right,
/// and its dusk on the left, which is the same in both appearances.
enum AboutColors {
    static let paper = color(light: 0xFAF6EE, dark: 0x1B1A14)
    static let ink = color(light: 0x16150E, dark: 0xF5F0E6)
    /// Words on ink, in the main button.
    static let onInk = color(light: 0xFFFFFF, dark: 0x16150E)
    static let muted = color(light: 0x6A665A, dark: 0xA9A394)
    static let line = color(light: 0xDCD5C6, dark: 0x3A372D)
    /// Behind the button that isn't the main one.
    static let well = color(light: 0xEFE8DA, dark: 0x2B2920)
    static let badge = color(light: 0xBDB6A6, dark: 0x5A564A)

    static let skyTop = Color(nsColor: .srgb(0xFFE2BD))
    static let skyMiddle = Color(nsColor: .srgb(0xF7A35C))
    static let skyLow = Color(nsColor: .srgb(0xE35D17))
    static let sun = Color(nsColor: .srgb(0xFFF4DE, alpha: 0.9))
    static let farHill = Color(nsColor: .srgb(0xC2470A))
    static let middleHill = Color(nsColor: .srgb(0x943003))
    /// The near hill, which the house is drawn in too.
    static let nearHill = Color(nsColor: .srgb(0x5E1D04))
    /// The warning's words, on the near hill.
    static let caption = Color(nsColor: .srgb(0xF3D3B8))

    private static func color(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .srgb(dark) : .srgb(light)
        })
    }
}
