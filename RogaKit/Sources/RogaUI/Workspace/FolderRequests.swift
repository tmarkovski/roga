import AppKit
import Foundation
import Observation
import SwiftUI

/// Folders Roga was asked to show from outside the app (decision 169): by
/// `roga` in a terminal, by `open -a Roga <folder>`, or by a folder dropped
/// on Roga's Dock icon. macOS delivers each one as an open-documents event,
/// and a request waits here until a window takes it.
///
/// A request goes to the main window highest on screen, which switches to
/// the worktree the folder is in. With no main window open, it goes to a new
/// window. A standalone request, which `roga --standalone` makes, always goes
/// to a new window.
///
/// AppKit hands the event that launched Roga to the app delegate just after
/// SwiftUI's first window has appeared, and the request goes to that window.
/// Once Roga has launched, the delegate takes the events itself
/// (`handle(_:)`), because SwiftUI otherwise opens a window of its own for
/// each one, on top of the window the request goes to.
@MainActor @Observable
public final class FolderRequests {
    /// The one the app delegate hands events to. Windows read it from the
    /// environment.
    public static let shared = FolderRequests()

    struct Request: Hashable, Identifiable {
        let id = UUID()
        /// The folder, as an absolute path.
        var folder: String
        var isStandalone: Bool
        /// The window that takes it, or nil for the next new window.
        var window: UUID?
    }

    /// The requests no window has taken yet, oldest first.
    private(set) var pending: [Request] = []

    /// Opens a Roga window. It comes from the menu commands' environment,
    /// which can open a window when none is open.
    @ObservationIgnored private var openWindow: ((WorkspaceWindow) -> Void)?
    @ObservationIgnored private var hasLaunched = false
    /// The windows showing now, by the ID of what they show.
    @ObservationIgnored private var windows: [UUID: Shown] = [:]

    /// The windows that appeared new while Roga was launching, as the one
    /// SwiftUI opens at launch does, rather than ones macOS restored. It
    /// outlasts `windows`, because SwiftUI has the launch window disappear
    /// and appear again while Roga launches.
    @ObservationIgnored private var launchWindows: Set<UUID> = []

    private struct Shown {
        weak var window: NSWindow?
        var isStandalone: Bool
    }

    init() {}

    // MARK: - From the app

    /// The `keyAEPropData` parameter of an open-documents event that asks
    /// for a standalone window. The `roga` helper sends it.
    public nonisolated static let standaloneMarker = "standalone"

    /// Takes an open-documents event once Roga has launched. AppKit's own
    /// handler is replaced then, so this one is the only one to see it.
    public func handle(_ event: NSAppleEventDescriptor) {
        add(Self.folders(in: event), isStandalone: Self.asksForStandalone(event))
    }

    /// Takes the folders of the event that launched Roga, which AppKit hands
    /// to the app delegate's `application(_:open:)`. The event is AppKit's
    /// current one while that runs.
    public func handleLaunchEvent(_ urls: [URL], event: NSAppleEventDescriptor?) {
        add(urls.filter(\.isFileURL).map { $0.path(percentEncoded: false) }, isStandalone: event.map(Self.asksForStandalone) ?? false)
    }

    /// Called once Roga has launched. A moment later, once SwiftUI's own
    /// windows have appeared, a request that's still waiting for a new window
    /// goes to a window that's open, or opens one.
    public func didFinishLaunching() {
        Task { await settle() }
    }

    /// What `didFinishLaunching` does, `after` the moment it waits.
    func settle(after delay: Duration = .milliseconds(300)) async {
        try? await Task.sleep(for: delay)
        hasLaunched = true
        route(pending.filter { $0.window == nil }.map(\.id))
    }

    /// Keeps the menu commands' action for opening a window.
    public func keep(_ openWindow: OpenWindowAction) {
        self.openWindow = { openWindow(value: $0) }
    }

    /// Keeps something else for opening a window, for tests.
    func keep(opening: @escaping (WorkspaceWindow) -> Void) {
        openWindow = opening
    }

    /// The folders in an open-documents event's direct object, which is a
    /// list of file URLs, or one.
    nonisolated static func folders(in event: NSAppleEventDescriptor) -> [String] {
        guard let items = event.paramDescriptor(forKeyword: keyDirectObject) else { return [] }
        let descriptors = items.numberOfItems == 0 ? [items] : (1 ... items.numberOfItems).compactMap { items.atIndex($0) }
        return descriptors.compactMap { $0.fileURLValue.map { standardized($0.path(percentEncoded: false)) } }
    }

