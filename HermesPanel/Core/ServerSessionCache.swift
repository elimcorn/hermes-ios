import CryptoKit
import Foundation

/// C-18: Disk-backed offline reading cache for server sessions and their recent 100 messages.
/// Stored under `Caches/ServerSessions/<backendID>/` with a 20MB LRU eviction cap.
final class ServerSessionCache: @unchecked Sendable {
    static let shared = ServerSessionCache()

    static let maxCacheBytes: Int64 = 20 * 1024 * 1024
    static let maxMessagesPerSession = 100

    let rootDirectory: URL
    private let ioQueue = DispatchQueue(label: "com.hermespanel.serversessioncache", qos: .utility)

    init(rootDirectory: URL? = nil) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            self.rootDirectory = caches.appendingPathComponent("ServerSessions", isDirectory: true)
        }
        ensureDirectory(self.rootDirectory)
    }

    private func ensureDirectory(_ dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var target = dir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    private func backendDir(_ backendID: String) -> URL {
        let safe = backendID.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return rootDirectory.appendingPathComponent(safe.isEmpty ? "default" : safe, isDirectory: true)
    }

    private func sessionsListURL(backendID: String) -> URL {
        backendDir(backendID).appendingPathComponent("sessions.json")
    }

    private func messagesURL(backendID: String, sessionID: String) -> URL {
        let digest = SHA256.hash(data: Data(sessionID.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined().prefix(24)
        return backendDir(backendID).appendingPathComponent("msg_\(hex).json")
    }

    func saveSessions(_ sessions: [ServerSession], backendID: String) {
        let dir = backendDir(backendID)
        ensureDirectory(dir)
        let url = sessionsListURL(backendID: backendID)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(sessions) else { return }
        try? data.write(to: url, options: .atomic)
        ioQueue.async { [weak self] in self?.evictIfNeeded() }
    }

    func loadSessions(backendID: String) -> [ServerSession]? {
        let url = sessionsListURL(backendID: backendID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        touch(url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode([ServerSession].self, from: data)
    }

    func saveMessages(_ messages: [ChatMessage], backendID: String, sessionID: String) {
        let dir = backendDir(backendID)
        ensureDirectory(dir)
        let trimmed = Array(messages.suffix(Self.maxMessagesPerSession))
        let url = messagesURL(backendID: backendID, sessionID: sessionID)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(trimmed) else { return }
        try? data.write(to: url, options: .atomic)
        ioQueue.async { [weak self] in self?.evictIfNeeded() }
    }

    func loadMessages(backendID: String, sessionID: String) -> [ChatMessage]? {
        let url = messagesURL(backendID: backendID, sessionID: sessionID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        touch(url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode([ChatMessage].self, from: data)
    }

    func clear(backendID: String) {
        try? FileManager.default.removeItem(at: backendDir(backendID))
    }

    func clearAll() {
        try? FileManager.default.removeItem(at: rootDirectory)
        ensureDirectory(rootDirectory)
    }

    func totalBytes() -> Int64 {
        allFiles().reduce(0) { $0 + $1.size }
    }

    func evictIfNeeded(maxBytes: Int64 = maxCacheBytes) {
        var files = allFiles()
        var total = files.reduce(Int64(0)) { $0 + $1.size }
        guard total > maxBytes else { return }
        files.sort { $0.modified < $1.modified }
        for item in files {
            guard total > maxBytes else { break }
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func allFiles() -> [(url: URL, size: Int64, modified: Date)] {
        guard let enumerator = FileManager.default.enumerator(
            at: rootDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var list: [(URL, Int64, Date)] = []
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  vals.isRegularFile == true else { continue }
            list.append((url, Int64(vals.fileSize ?? 0), vals.contentModificationDate ?? .distantPast))
        }
        return list
    }
}
