import Foundation

/// A Hermes gateway this app can talk to. The desktop app calls these "machines":
/// one phone can keep several servers and switch between them without losing the
/// conversations that belong to each.
struct Backend: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var url: String
    /// R-09: optional server-level default model ID (falls back to global default).
    var defaultModelID: String? = nil
    /// R-09: optional capability flag overrides exported/imported with server config.
    var capabilityOverrides: [String: Bool]? = nil
    /// C-14: optional server tag color hex (e.g. "#2C8BE8").
    var tagColorHex: String? = nil

    static let tagColorPalette: [String] = [
        "#2C8BE8", "#22C55E", "#F59E0B", "#EF4444", "#A855F7", "#EC4899"
    ]
}

/// The list of gateways and which one is active. The list lives next to the state
/// files in Application Support; each backend's API key sits in its own keychain
/// account so switching never mixes credentials.
enum BackendStore {
    /// The gateway saved by builds before multi-server support. Its state file and
    /// keychain account keep their original names, so an upgrade loses nothing.
    static let legacyID = "default"

    struct Index: Codable {
        var backends: [Backend]
        var activeID: String
        /// Backend the app opens with on launch. `activeID` only remembers the
        /// last switch inside a session, so the two are kept separately.
        var defaultID: String? = nil
    }

    static var file: URL {
        Persistence.directory.appendingPathComponent("backends.json")
    }

    /// Keychain account holding a backend's API key.
    static func tokenAccount(for id: String) -> String {
        id == legacyID ? "hermes.server.token" : "hermes.server.token.\(id)"
    }

    /// Display name used when the user has not typed one.
    static func defaultName(for url: String) -> String {
        guard let host = URL(string: url)?.host, !host.isEmpty else { return "Hermes" }
        return host
    }

    static func load() -> Index? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(Index.self, from: data)
    }

    @discardableResult
    static func save(_ index: Index) -> Bool {
        do {
            try FileManager.default.createDirectory(at: Persistence.directory, withIntermediateDirectories: true)
            var dir = Persistence.directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
            let data = try JSONEncoder().encode(index)
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}


/// Live reachability and RTT probe result for a saved server row.
struct BackendHealth: Equatable {
    enum State: Equatable {
        case unknown
        case checking
        case online
        case offline
    }

    var state: State = .unknown
    var latencyMs: Int? = nil
    var checkedAt: Date? = nil

    var statusText: String {
        switch state {
        case .unknown:
            return "未知"
        case .checking:
            return "检测中…"
        case .online:
            if let latencyMs { return "在线 · \(latencyMs)ms" }
            return "在线"
        case .offline:
            return "离线"
        }
    }
}