    nonisolated static func asksForStandalone(_ event: NSAppleEventDescriptor) -> Bool {
        event.paramDescriptor(forKeyword: keyAEPropData)?.stringValue == standaloneMarker
    }

    // MARK: - Routing

    func add(_ folders: [String], isStandalone: Bool) {
        let added = folders.map { Request(folder: Self.standardized($0), isStandalone: isStandalone) }
        pending += added
        route(added.map(\.id))
    }

    /// Picks the window a request goes to.
    ///
    /// - A request for the main window goes to the one highest on screen.
    /// - A standalone request goes to the window SwiftUI opened at launch,
    ///   which turns into the standalone window, so that `roga --standalone`
    ///   with Roga not running shows that one window.
    /// - Otherwise it waits for a new window. While Roga is launching, that's
    ///   the first window to appear. Once it has launched, it opens one.
    ///
    /// A window opens before this returns, and may take a request then, so
    /// it looks each one up as it comes to it, and has no hold on `pending`
    /// while a window opens.
    private func route(_ ids: [Request.ID]) {
        for id in ids {
            guard let index = pending.firstIndex(where: { $0.id == id }) else { continue }
            let isStandalone = pending[index].isStandalone
            let target = isStandalone
                ? (hasLaunched ? nil : windows.first { launchWindows.contains($0.key) && !$0.value.isStandalone }?.key)
                : frontMainWindow()
            pending[index].window = target
            if target == nil, hasLaunched {
                openWindow?(WorkspaceWindow(isStandalone: isStandalone))
            }
        }
    }

    /// The main window highest on screen, or else any main window, such as
    /// one in the Dock or one whose NSWindow isn't known yet.
    private func frontMainWindow() -> UUID? {
        let main = windows.filter { !$0.value.isStandalone }
        for window in NSApp?.orderedWindows ?? [] {
            if let (id, _) = main.first(where: { $0.value.window === window }) { return id }
        }
        return main.first?.key
    }

    /// A path without `.`, `..` or a trailing slash.
    private nonisolated static func standardized(_ path: String) -> String {
        let standardized = URL(filePath: path).standardized.path(percentEncoded: false)
        return standardized.count > 1 && standardized.hasSuffix("/") ? String(standardized.dropLast()) : standardized
    }

    // MARK: - From windows

    /// A window started showing. A new one, which shows nothing yet, takes
    /// the oldest request that waits for a new window and that it can show:
    /// a standalone window takes only standalone requests.
    func windowAppeared(_ id: UUID, window: NSWindow?, isNew: Bool, isStandalone: Bool) -> Request? {
        if isNew, !hasLaunched { launchWindows.insert(id) }
        windows[id] = Shown(window: window ?? windows[id]?.window, isStandalone: isStandalone)
        guard isNew, let index = pending.firstIndex(where: { $0.window == nil && (!isStandalone || $0.isStandalone) }) else {
            return nil
        }
        return pending.remove(at: index)
    }

    func windowDisappeared(_ id: UUID) {
        windows[id] = nil
        // A request that was on its way to this window goes elsewhere.
        route(pending.filter { $0.window == id }.map(\.id))
    }

    /// Tells which NSWindow shows what `id` names, once the view is in one.
    func window(_ id: UUID, is window: NSWindow) {
        windows[id]?.window = window
    }

    /// Says that a window now shows one repository alone.
    func windowBecameStandalone(_ id: UUID) {
        windows[id]?.isStandalone = true
    }

    /// The oldest request sent to this window, which the window takes.
    func take(for id: UUID) -> Request? {
        guard let index = pending.firstIndex(where: { $0.window == id }) else { return nil }
        return pending.remove(at: index)
    }
}

/// Hands on the NSWindow a view is in, each time it moves to one.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReadingView {
        let view = ReadingView()
        view.found = found
        return view
    }

    func updateNSView(_ view: ReadingView, context: Context) {
        view.found = found
    }

    final class ReadingView: NSView {
        var found: (NSWindow) -> Void = { _ in }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}

/// Keeps the menu commands' action for opening a window, for requests that
/// arrive with no window open. Commands can open windows when no window is.
public struct FolderRequestCommands: Commands {
    let requests: FolderRequests
    @Environment(\.openWindow) private var openWindow

    public init(requests: FolderRequests) {
        self.requests = requests
    }

    public var body: some Commands {
        let _ = requests.keep(openWindow)
        // Empty, but a group of some kind is what has SwiftUI read the body.
        CommandGroup(after: .help) {}
    }
}
