import AppKit
import RogaUI

/// Hands Roga the folders it's asked to open, by `roga` in a terminal, by
/// `open -a Roga <folder>` or by a folder dropped on the Dock icon (decision
/// 169). `FolderRequests` decides which window shows each one.
final class RogaAppDelegate: NSObject, NSApplicationDelegate {
    /// The event that launched Roga, which AppKit hands on once SwiftUI's
    /// first window has appeared. That window takes the folder.
    func application(_ application: NSApplication, open urls: [URL]) {
        FolderRequests.shared.handleLaunchEvent(urls, event: NSAppleEventManager.shared().currentAppleEvent)
    }

    /// From now on Roga takes open-documents events itself. Left to AppKit,
    /// each one would also make SwiftUI open a window of its own.
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(openDocuments(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments)
        )
        FolderRequests.shared.didFinishLaunching()
    }

    @objc private func openDocuments(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        FolderRequests.shared.handle(event)
    }
}
