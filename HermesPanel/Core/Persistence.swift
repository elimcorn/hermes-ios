import Foundation

/// On-disk shape of the app state. Every field is optional on decode so an older
/// build's file still loads instead of being silently discarded.
struct PersistedState: Codable {
    static let currentVersion = 2

    var schemaVersion: Int
    var conversations: [Conversation]
    var models: [ModelEntry]
    var serverURL: String
    var selectedID: String?
    var appearance: String?
    var modelHealth: [String: ModelHealth]?
    var defaultModelID: String?
    var modelOrder: [String]?
    var imageTurnBudget: Int?

    init(conversations: [Conversation],
         models: [ModelEntry],
         serverURL: String,
         selectedID: String?,
         appearance: String?,
         modelHealth: [String: ModelHealth]?,
         defaultModelID: String?,
         modelOrder: [String]?,
         imageTurnBudget: Int? = nil) {
        self.schemaVersion = Self.currentVersion
        self.conversations = conversations
        self.models = models
        self.serverURL = serverURL
        self.selectedID = selectedID
        self.appearance = appearance
        self.modelHealth = modelHealth
        self.defaultModelID = defaultModelID
        self.modelOrder = modelOrder
        self.imageTurnBudget = imageTurnBudget
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case conversations
        case models
        case serverURL
        case selectedID
        case appearance
        case modelHealth
        case defaultModelID
        case modelOrder
        case imageTurnBudget
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        conversations = try container.decodeIfPresent([Conversation].self, forKey: .conversations) ?? []
        models = try container.decodeIfPresent([ModelEntry].self, forKey: .models) ?? []
        serverURL = try container.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
        selectedID = try container.decodeIfPresent(String.self, forKey: .selectedID)
        appearance = try container.decodeIfPresent(String.self, forKey: .appearance)
        modelHealth = try container.decodeIfPresent([String: ModelHealth].self, forKey: .modelHealth)
        defaultModelID = try container.decodeIfPresent(String.self, forKey: .defaultModelID)
        modelOrder = try container.decodeIfPresent([String].self, forKey: .modelOrder)
        imageTurnBudget = try container.decodeIfPresent(Int.self, forKey: .imageTurnBudget)
    }
}

enum PersistenceError: Error {
    case unreadable
}

enum Persistence {
    static var directory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("HermesPanel", isDirectory: true)
    }

    static var file: URL {
        file(for: BackendStore.legacyID)
    }

    /// Each backend keeps its own state file. The original gateway keeps the old
    /// `state.json` name so existing installs read their history after upgrading.
    static func file(for backendID: String) -> URL {
        if backendID == BackendStore.legacyID { return directory.appendingPathComponent("state.json") }
        return directory.appendingPathComponent("state-\(backendID).json")
    }

    static func load(backendID: String = BackendStore.legacyID) throws -> PersistedState? {
        let url = file(for: backendID)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        guard let state = decode(data) else { throw PersistenceError.unreadable }
        return state
    }

    /// 1.4 writes ISO-8601 dates; 1.3 and earlier used the default strategy
    /// (seconds since 2001). Both are tried so an upgrade never reads as "no history".
    static func decode(_ data: Data) -> PersistedState? {
        for strategy in [JSONDecoder.DateDecodingStrategy.iso8601, .deferredToDate] {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = strategy
            if let state = try? decoder.decode(PersistedState.self, from: data) { return state }
        }
        return nil
    }

    static func save(_ state: PersistedState, backendID: String = BackendStore.legacyID) throws {
        let url = file(for: backendID)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var target = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        try data.write(to: url, options: .atomic)
    }

    /// Removes a deleted backend's history file.
    static func remove(backendID: String) {
        guard backendID != BackendStore.legacyID else { return }
        try? FileManager.default.removeItem(at: file(for: backendID))
    }

    /// Moves an unreadable state file aside as `.corrupt-<timestamp>` instead of
    /// overwriting it, so a failed decode never silently destroys the user's history.
    @discardableResult
    static func backupUnreadable(backendID: String = BackendStore.legacyID) -> URL? {
        backupUnreadable(file: file(for: backendID), directory: directory, backendID: backendID)
    }

    @discardableResult
    static func backupUnreadable(file source: URL,
                                 directory dir: URL,
                                 backendID: String = BackendStore.legacyID) -> URL? {
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let suffix = backendID == BackendStore.legacyID ? "" : "-\(backendID)"
        let target = dir.appendingPathComponent("state\(suffix).corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: source, to: target)
            return target
        } catch {
            return nil
        }
    }
}
