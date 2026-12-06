import AppKit
import ThemeUI

/// The colors of the graph, of branches, and of what git says has changed, which
/// are the color theme's (decisions 27 and 71). Each is always the current
/// theme's, in either appearance, so a view that keeps one only has to draw again
/// when the theme changes. They're fixed rather than system colors, so they don't
/// follow the accent color.
public enum GitColors {
    /// The colors the graph's lanes take turns with, one for each of
    /// `LaneLayout.colors`.
    public static let lanes: [NSColor] = ColorTheme.monokai.colors.lanes.indices.map { lane in
        ColorTheme.following { $0.lanes[lane] }
    }

    /// A remote's colors, which its branches and the local branches that track
    /// them take (decision 134).
    public struct Remote: Sendable {
        /// Clouds, icons, an outlined badge's edge and the ring around `HEAD`.
        public let mark: NSColor
        /// An outlined badge's name.
        public let text: NSColor
        /// The badge and name of the branch checked out here.
        public let fill: NSColor
    }

    /// Each slot of `RemoteOrder`'s colors, which every theme has as many of.
    private static let remotes: [Remote] = ColorTheme.monokai.colors.remotes.indices.map { slot in
        remote { $0.remote(slot) }
    }

    private static let noRemote = remote { $0.noRemote }

    private static func remote(_ color: @escaping @Sendable (ThemeColors) -> RemoteColor) -> Remote {
        Remote(
            mark: ColorTheme.following { color($0).mark },
            text: ColorTheme.following { color($0).text },
            fill: ColorTheme.following { color($0).fill }
        )
    }

    /// The colors of the remote in a slot of `RemoteOrder`, going round again
    /// past the last, or Roga's gray for nil, which is no remote.
    public static func remote(_ slot: Int?) -> Remote {
        guard let slot else { return noRemote }
        return remotes[slot % remotes.count]
    }

    /// How many colors there are for remotes, past which they go round again.
    public static var remoteColorCount: Int { remotes.count }

    /// Text on the filled badge and name of the branch checked out here.
    public static let onCurrent = ColorTheme.following(\.onCurrent)
    /// The tip of the branch being pulled in a pull's dialog, and `HEAD` in the
    /// first run's lane, which are pictures of no branch in particular.
    public static let current = ColorTheme.following(\.current)

    /// What was added, and commits ahead of the upstream.
    public static let green = ColorTheme.following(\.added)
    /// What was removed, and commits behind the upstream.
    public static let red = ColorTheme.following(\.removed)
    /// What was moved or copied.
    public static let blue = ColorTheme.following(\.moved)

    /// A color for each appearance, from its hex values, which is the same in
    /// every theme.
    static func color(light: Int, dark: Int) -> NSColor {
        ThemeColor(light: .srgb(light), dark: .srgb(dark)).color
    }
}
