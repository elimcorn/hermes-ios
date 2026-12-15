import CryptoKit
import Foundation
import ImageIO
import UIKit

/// Disk-backed media cache under `Caches/Media/` (excluded from iCloud backup).
/// Handles authenticated `/v1/media/{id}` downloads, image downsampling, and 500MB LRU eviction.
final class MediaCache: @unchecked Sendable {
    static let shared = MediaCache()

    static let maxCacheBytes: Int64 = 500 * 1024 * 1024
    static let defaultMaxImageBytes: Int64 = 5 * 1024 * 1024
    static let defaultMaxAudioBytes: Int64 = 20 * 1024 * 1024
    static let defaultMaxVideoBytes: Int64 = 100 * 1024 * 1024

    enum MediaError: LocalizedError {
        case badURL
        case tooLarge(limitMB: Int)
        case httpStatus(Int)
        case decodeFailed
        case transport(String)

        var errorDescription: String? {
            switch self {
            case .badURL: return "媒体地址无效"
            case let .tooLarge(limitMB): return "文件超过 \(limitMB) MB 上限"
            case let .httpStatus(code): return "服务器返回 \(code)"
            case .decodeFailed: return "图片解码失败"
            case let .transport(msg): return msg
            }
        }
    }

    let directory: URL
    private let session: URLSession
    private let ioQueue = DispatchQueue(label: "com.hermespanel.mediacache", qos: .utility)

    init(directory: URL? = nil, session: URLSession? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            self.directory = caches.appendingPathComponent("Media", isDirectory: true)
        }
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 60
            config.timeoutIntervalForResource = 600
            self.session = URLSession(configuration: config)
        }
        ensureDirectory()
        ioQueue.async { [weak self] in
            self?.evictIfNeeded()
        }
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var target = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    func cacheFileURL(forKey key: String, ext: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let cleanExt = ext.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).lowercased()
        let suffix = cleanExt.isEmpty ? "bin" : cleanExt
        return directory.appendingPathComponent("\(hex).\(suffix)")
    }

    func existingFile(named filename: String) -> URL? {
        let safe = URL(fileURLWithPath: filename).lastPathComponent
        guard !safe.isEmpty else { return nil }
        let url = directory.appendingPathComponent(safe)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        touch(url)
        return url
    }

    @discardableResult
    func store(data: Data, key: String, ext: String) -> URL? {
        ensureDirectory()
        let target = cacheFileURL(forKey: key, ext: ext)
        do {
            try data.write(to: target, options: .atomic)
            ioQueue.async { [weak self] in self?.evictIfNeeded() }
            return target
        } catch {
            return nil
        }
    }

    /// Resolves a relative `/v1/media/...` path against `baseURL`, or returns an absolute URL.
    static func resolveURL(_ raw: String, baseURL: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("cache://") { return nil }
        if trimmed.hasPrefix("/") {
            return HermesClient.endpointURL(base: baseURL, path: trimmed)
        }
        return URL(string: trimmed)
    }

    static func shouldAttachAuth(url: URL, baseURL: String) -> Bool {
        if url.path.hasPrefix("/v1/media") { return true }
        guard let base = URL(string: baseURL), let baseHost = base.host, let host = url.host else {
            return false
        }
        return baseHost.caseInsensitiveCompare(host) == .orderedSame
    }

    /// Downloads a media file into `Caches/Media/` with optional Bearer auth and size cap.
    func download(rawURL: String,
                  baseURL: String,
                  token: String?,
                  defaultExt: String,
                  maxBytes: Int64) async throws -> URL {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("cache://") {
            let name = String(trimmed.dropFirst("cache://".count))
            if let existing = existingFile(named: name) { return existing }
            throw MediaError.badURL
        }
        guard let url = Self.resolveURL(trimmed, baseURL: baseURL) else {
            throw MediaError.badURL
        }
        let ext = url.pathExtension.isEmpty ? defaultExt : url.pathExtension
        let target = cacheFileURL(forKey: url.absoluteString, ext: ext)
        if FileManager.default.fileExists(atPath: target.path) {
            touch(target)
            return target
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        if let token, !token.isEmpty, Self.shouldAttachAuth(url: url, baseURL: baseURL) {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (tempURL, response): (URL, URLResponse)
        do {
            (tempURL, response) = try await session.download(for: request)
        } catch {
            throw MediaError.transport(HermesClient.describe(error))
        }
        defer { try? FileManager.default.removeItem(at: tempURL) }

        guard let http = response as? HTTPURLResponse else {
            throw MediaError.transport("服务器无响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw MediaError.httpStatus(http.statusCode)
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        if size > maxBytes {
            throw MediaError.tooLarge(limitMB: max(1, Int(maxBytes / (1024 * 1024))))
        }

        ensureDirectory()
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tempURL, to: target)
        ioQueue.async { [weak self] in self?.evictIfNeeded() }
        return target
    }

    /// Decodes a `data:image/...;base64,...` or raw base64 payload and caches it on disk.
    func cacheDataURL(_ dataURL: String, maxBytes: Int64 = defaultMaxImageBytes) -> URL? {
        guard let comma = dataURL.firstIndex(of: ",") else { return nil }
        let header = String(dataURL[..<comma]).lowercased()
        let payload = String(dataURL[dataURL.index(after: comma)...])
        let ext = Self.extFromMime(header)
        let target = cacheFileURL(forKey: dataURL, ext: ext)
        if FileManager.default.fileExists(atPath: target.path) {
            touch(target)
            return target
        }
        guard let decoded = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
              Int64(decoded.count) <= maxBytes else { return nil }
        return store(data: decoded, key: dataURL, ext: ext)
    }

    func cacheBase64Image(mime: String, payload: String, maxBytes: Int64 = defaultMaxImageBytes) -> URL? {
        let ext = Self.extFromMime(mime)
        let key = "b64:\(mime):\(payload.prefix(64)):\(payload.count)"
        let target = cacheFileURL(forKey: key, ext: ext)
        if FileManager.default.fileExists(atPath: target.path) {
            touch(target)
            return target
        }
        guard let decoded = Data(base64Encoded: payload, options: .ignoreUnknownCharacters),
              Int64(decoded.count) <= maxBytes else { return nil }
        return store(data: decoded, key: key, ext: ext)
    }

    private static func extFromMime(_ raw: String) -> String {
        if raw.contains("png") { return "png" }
        if raw.contains("gif") { return "gif" }
        if raw.contains("webp") { return "webp" }
        return "jpg"
    }

    /// Memory-efficient downsampling via ImageIO: maxPixel = 512 for inline thumbnails, 2048 for full-screen.
    static func downsample(fileURL: URL, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
            return UIImage(contentsOfFile: fileURL.path)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        return UIImage(contentsOfFile: fileURL.path)
    }

    // MARK: - Accounting & Eviction

    func totalBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var total: Int64 = 0
        for url in files {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func formattedSize() -> String {
        ByteCountFormatter.string(fromByteCount: totalBytes(), countStyle: .file)
    }

    func clearAll() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for url in files {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    func evictIfNeeded(limitBytes: Int64 = maxCacheBytes) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        struct Entry { let url: URL; let size: Int64; let date: Date }
        var entries: [Entry] = []
        var total: Int64 = 0
        for url in files {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = Int64(values?.fileSize ?? 0)
            let date = values?.contentModificationDate ?? .distantPast
            total += size
            entries.append(Entry(url: url, size: size, date: date))
        }
        guard total > limitBytes else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries {
            guard total > limitBytes else { break }
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
