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
            let quiet = isQuietNow
            content.sound = quiet ? nil : .default
            if quiet { content.interruptionLevel = .passive }
            content.userInfo = userInfo
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }

    /// Quiet hours suppress the sound/banner presentation while retaining the
    /// notification in Notification Center. Values are local `HH:mm` strings.
    static var isQuietNow: Bool {
        guard UserDefaults.standard.bool(forKey: "quietEnabled") else { return false }
        let start = UserDefaults.standard.string(forKey: "quietStart") ?? "23:00"
        let end = UserDefaults.standard.string(forKey: "quietEnd") ?? "08:00"
        let formatter = DateFormatter(); formatter.dateFormat = "HH:mm"
        guard let s = formatter.date(from: start), let e = formatter.date(from: end),
              let now = formatter.date(from: formatter.string(from: Date())) else { return false }
        if s <= e { return now >= s && now < e }
        return now >= s || now < e
    }
}
