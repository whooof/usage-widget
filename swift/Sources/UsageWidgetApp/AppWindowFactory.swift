import AppKit
import SwiftUI

@MainActor
enum AppWindowFactory {
    static func make<Content: View>(rootView: Content, resizable: Bool = false) -> NSWindow {
        make(contentViewController: NSHostingController(rootView: rootView), resizable: resizable)
    }

    static func make(contentViewController: NSViewController, resizable: Bool = false) -> NSWindow {
        let window = NSWindow(contentViewController: contentViewController)
        window.styleMask = resizable
            ? [.titled, .closable, .miniaturizable, .resizable]
            : [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return window
    }

    static func present(_ window: NSWindow?, title: String) {
        guard let window else { return }
        window.title = title
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}
