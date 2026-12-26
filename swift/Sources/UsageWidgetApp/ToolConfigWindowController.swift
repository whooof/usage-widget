import AppKit
import SwiftUI

/// Same direct-NSWindow pattern as SettingsWindowController (see its doc
/// comment) — opened by clicking a tool card in the popover.
@MainActor
final class ToolConfigWindowController: NSObject, NSWindowDelegate {
    static let shared = ToolConfigWindowController()

    private var window: NSWindow?
    private var hosting: NSHostingController<AnyView>?

    func windowWillClose(_ notification: Notification) {
        hosting?.rootView = AnyView(EmptyView())
        window?.contentViewController = nil
        hosting = nil
        window = nil
    }

    func show(tool: String, model: AppModel) {
        let view = ToolConfigView(tool: tool, model: model)
        if let hosting {
            hosting.rootView = AnyView(view.id(tool))
        } else {
            let controller = NSHostingController(rootView: AnyView(view.id(tool)))
            hosting = controller
            let win = AppWindowFactory.make(contentViewController: controller)
            win.delegate = self
            window = win
        }
        AppWindowFactory.present(window, title: "\(tool) \(model.strings.configurationTitle)")
    }
}
