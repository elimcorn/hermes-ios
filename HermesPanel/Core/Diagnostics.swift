import Foundation
import MetricKit
import Combine

/// Only typed metadata may enter this log. Never accept URLs, errors, headers or text.
struct DiagnosticEvent: Codable, Equatable {
    enum Category: String, Codable { case http, transport, persistence, retry, crash, lifecycle }
    var date: Date = Date()
    var category: Category
    var status: Int?
    var retry: Int
    var durationMS: Int
}

final class Diagnostics: @unchecked Sendable {
    static let shared = Diagnostics()
    private let lock = NSLock()
    private let file: URL
    private var events: [DiagnosticEvent]

    init(file: URL = Persistence.directory.appendingPathComponent("diagnostics.json")) {
        self.file = file
        events = (try? JSONDecoder().decode([DiagnosticEvent].self, from: Data(contentsOf: file))) ?? []
        events = Array(events.suffix(500))
    }

    func record(_ category: DiagnosticEvent.Category, status: Int? = nil, retry: Int = 0, duration: TimeInterval = 0) {
        lock.lock(); defer { lock.unlock() }
        events.append(DiagnosticEvent(category: category, status: status, retry: max(0, retry), durationMS: max(0, Int(duration * 1000))))
        events = Array(events.suffix(500))
        save()
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        events.removeAll()
        save()
    }

    func export() -> String {
        lock.lock(); defer { lock.unlock() }
        let iso = ISO8601DateFormatter()
        return (["Hermes Panel diagnostics (metadata only)", "time\tcategory\tHTTP\tretry\tduration_ms"] + events.map {
            "\(iso.string(from: $0.date))\t\($0.category.rawValue)\t\($0.status.map { String($0) } ?? "-")\t\($0.retry)\t\($0.durationMS)"
        }).joined(separator: "\n")
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(events).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { /* Logging must never interrupt a request. */ }
    }
}

/// MetricKit delivers diagnostics asynchronously (often on the following day).
/// Keep only diagnostic metadata; nothing is uploaded.
final class CrashDiagnostics: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashDiagnostics()
    static let file = Persistence.directory.appendingPathComponent("crash-diagnostics.txt")
    func start() { MXMetricManager.shared.add(self) }
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let crashes = payloads.flatMap { $0.crashDiagnostics ?? [] }
        guard !crashes.isEmpty else { return }
        let text = crashes.map { String(data: $0.jsonRepresentation(), encoding: .utf8) ?? "" }.joined(separator: "\n")
        try? FileManager.default.createDirectory(at: Persistence.directory, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        UserDefaults.standard.set(true, forKey: "crashDiagnosticsUnread")
        Diagnostics.shared.record(.crash)
    }
    func didReceive(_ payloads: [MXMetricPayload]) { }
    static func export() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "No MetricKit crash diagnostics received." }
}

struct UpdateManifest: Codable, Equatable {
    var build: Int
    var downloadURL: URL
    var releaseNotes: String
    var minimumSupportedVersion: String

    enum CodingKeys: String, CodingKey {
        case build
        case downloadURL = "download_url"
        case releaseNotes = "release_notes"
        case minimumSupportedVersion = "minimum_supported_version"
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let manifestURLString = "https://dl.lcorn.top:8443/version.json"
    static let autoCheckKey = "updateAutoCheckEnabled"

    @Published var available: UpdateManifest?
    @Published var isChecking = false
    @Published var lastStatusText: String?

    static var isAutoCheckEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: autoCheckKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: autoCheckKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: autoCheckKey) }
    }

    static func isNewer(manifestBuild: Int, currentBuild: Int) -> Bool {
        manifestBuild > currentBuild
    }

    func check(force: Bool = false) async {
        let defaults = UserDefaults.standard
        if !force {
            guard Self.isAutoCheckEnabled else { return }
            let last = defaults.object(forKey: "updateLastCheck") as? Date ?? .distantPast
            guard Date().timeIntervalSince(last) >= 86_400 else { return }
        }
        isChecking = true
        defer { isChecking = false }
        defaults.set(Date(), forKey: "updateLastCheck")
        guard let url = URL(string: Self.manifestURLString) else { return }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else {
                if force { lastStatusText = "检查失败（HTTP \(status)）" }
                return
            }
            let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
            let current = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0") ?? 0
            guard manifest.downloadURL.scheme == "https",
                  Self.isNewer(manifestBuild: manifest.build, currentBuild: current) else {
                available = nil
                if force { lastStatusText = "已是最新版本（Build \(current)）" }
                return
            }
            if !force && manifest.build == defaults.integer(forKey: "updateSkippedBuild") {
                return
            }
            available = manifest
            lastStatusText = "发现新版本 Build \(manifest.build)"
        } catch {
            if force { lastStatusText = "检查失败：\(error.localizedDescription)" }
        }
    }

    func skip() {
        if let available { UserDefaults.standard.set(available.build, forKey: "updateSkippedBuild") }
        available = nil
    }
}
