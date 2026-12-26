import Foundation
import ServiceManagement

/// Start-at-login integration via the modern macOS 13+ Login Items API.
/// Only meaningfully testable from inside a real .app bundle — see Task 14.
enum Autostart {
    static func isEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func enable() -> Bool {
        do {
            try SMAppService.mainApp.register()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    static func disable() -> Bool {
        do {
            try SMAppService.mainApp.unregister()
            return true
        } catch {
            return false
        }
    }
}
