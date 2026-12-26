import AppKit
import SwiftUI

/// Same direct-NSWindow pattern as SettingsWindowController (see its doc
/// comment).
@MainActor
final class LogsWindowController: NSObject, NSWindowDelegate {
    static let shared = LogsWindowController()

    private var window: NSWindow?

    func windowWillClose(_ notification: Notification) {
        // Release the hosted view and its polling subscription when closed.
        window?.contentViewController = nil
        window = nil
    }

    func show(model: AppModel) {
        if window == nil {
            let win = AppWindowFactory.make(rootView: LogsView(model: model), resizable: true)
            win.delegate = self
            window = win
        }
        AppWindowFactory.present(window, title: model.strings.logsTitle)
    }
}
