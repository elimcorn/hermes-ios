import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// C-11 & C-12: App Group shared state between HermesPanel, WidgetKit, and Share Extension.
enum AppGroupStore {
    static let suiteName = "group.com.example.hermespanel.shared"
    private static let snapshotKey = "hermes.widget.snapshot.v1"
    private static let pendingShareKey = "hermes.share.pending.v1"
    static let hideWidgetPreviewsKey = "hermes.widget.hidePreviews"

    struct ConversationSummary: Codable, Identifiable, Equatable, Hashable, Sendable {
        var id: String
        var title: String
        var preview: String
        var updatedAt: Date
        var isServer: Bool
    }

    struct WidgetSnapshot: Codable, Equatable, Sendable {
        var updatedAt: Date = Date()
        var recentConversations: [ConversationSummary] = []
        var activeRunCount: Int = 0
        var lastJobName: String? = nil
        var lastJobStatus: String? = nil
        var lastJobNextRun: String? = nil
        var hidePreviews: Bool = false
    }

    struct PendingSharePayload: Codable, Equatable, Sendable {
        var text: String?
        var urlString: String?
        var imageBase64: String?
        var imageName: String?
        var targetConversationID: String?
        var createdAt: Date = Date()
    }

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }

    static func saveSnapshot(_ snapshot: WidgetSnapshot) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snapshot) else { return }
        defaults.set(data, forKey: snapshotKey)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    static func loadSnapshot() -> WidgetSnapshot {
        guard let data = defaults.data(forKey: snapshotKey) else { return WidgetSnapshot() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(WidgetSnapshot.self, from: data)) ?? WidgetSnapshot()
    }

    static func savePendingShare(_ payload: PendingSharePayload) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(payload) else { return }
        defaults.set(data, forKey: pendingShareKey)
    }

    static func consumePendingShare() -> PendingSharePayload? {
        guard let data = defaults.data(forKey: pendingShareKey) else { return nil }
        defaults.removeObject(forKey: pendingShareKey)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingSharePayload.self, from: data)
    }
}
