import AppKit
import Foundation
import Testing
@testable import RogaUI

/// Folders asked for from outside Roga, by `roga` in a terminal, `open -a`
/// or the Dock (decision 169), and which window each one goes to.
@MainActor
struct FolderRequestsTests {
    /// An open-documents event for `folders`, as LaunchServices sends it,
    /// with `roga --standalone`'s marker when `standalone`.
    func event(_ folders: [String], standalone: Bool = false) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEOpenDocuments),
            targetDescriptor: nil,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        let list = NSAppleEventDescriptor.list()
        for folder in folders {
            list.insert(NSAppleEventDescriptor(fileURL: URL(filePath: folder, directoryHint: .isDirectory)), at: 0)
        }
        event.setParam(list, forKeyword: keyDirectObject)
        if standalone {
            event.setParam(NSAppleEventDescriptor(string: FolderRequests.standaloneMarker), forKeyword: keyAEPropData)
        }
        return event
    }

    /// Requests whose windows were opened, and the windows they asked for.
    final class Opened {
        var windows: [WorkspaceWindow] = []
    }

    func launched(_ requests: FolderRequests) async -> Opened {
        let opened = Opened()
        requests.keep { opened.windows.append($0) }
        await requests.settle(after: .zero)
        return opened
    }

    // MARK: - Reading events

    @Test func readsTheFoldersAndTheStandaloneMarker() {
        let plain = event(["/work/api", "/work/web"])
        #expect(Set(FolderRequests.folders(in: plain)) == ["/work/api", "/work/web"])
        #expect(!FolderRequests.asksForStandalone(plain))
        #expect(FolderRequests.asksForStandalone(event(["/work/api"], standalone: true)))
    }

    @Test func readsAnEventWithOneFolderRatherThanAList() {
        let single = event([])
        single.setParam(NSAppleEventDescriptor(fileURL: URL(filePath: "/work/api", directoryHint: .isDirectory)), forKeyword: keyDirectObject)
        #expect(FolderRequests.folders(in: single) == ["/work/api"])
    }

    // MARK: - While launching

    @Test func theLaunchWindowTakesTheLaunchEventsFolder() {
        let requests = FolderRequests()
        let window = UUID()
        #expect(requests.windowAppeared(window, window: nil, isNew: true, isStandalone: false) == nil)
        requests.handleLaunchEvent([URL(filePath: "/work/api/Sources/")], event: event(["/work/api/Sources"]))
        let taken = requests.take(for: window)
        #expect(taken?.folder == "/work/api/Sources")
        #expect(taken?.isStandalone == false)
        #expect(requests.pending.isEmpty)
    }

    @Test func aFirstWindowThatAppearsLaterTakesIt() {
        let requests = FolderRequests()
        requests.handleLaunchEvent([URL(filePath: "/work/api")], event: nil)
        let taken = requests.windowAppeared(UUID(), window: nil, isNew: true, isStandalone: false)
        #expect(taken?.folder == "/work/api")
        #expect(requests.pending.isEmpty)
    }

    @Test func aStandaloneRequestTurnsTheLaunchWindowIntoTheStandaloneWindow() async {
        let requests = FolderRequests()
        let window = UUID()
        _ = requests.windowAppeared(window, window: nil, isNew: true, isStandalone: false)
        requests.handleLaunchEvent([URL(filePath: "/work/api")], event: event(["/work/api"], standalone: true))
        let taken = requests.take(for: window)
        #expect(taken?.isStandalone == true)
        requests.windowBecameStandalone(window)
        let opened = await launched(requests)
        #expect(opened.windows.isEmpty)
    }

    /// SwiftUI has the launch window disappear and appear again while Roga
    /// launches, by when it shows the worktree selected last.
    @Test func theLaunchWindowStaysTheLaunchWindowWhenItAppearsAgain() async {
        let requests = FolderRequests()
        let window = UUID()
        _ = requests.windowAppeared(window, window: nil, isNew: true, isStandalone: false)
        requests.windowDisappeared(window)
        _ = requests.windowAppeared(window, window: nil, isNew: false, isStandalone: false)
        requests.handleLaunchEvent([URL(filePath: "/work/api")], event: event(["/work/api"], standalone: true))
        #expect(requests.take(for: window)?.isStandalone == true)
        let opened = await launched(requests)
        #expect(opened.windows.isEmpty)
    }

    @Test func aRestoredWindowDoesntTakeAStandaloneRequestSoANewWindowOpens() async {
        let requests = FolderRequests()
        let restored = UUID()
        _ = requests.windowAppeared(restored, window: nil, isNew: false, isStandalone: false)
        requests.handleLaunchEvent([URL(filePath: "/work/api")], event: event(["/work/api"], standalone: true))
        #expect(requests.take(for: restored) == nil)
        let opened = await launched(requests)
        #expect(opened.windows.map(\.isStandalone) == [true])
        let standalone = opened.windows[0]
        let taken = requests.windowAppeared(standalone.id, window: nil, isNew: true, isStandalone: true)
        #expect(taken?.folder == "/work/api")
    }

    // MARK: - Once launched

    @Test func goesToTheMainWindowAndNeverToAStandaloneOne() async {
        let requests = FolderRequests()
        let opened = await launched(requests)
        let standalone = UUID()
        let main = UUID()
        _ = requests.windowAppeared(standalone, window: nil, isNew: false, isStandalone: true)
        _ = requests.windowAppeared(main, window: nil, isNew: false, isStandalone: false)
        requests.handle(event(["/work/web"]))
        #expect(requests.take(for: standalone) == nil)
        #expect(requests.take(for: main)?.folder == "/work/web")
        #expect(opened.windows.isEmpty)
    }

    @Test func opensAWindowWhenNoMainWindowIsOpen() async {
        let requests = FolderRequests()
        let opened = await launched(requests)
        _ = requests.windowAppeared(UUID(), window: nil, isNew: false, isStandalone: true)
        requests.handle(event(["/work/web"]))
        #expect(opened.windows.map(\.isStandalone) == [false])
        let taken = requests.windowAppeared(opened.windows[0].id, window: nil, isNew: true, isStandalone: false)
        #expect(taken?.folder == "/work/web")
    }

    @Test func alwaysOpensAWindowForAStandaloneRequest() async {
        let requests = FolderRequests()
        let opened = await launched(requests)
        let main = UUID()
        _ = requests.windowAppeared(main, window: nil, isNew: false, isStandalone: false)
        requests.handle(event(["/work/web"], standalone: true))
        #expect(requests.take(for: main) == nil)
        #expect(opened.windows.map(\.isStandalone) == [true])
    }

    /// SwiftUI draws a window it's asked to open before `openWindow`
    /// returns, and the window takes its request then.
    @Test func aWindowThatTakesItsRequestAsItOpensTakesOnlyItsOwn() async {
        let requests = FolderRequests()
        await requests.settle(after: .zero)
        var taken: [String] = []
        requests.keep { window in
            if let request = requests.windowAppeared(window.id, window: nil, isNew: true, isStandalone: window.isStandalone) {
                taken.append(request.folder)
            }
        }
        requests.handle(event(["/work/api", "/work/web"], standalone: true))
        #expect(Set(taken) == ["/work/api", "/work/web"])
        #expect(requests.pending.isEmpty)
    }

    @Test func aMainWindowThatClosesHandsItsRequestOn() async {
        let requests = FolderRequests()
        let opened = await launched(requests)
        let main = UUID()
        _ = requests.windowAppeared(main, window: nil, isNew: false, isStandalone: false)
        requests.handle(event(["/work/web"]))
        requests.windowDisappeared(main)
        #expect(requests.take(for: main) == nil)
        #expect(opened.windows.count == 1)
    }

    @Test func aNewStandaloneWindowLeavesRequestsForTheMainWindow() async {
        let requests = FolderRequests()
        requests.handleLaunchEvent([URL(filePath: "/work/api")], event: nil)
        #expect(requests.windowAppeared(UUID(), window: nil, isNew: true, isStandalone: true) == nil)
        #expect(requests.pending.count == 1)
    }

    // MARK: - Windows saved before standalone windows

    @Test func aWindowSavedWithoutTheStandaloneFlagComesBackAsAMainWindow() throws {
        let id = UUID()
        let saved = #"{"id":"\#(id.uuidString)","selection":{"repository":"/work/api/.git","worktree":"/work/api"}}"#
        let window = try JSONDecoder().decode(WorkspaceWindow.self, from: Data(saved.utf8))
        #expect(window.id == id)
        #expect(window.selection == WorktreeSelection(repository: "/work/api/.git", worktree: "/work/api"))
        #expect(!window.isStandalone)
        let again = try JSONDecoder().decode(WorkspaceWindow.self, from: JSONEncoder().encode(WorkspaceWindow(isStandalone: true)))
        #expect(again.isStandalone)
    }
}
