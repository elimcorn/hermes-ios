import Foundation
import UIKit
import UserNotifications

/// Local notifications posted while the app is not in the foreground.
/// Only fires when the app is backgrounded/inactive so an in-app card is never
/// duplicated by a banner while the user is already looking at it.
enum LocalNotifications {
    static let routeRequested = Notification.Name("HermesPanel.openFromNotification")

    // MARK: - UserDefaults keys (shared with DataTransfer & SettingsView)
    static let enabledKey = "notificationsEnabled"
    static let jobFailureKey = "jobFailureNotifications"
    static let jobCompletionKey = "jobCompletionNotifications"
    static let showPreviewKey = "notificationShowPreview"
    static let quietEnabledKey = "quietEnabled"
    static let quietStartKey = "quietStart"
    static let quietEndKey = "quietEnd"

    /// Default true when key has never been written.
    static var isBackgroundCompletionEnabled: Bool {
        if UserDefaults.standard.object(forKey: enabledKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: enabledKey)
    }

    /// Default true when key has never been written.
    static var isJobFailureEnabled: Bool {
        if UserDefaults.standard.object(forKey: jobFailureKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: jobFailureKey)
    }

    static var isJobCompletionEnabled: Bool {
        UserDefaults.standard.bool(forKey: jobCompletionKey)
    }

    /// C-13: Show first 80 chars of reply in notification body (default true).
    static var isPreviewEnabled: Bool {
        if UserDefaults.standard.object(forKey: showPreviewKey) == nil { return true }
        return UserDefaults.standard.bool(forKey: showPreviewKey)
    }

    private static var notifiedRunIDs: Set<String> = []

    /// C-13: Deduplicates notifications per runID so the same run never notifies twice.
    static func shouldNotify(runID: String?) -> Bool {
        guard let runID, !runID.isEmpty else { return true }
        coalesceLock.lock(); defer { coalesceLock.unlock() }
        return notifiedRunIDs.insert(runID).inserted
    }

    /// C-13: Builds notification body respecting the 80-char summary privacy toggle.
    static func summaryBody(from rawText: String, showPreview: Bool = isPreviewEnabled) -> String {
        guard showPreview else { return "有一条新回复" }
        let flat = rawText.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !flat.isEmpty else { return "有一条新回复" }
        return flat.count > 80 ? String(flat.prefix(80)) + "…" : flat
    }

    // MARK: - 10-minute per-conversation completion coalescing (R-10)
    private struct CoalesceRecord {
        var count: Int
        var lastAt: Date
    }
    private static let coalesceLock = NSLock()
    private static var coalesceMap: [String: CoalesceRecord] = [:]
    static let coalesceWindow: TimeInterval = 600

    /// Returns the coalesced count for `conversationID` within `window` seconds.
    /// Exposed as internal for unit tests.
    static func recordCompletionCount(for conversationID: String, now: Date = Date(), window: TimeInterval = coalesceWindow) -> Int {
        coalesceLock.lock(); defer { coalesceLock.unlock() }
        if let existing = coalesceMap[conversationID], now.timeIntervalSince(existing.lastAt) <= window {
            let next = existing.count + 1
            coalesceMap[conversationID] = CoalesceRecord(count: next, lastAt: now)
            return next
        }
        coalesceMap[conversationID] = CoalesceRecord(count: 1, lastAt: now)
        return 1
    }

    static func resetCoalescing(for conversationID: String? = nil) {
        coalesceLock.lock(); defer { coalesceLock.unlock() }
        if let conversationID {
            coalesceMap.removeValue(forKey: conversationID)
        } else {
            coalesceMap.removeAll()
        }
    }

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

