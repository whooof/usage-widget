import Foundation
import UserNotifications
import UsageWidgetKit

enum UsageNotifications {
    static func authorizationStatus() async -> UNAuthorizationStatus? {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return nil }
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    static func requestAuthorization() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static func post(_ alert: UsageAlert, strings: Strings) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = strings.usageAlertTitle(tool: alert.tool)
        content.body = strings.usageAlertBody(
            window: alert.window,
            percent: alert.usedPercent,
            threshold: alert.threshold
        )
        content.sound = .default
        let identifier = "usage-widget.\(alert.key).\(alert.threshold)"
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
            return true
        } catch { return false }
    }
}
