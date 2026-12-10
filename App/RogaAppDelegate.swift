import AppKit
import RogaUI

/// Hands Roga the folders it's asked to open, by `roga` in a terminal, by
/// `open -a Roga <folder>` or by a folder dropped on the Dock icon (decision
/// 169). `FolderRequests` decides which window shows each one.
final class RogaAppDelegate: NSObject, NSApplicationDelegate {
    /// Roga takes open-documents events itself, the one that launched it
    /// included. Left to AppKit, each one would also make SwiftUI open a
    /// window of its own, as the launch event does when macOS has restored
    /// windows.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(openDocuments(_:withReply:)),
            forEventClass: AEEventClass(kCoreEventClass),
            andEventID: AEEventID(kAEOpenDocuments)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FolderRequests.shared.didFinishLaunching()
    }

    @objc private func openDocuments(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        FolderRequests.shared.handle(event)
    }
}
