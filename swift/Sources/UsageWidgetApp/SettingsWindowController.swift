import AppKit
import SwiftUI

/// Owns the Settings window directly instead of relying on SwiftUI's
/// `Settings` scene + the `showSettingsWindow:` selector — that selector
/// routes through the key-window responder chain, which an LSUIElement
/// (accessory) app like this one often doesn't have, so it can silently
/// no-op. Building the window ourselves makes "open settings" unconditional.
///
/// A plain window is fine here: the menu-bar popover is a manually-managed
/// panel (see StatusBarController) that only closes on a genuine
/// outside-the-app click, so this window becoming key never affects it.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let win = AppWindowFactory.make(rootView: SettingsView(model: model), resizable: true)
            win.setContentSize(NSSize(width: 550, height: 580))
            win.delegate = self
            window = win
        }
        AppWindowFactory.present(window, title: model.strings.settingsTitle)
    }
}
