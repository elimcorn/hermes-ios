import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

#if canImport(ActivityKit)
/// E-01: Live Activity attributes shared with the Widget Extension.
struct HermesRunActivityAttributes: ActivityAttributes, Sendable {
    public struct ContentState: Codable, Hashable, Sendable {
        /// "running" | "waiting_approval" | "completed" | "failed"
        var status: String
        var statusLabel: String
        var updatedAt: Date
    }

    var runID: String
    var conversationID: String
    var conversationTitle: String
    var modelName: String
    var startedAt: Date
}
#endif

/// E-01: Manages Dynamic Island / Lock Screen Live Activities for background runs.
/// Disabled by default (`liveActivityEnabled == false`) until enabled in Settings.
@MainActor
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    static let enabledKey = "liveActivityEnabled"
    static let stopRequestedNotification = Notification.Name("HermesPanel.stopRunFromLiveActivity")

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    #if canImport(ActivityKit)
    private var activeActivities: [String: Activity<HermesRunActivityAttributes>] = [:]
    #endif

    func startOrUpdate(runID: String,
                       conversationID: String,
                       conversationTitle: String,
                       modelName: String,
                       status: String,
                       statusLabel: String) {
        guard Self.isEnabled else { return }
        #if canImport(ActivityKit)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = HermesRunActivityAttributes.ContentState(
            status: status,
            statusLabel: statusLabel,
            updatedAt: Date()
        )
        if let existing = activeActivities[conversationID] {
            Task {
                await existing.update(ActivityContent(state: state, staleDate: nil))
            }
            return
        }
        let attrs = HermesRunActivityAttributes(
            runID: runID,
            conversationID: conversationID,
            conversationTitle: conversationTitle,
            modelName: modelName,
            startedAt: Date()
        )
        if let activity = try? Activity<HermesRunActivityAttributes>.request(
            attributes: attrs,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        ) {
            activeActivities[conversationID] = activity
        }
        #endif
    }

    func finish(conversationID: String, failed: Bool) {
        #if canImport(ActivityKit)
        guard let activity = activeActivities.removeValue(forKey: conversationID) else { return }
        let finalState = HermesRunActivityAttributes.ContentState(
            status: failed ? "failed" : "completed",
            statusLabel: failed ? "运行失败" : "已完成",
            updatedAt: Date()
        )
        let dismissal = Date().addingTimeInterval(25)
        Task {
            await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .after(dismissal))
        }
        #endif
    }

    func endAll() {
        #if canImport(ActivityKit)
        let all = activeActivities.values
        activeActivities.removeAll()
        for activity in all {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }
}
