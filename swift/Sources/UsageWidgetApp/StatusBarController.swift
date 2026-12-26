import AppKit
import Combine
import SwiftUI

/// Manually manages the menu-bar icon and its popover instead of using
/// SwiftUI's `MenuBarExtra(.window)`.
///
/// `MenuBarExtra`'s window auto-dismisses whenever *any other window in this
/// app* takes key status — including Settings, Logs, or the per-tool config
/// window. A `.nonactivatingPanel` for those secondary windows only stops
/// them from activating the app; clicking one of their own controls (a
/// segmented picker, say) still promotes that window to key, which still
/// triggered the dismissal. There's no public SwiftUI API to opt out of
/// that behavior, so this owns the popover outright: it closes only when
/// `outsideClickMonitor` fires, and that global monitor by definition never
/// fires for clicks inside this app's own windows (Apple's global monitors
/// only observe events in *other* applications) — so nothing this app does
/// with its own windows can ever close it.
@MainActor
final class StatusBarController: NSObject {
    private let model: AppModel
    private var statusItem: NSStatusItem!
    private var panel: UsagePopoverPanel?
    private var outsideClickMonitor: Any?
    private var trayIconObservation: AnyCancellable?
    private var autoHideWorkItem: DispatchWorkItem?
    private var wakeObservation: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        super.init()

        // The panel is created on demand. Initialize AppKit before accessing
        // the system status bar during the SwiftUI app's initializer.
        _ = NSApplication.shared
        wakeObservation = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.model.refresh(isBackground: true) }
            }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        statusItem.button?.target = self
        statusItem.button?.action = #selector(toggle)

        trayIconObservation = model.$trayIcon
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.updateStatusIcon() }
            }

        model.onBackgroundRefreshCompleted = { [weak self] in
            self?.showBriefly()
        }
    }

    private func updateStatusIcon() {
        let image: NSImage?
        if model.trayIcon == "app" {
            let iconURL = Bundle.main.bundleURL
                .appendingPathComponent("Contents/Resources/AppIcon.icns")
            image = NSImage(contentsOf: iconURL)
                ?? NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "UsageWidget")
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = false
        } else {
            image = NSImage(systemSymbolName: "gauge.with.dots.needle.67percent", accessibilityDescription: "UsageWidget")
        }
        statusItem.button?.image = image
        statusItem.button?.imageScaling = .scaleProportionallyDown
        statusItem.button?.image?.accessibilityDescription = "UsageWidget"
    }

    @objc private func toggle() {
        if panel?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    private func show() {
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil

        let screen = statusItem.button?.window?.screen ?? NSScreen.main
        let panel = UsagePopoverPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        let buttonFrame = statusItem.button?.window?.frame
        panel.anchor = NSPoint(x: buttonFrame?.midX ?? screen?.visibleFrame.midX ?? 0,
                               y: buttonFrame?.minY ?? screen?.visibleFrame.maxY ?? 0)
        panel.visibleBounds = screen?.visibleFrame
        let hosting = panel.host(model: model, maximumHeight: screen?.visibleFrame.height ?? 700)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .popUpMenu
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow
        panel.onCancel = { [weak self] in self?.hide() }
        self.panel = panel
        hosting.view.layoutSubtreeIfNeeded()
        panel.fit(to: hosting.view.fittingSize)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(hosting.view)
        installOutsideClickMonitor()
    }

    private func hide() {
        autoHideWorkItem?.cancel()
        autoHideWorkItem = nil
        removeOutsideClickMonitor()
        let closingPanel = panel
        panel = nil
        closingPanel?.close()
        closingPanel?.contentViewController = nil
    }

    /// Pops the panel up for a glance-and-go look at a background refresh's
    /// results, then hides it again on its own after `model.autoHideSeconds`
    /// — but only if it isn't already open: if the user has it open
    /// themselves, a background refresh completing shouldn't yank it away
    /// out from under them on some unrelated timer.
    private func showBriefly() {
        guard panel?.isVisible != true else { return }
        show()
        let item = DispatchWorkItem { [weak self] in self?.hide() }
        autoHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + TimeInterval(model.autoHideSeconds), execute: item)
    }

    private func installOutsideClickMonitor() {
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }
}

/// A menu-bar popover must accept the first click on its SwiftUI controls
/// without activating the accessory app or requiring a second click.
final class UsagePopoverPanel: NSPanel {
    var anchor = NSPoint.zero
    var visibleBounds: NSRect?

    func host(model: AppModel, maximumHeight: CGFloat) -> NSHostingController<MenuBarView> {
        let root = MenuBarView(model: model, maximumHeight: maximumHeight) { [weak self] size in
            // Apply after SwiftUI finishes the layout transaction, never from
            // objectWillChange, which still describes the previous card style.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.contentViewController != nil else { return }
                self.fit(to: size)
            }
        }
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = [.intrinsicContentSize]
        contentViewController = controller
        return controller
    }

    func fit(to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        var target = NSRect(x: anchor.x - size.width / 2, y: anchor.y - size.height,
                            width: size.width, height: size.height)
        if let visible = visibleBounds {
            target.origin.x = min(max(target.minX, visible.minX), max(visible.minX, visible.maxX - size.width))
            target.origin.y = min(max(target.minY, visible.minY), max(visible.minY, visible.maxY - size.height))
        }
        if frame != target { setFrame(target, display: isVisible) }
    }

    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}
