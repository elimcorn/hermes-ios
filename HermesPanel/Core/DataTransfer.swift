import Foundation

enum TransferError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        switch self { case .invalid(let text): return text }
    }
}

/// Allowlisted server configuration. Credentials and keychain references are absent.
struct PortableServer: Codable, Identifiable {
    var id: String
    var name: String
    var url: String
    var defaultModelID: String?
    var modelOrder: [String]?
    var capabilityOverrides: [String: Bool]?
}

struct ServerConfigurationFile: Codable {
    var schemaVersion = 1
    var defaultServerID: String?
    var servers: [PortableServer]

    func validate() throws {
        guard schemaVersion == 1, servers.count <= 200 else {
            throw TransferError.invalid("不支持的服务器配置版本或项目数量过多")
        }
        var ids = Set<String>()
        for item in servers {
            guard DataTransfer.validID(item.id), ids.insert(item.id).inserted,
                  DataTransfer.safeAddress(item.url) == item.url,
                  !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TransferError.invalid("服务器项目无效：\(item.name)")
            }
        }
    }
}

struct BackupServer: Codable, Identifiable {
    var backend: Backend
    var state: PersistedState?
    var id: String { backend.id }
}

struct BackupPackage: Codable {
    var schemaVersion = 1
    var exportedAt = Date()
    var activeServerID: String
    var defaultServerID: String?
    var servers: [BackupServer]
    var preferences: [String: String]
    var conversationCount: Int { servers.reduce(0) { $0 + ($1.state?.conversations.count ?? 0) } }

    func validate() throws {
        guard schemaVersion == 1, servers.count <= 200, !servers.isEmpty else {
            throw TransferError.invalid("不支持的备份 schemaVersion 或服务器列表为空")
        }
        var ids = Set<String>()
        for item in servers {
            guard DataTransfer.validID(item.id), ids.insert(item.id).inserted,
                  DataTransfer.safeAddress(item.backend.url) == item.backend.url else {
                throw TransferError.invalid("备份中有非法或重复的服务器")
            }
            if let state = item.state {
                guard (1...PersistedState.currentVersion).contains(state.schemaVersion) else {
                    throw TransferError.invalid("备份存档版本高于当前客户端")
                }
                guard Set(state.conversations.map(\.id)).count == state.conversations.count else {
                    throw TransferError.invalid("备份中有重复会话 ID")
                }
            }
        }
        guard ids.contains(activeServerID) else { throw TransferError.invalid("备份的活动服务器不存在") }
        guard preferences.keys.allSatisfy({ DataTransfer.preferenceKeys.contains($0) }),
              defaultServerID.map({ ids.contains($0) }) ?? true else {
            throw TransferError.invalid("备份包含不支持的设置或默认服务器 ID")
        }
    }
}

enum DataTransfer {
    static let preferenceKeys = ["notificationsEnabled", "jobFailureNotifications", "quietEnabled", "quietStart", "quietEnd", "allowLocalHTTP"]

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 100 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    static func safeAddress(_ raw: String) -> String? {
        guard var parts = URLComponents(string: raw),
              parts.scheme == "https" || parts.scheme == "http",
              let host = parts.host, !host.isEmpty else { return nil }
        parts.user = nil; parts.password = nil; parts.query = nil; parts.fragment = nil
        return parts.string
    }

    static func package(backends: [Backend], activeID: String, defaultID: String?) throws -> BackupPackage {
        let records = try backends.map { backend -> BackupServer in
            BackupServer(backend: backend, state: try Persistence.load(backendID: backend.id))
        }
        let preferences = preferenceKeys.reduce(into: [String: String]()) { result, key in
            if let value = UserDefaults.standard.object(forKey: key) as? String { result[key] = value }
            else if let value = UserDefaults.standard.object(forKey: key) as? Bool { result[key] = String(value) }
        }
        return BackupPackage(activeServerID: activeID,
                             defaultServerID: defaultID,
                             servers: records,
                             preferences: preferences)
    }

    static func encode<T: Encodable>(_ value: T, secrets: [String] = []) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(value)
        let object = try JSONSerialization.jsonObject(with: encoded)
        func sanitize(_ item: Any) -> Any {
            if let text = item as? String {
                return secrets.filter { !$0.isEmpty }.reduce(text) { $0.replacingOccurrences(of: $1, with: "[REDACTED]") }
            }
            if let array = item as? [Any] { return array.map(sanitize) }
            if let dict = item as? [String: Any] {
                return dict.filter { !["keychainAccount", "api_key", "apiKey", "token", "password"].contains($0.key) }.mapValues(sanitize)
            }
            return item
        }
        return try JSONSerialization.data(withJSONObject: sanitize(object), options: [.prettyPrinted, .sortedKeys])
    }

    static func decodeBackup(_ data: Data) throws -> BackupPackage {
        guard data.count <= 100 * 1024 * 1024 else { throw TransferError.invalid("备份超过 100MB") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let package = try decoder.decode(BackupPackage.self, from: data)
        try package.validate()
        return package
    }

    /// Restore uses allowlisted filenames only; caller has already saved a snapshot.
    static func restore(_ package: BackupPackage) throws {
        try package.validate()
        var originals: [(URL, Data?)] = []
        let indexURL = BackendStore.file
        originals.append((indexURL, try? Data(contentsOf: indexURL)))
        for server in package.servers {
            let url = Persistence.file(for: server.id)
            originals.append((url, try? Data(contentsOf: url)))
        }
        do {
            for server in package.servers {
                if var state = server.state {
                    state.serverURL = server.backend.url
                    for i in state.models.indices { state.models[i].keychainAccount = nil }
                    try Persistence.save(state, backendID: server.id)
                } else {
                    try? FileManager.default.removeItem(at: Persistence.file(for: server.id))
                }
            }
            guard BackendStore.save(.init(backends: package.servers.map(\.backend), activeID: package.activeServerID, defaultID: package.defaultServerID)) else {
                throw TransferError.invalid("服务器索引写入失败")
            }
        } catch {
            for (url, data) in originals {
                if let data { try? data.write(to: url, options: .atomic) }
                else { try? FileManager.default.removeItem(at: url) }
            }
            throw error
        }
    }
}
