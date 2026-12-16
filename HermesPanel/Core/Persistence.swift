import Foundation

/// Per-conversation composer draft saved locally (R-08).
struct SavedDraft: Codable, Equatable {
    var text: String
    var quote: String? = nil
    var updatedAt: Date = Date()

    var isEmpty: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Offline outgoing text message queued for retry when network recovers (C-07 / R-13).
struct QueuedMessage: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var conversationID: String
    var text: String
    var createdAt: Date = Date()
    var retryCount: Int = 0
    var lastError: String? = nil
    var failed: Bool = false
    var idempotencyKey: String? = nil

    static let maxRetries = 3

    var summary: String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > 48 ? String(flat.prefix(48)) + "…" : flat
    }
}

/// C-08: Reusable user prompt template persisted locally and included in backup export.
struct PromptTemplate: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var title: String
    var content: String
    var sortOrder: Int = 0
}

/// C-17: Bookmarked chat message persisted locally and included in backup export.
struct FavoriteMessage: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var conversationID: String
    var conversationTitle: String
    var messageID: String
    var role: ChatMessage.Role
    var snippet: String
    var savedAt: Date = Date()
}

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
    /// R-08: unsent composer drafts keyed by conversation ID.
    var drafts: [String: SavedDraft]?
    /// C-07 (R-13): offline outgoing text queue.
    var queuedMessages: [QueuedMessage]?
    /// C-08: saved prompt templates.
    var promptTemplates: [PromptTemplate]?
    /// C-17: bookmarked messages.
    var favorites: [FavoriteMessage]?
    /// C-15: chat font scale (`small`, `standard`, `large`, `extraLarge`).
    var chatFontScale: String?
    /// N-14: Custom conversation folders.
    var conversationFolders: [String]?

    init(conversations: [Conversation],
         models: [ModelEntry],
         serverURL: String,
         selectedID: String?,
         appearance: String?,
         modelHealth: [String: ModelHealth]?,
         defaultModelID: String?,
         modelOrder: [String]?,
         imageTurnBudget: Int? = nil,
         drafts: [String: SavedDraft]? = nil,
         queuedMessages: [QueuedMessage]? = nil,
         promptTemplates: [PromptTemplate]? = nil,
         favorites: [FavoriteMessage]? = nil,
         chatFontScale: String? = nil,
         conversationFolders: [String]? = nil) {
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
        self.drafts = drafts
        self.queuedMessages = queuedMessages
        self.promptTemplates = promptTemplates
        self.favorites = favorites
        self.chatFontScale = chatFontScale
        self.conversationFolders = conversationFolders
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
        case drafts
        case queuedMessages
        case promptTemplates
        case favorites
        case chatFontScale
        case conversationFolders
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
        drafts = try container.decodeIfPresent([String: SavedDraft].self, forKey: .drafts)
        queuedMessages = try container.decodeIfPresent([QueuedMessage].self, forKey: .queuedMessages)
        promptTemplates = try container.decodeIfPresent([PromptTemplate].self, forKey: .promptTemplates)
        favorites = try container.decodeIfPresent([FavoriteMessage].self, forKey: .favorites)
        chatFontScale = try container.decodeIfPresent(String.self, forKey: .chatFontScale)
        conversationFolders = try container.decodeIfPresent([String].self, forKey: .conversationFolders)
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


/// Fallback inbox record written when a background turn finishes for a non-active
/// backend whose state file is corrupt/unreadable, so the result is never lost.
struct PendingTurnResult: Codable, Equatable {
    var conversationID: String
    var messageID: String
    var text: String?
    var failure: String?
    var model: String?
    var promptTokens: Int?
    var completionTokens: Int?
    var isRun: Bool
    var pending: Bool
    var savedAt: Date = Date()
}

extension Persistence {
    static func pendingResultsFile(for backendID: String) -> URL {
        directory.appendingPathComponent("pending-results-\(backendID).json")
    }

    static func savePendingResult(_ item: PendingTurnResult, backendID: String) {
        let url = pendingResultsFile(for: backendID)
        var existing = loadPendingResults(backendID: backendID)
        existing.removeAll { $0.conversationID == item.conversationID && $0.messageID == item.messageID }
        existing.append(item)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(existing)
            try data.write(to: url, options: .atomic)
        } catch {}
    }

    static func loadPendingResults(backendID: String) -> [PendingTurnResult] {
        let url = pendingResultsFile(for: backendID)
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PendingTurnResult].self, from: data)) ?? []
    }

    static func clearPendingResults(backendID: String) {
        try? FileManager.default.removeItem(at: pendingResultsFile(for: backendID))
    }

    private static var notifiedKeysFile: URL {
        directory.appendingPathComponent("notified-runs.json")
    }

    static func loadNotifiedKeys() -> [String] {
        guard let data = try? Data(contentsOf: notifiedKeysFile) else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    static func recordNotifiedKey(_ key: String) -> Bool {
        var keys = loadNotifiedKeys()
        if keys.contains(key) { return false }
        keys.append(key)
        if keys.count > 50 {
            keys = Array(keys.suffix(50))
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(keys)
            try data.write(to: notifiedKeysFile, options: .atomic)
        } catch {}
        return true
    }
}
