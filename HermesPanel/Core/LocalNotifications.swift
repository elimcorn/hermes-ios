import Foundation
import UIKit
import UserNotifications

/// Local notifications posted while the app is not in the foreground.
/// Only fires when the app is backgrounded/inactive so an in-app card is never
/// duplicated by a banner while the user is already looking at it.
enum LocalNotifications {
    static let routeRequested = Notification.Name("HermesPanel.openFromNotification")

    static func truncatedServerName(_ raw: String?) -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Hermes" }
        return trimmed.count > 16 ? String(trimmed.prefix(16)) : trimmed
    }

    static func title(serverName: String?, approval: Bool = false) -> String {
        let trimmed = (serverName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return approval ? "Hermes 需要授权" : "Hermes"
        }
        let short = truncatedServerName(trimmed)
        return approval ? "Hermes · \(short) · 需要授权" : "Hermes · \(short)"
    }

    static func post(title: String,
                     body: String,
                     identifier: String = UUID().uuidString,
                     userInfo: [AnyHashable: Any] = [:]) {
        guard UIApplication.shared.applicationState != .active else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = userInfo
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }
}