    /// Coalesced background completion notification for a conversation (C-13 muted & runID dedup).
    static func postCompletion(conversationID: String,
                               serverName: String?,
                               body: String,
                               userInfo: [AnyHashable: Any] = [:],
                               runID: String? = nil,
                               muted: Bool = false) {
        guard isBackgroundCompletionEnabled, !muted else { return }
        guard shouldNotify(runID: runID) else { return }
        let count = recordCompletionCount(for: conversationID)
        let previewBody = summaryBody(from: body)
        let finalBody = count > 1 ? "\(count) 个任务已完成" : previewBody
        let identifier = "hermes.complete.\(conversationID)"
        post(title: title(serverName: serverName, approval: false),
             body: finalBody,
             identifier: identifier,
             threadIdentifier: conversationID,
             categoryIdentifier: "HERMES_COMPLETE",
             userInfo: userInfo,
             bypassCompletionToggle: true)
    }

    /// Scheduled cron job failure notification (R-10 / R-11).
    static func postJobFailure(jobID: String,
                               jobName: String,
                               serverName: String?,
                               errorText: String? = nil) {
        guard isJobFailureEnabled else { return }
        let detail = (errorText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = detail.isEmpty
            ? "定时任务「\(jobName)」执行失败"
            : "定时任务「\(jobName)」失败：\(String(detail.prefix(80)))"
        post(title: title(serverName: serverName, approval: false),
             body: body,
             identifier: "hermes.jobfail.\(jobID)",
             userInfo: ["jobID": jobID],
             bypassCompletionToggle: true)
    }

    /// C-20: Optional scheduled cron job completion notification.
    static func postJobCompletion(jobID: String, jobName: String, serverName: String?) {
        guard isJobCompletionEnabled else { return }
        post(title: title(serverName: serverName, approval: false),
             body: "定时任务「\(jobName)」已完成",
             identifier: "hermes.jobdone.\(jobID)",
             userInfo: ["jobID": jobID],
             bypassCompletionToggle: true)
    }

    static func registerCategories() {
        let viewAction = UNNotificationAction(identifier: "HERMES_VIEW", title: "查看", options: [.foreground])
        let retryAction = UNNotificationAction(identifier: "HERMES_RETRY", title: "重试", options: [.foreground])
        let completeCat = UNNotificationCategory(identifier: "HERMES_COMPLETE", actions: [viewAction], intentIdentifiers: [])
        let failCat = UNNotificationCategory(identifier: "HERMES_FAILED", actions: [retryAction, viewAction], intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([completeCat, failCat])
    }

    static func post(title: String,
                     body: String,
                     identifier: String = UUID().uuidString,
                     threadIdentifier: String? = nil,
                     categoryIdentifier: String? = nil,
                     userInfo: [AnyHashable: Any] = [:],
                     bypassCompletionToggle: Bool = false) {
        guard bypassCompletionToggle || isBackgroundCompletionEnabled else { return }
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
            if let threadIdentifier, !threadIdentifier.isEmpty {
                content.threadIdentifier = threadIdentifier
            }
            if let categoryIdentifier, !categoryIdentifier.isEmpty {
                content.categoryIdentifier = categoryIdentifier
            }
            content.userInfo = userInfo
            center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
        }
    }

    static func authorizationStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    /// Quiet hours suppress the sound/banner presentation while retaining the
    /// notification in Notification Center. Values are local `HH:mm` strings.
    static var isQuietNow: Bool {
        isQuiet(at: Date(),
                enabled: UserDefaults.standard.bool(forKey: quietEnabledKey),
                start: UserDefaults.standard.string(forKey: quietStartKey) ?? "23:00",
                end: UserDefaults.standard.string(forKey: quietEndKey) ?? "08:00")
    }

    /// Pure testable helper for quiet-hours evaluation.
    static func isQuiet(at date: Date, enabled: Bool, start: String, end: String) -> Bool {
        guard enabled else { return false }
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        guard let s = formatter.date(from: start),
              let e = formatter.date(from: end),
              let now = formatter.date(from: formatter.string(from: date)) else { return false }
        if s <= e { return now >= s && now < e }
        return now >= s || now < e
    }
}
