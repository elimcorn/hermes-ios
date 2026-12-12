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

    init(conversations: [Conversation],
         models: [ModelEntry],
         serverURL: String,
         selectedID: String?,
         appearance: String?,
         modelHealth: [String: ModelHealth]?,
         defaultModelID: String?,
         modelOrder: [String]?) {
        self.schemaVersion = Self.currentVersion
        self.conversations = conversations
        self.models = models
        self.serverURL = serverURL
        self.selectedID = selectedID
        self.appearance = appearance
        self.modelHealth = modelHealth
        self.defaultModelID = defaultModelID
        self.modelOrder = modelOrder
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
        directory.appendingPathComponent("state.json")
    }

    static func load() throws -> PersistedState? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let data = try Data(contentsOf: file)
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

    static func save(_ state: PersistedState) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var target = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
        try data.write(to: file, options: .atomic)
    }

    /// Moves an unreadable state file aside instead of overwriting it, so a failed
    /// migration never destroys the only copy of the user's history.
    @discardableResult
    static func backupUnreadable() -> URL? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        let target = directory.appendingPathComponent("state.bak-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: file, to: target)
            return target
        } catch {
            return nil
        }
    }
}
