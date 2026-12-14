import Foundation
import UIKit
import UserNotifications

/// Local notifications posted while the app is not in the foreground.
/// Only fires when the app is backgrounded/inactive so an in-app card is never
/// duplicated by a banner while the user is already looking at it.
enum LocalNotifications {
    static func post(title: String, body: String, identifier: String = UUID().uuidString) {
        guard UIApplication.shared.applicationState != .active else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }
}
