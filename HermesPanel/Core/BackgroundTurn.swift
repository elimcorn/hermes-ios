import Foundation
import UIKit
import UserNotifications

/// Structured metadata persisted inside `URLSessionTask.taskDescription` so a
/// background turn survives app suspension/relaunch with full multi-server context.
struct BackgroundJobMeta: Codable, Equatable {
    var backendID: String?
    var backendName: String?
    var conversationID: String
    var messageID: String
    var model: String
    var runID: String?
    var kind: String?

    enum CodingKeys: String, CodingKey {
        case backendID = "backend_id"
        case backendName = "backend_name"
        case conversationID = "conversation_id"
        case messageID = "message_id"
        case model
        case runID = "run_id"
        case kind
    }

    func encodeTaskDescription() -> String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Decodes JSON metadata written by v1.21+ or falls back to the legacy
    /// pipe-delimited format (`conversationID|messageID|model[|runID]`).
    static func decodeTaskDescription(_ raw: String?) -> BackgroundJobMeta? {
        guard let raw, !raw.isEmpty else { return nil }
        if raw.first == "{", let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(BackgroundJobMeta.self, from: data) {
            return decoded
        }
        let parts = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, !parts[0].isEmpty else { return nil }
        let run = (parts.count >= 4 && !parts[3].isEmpty) ? parts[3] : nil
        return BackgroundJobMeta(backendID: nil,
                                 backendName: nil,
                                 conversationID: parts[0],
                                 messageID: parts[1],
                                 model: parts[2],
                                 runID: run,
                                 kind: run != nil ? "run" : "upload")
    }

    func toUserInfo() -> [String: String] {
        var info: [String: String] = [
            "conversation": conversationID,
            "message": messageID,
            "model": model
        ]
        if let backendID, !backendID.isEmpty { info["backend_id"] = backendID }
        if let backendName, !backendName.isEmpty { info["backend_name"] = backendName }
        if let runID, !runID.isEmpty { info["run"] = runID }
        if let kind, !kind.isEmpty { info["kind"] = kind }
        return info
    }
}

/// Runs a single non-streaming turn or watches a gateway run in a background `URLSession`.
///
/// iOS suspends an app shortly after it leaves the foreground and a data task
/// streaming SSE dies with it. Upload/download tasks in a background session are
/// the one exception: the system keeps them running while the app is suspended,
/// wakes the app to hand over the response, and even relaunches it after
/// termination.
final class BackgroundTurnRunner: NSObject, URLSessionDownloadDelegate, URLSessionDataDelegate {
    static let shared = BackgroundTurnRunner()
    static let sessionIdentifier = "com.example.hermespanel.turns"
    static let finished = Notification.Name("HermesPanel.backgroundTurnFinished")

    private var session: URLSession?
    private var jobs: [Int: [String: String]] = [:]
    /// Active `(backendID, runID)` keys currently watched by a background download task
    /// so repeated `handOffToBackground` calls never spawn duplicate watchers.
    private var activeWatchKeys: Set<String> = []
    /// A background *upload* task delivers its response body through the data
    /// delegate (spooled to disk, handed over in one chunk), never through
    /// `didFinishDownloadingTo`.
    private var buffers: [Int: Data] = [:]
    private let lock = NSLock()
    /// Set by the app delegate when iOS relaunches the app for background events.
    var completionHandler: (() -> Void)?

    func activate() {
        guard session == nil else { return }
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.sessionSendsLaunchEvents = true
        config.isDiscretionary = false
        config.waitsForConnectivity = true
        config.timeoutIntervalForRequest = 900
        config.timeoutIntervalForResource = 3600
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    private static func watchKey(backendID: String, runID: String) -> String {
        "\(backendID)::\(runID)"
    }

    /// Hands one turn to the system. Returns false when the body cannot be staged,
    /// in which case the caller keeps its normal foreground behaviour.
    @discardableResult
    func submit(request: URLRequest,
                body: Data,
                conversationID: String,
                messageID: String,
                model: String,
                backendID: String = BackendStore.legacyID,
                backendName: String = "") -> Bool {
        activate()
        guard let session else { return false }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("turn-\(UUID().uuidString).json")
        do {
            try body.write(to: file, options: .atomic)
        } catch {
            return false
        }
        var upload = request
        upload.httpBody = nil   // the file is the body for an upload task
        let task = session.uploadTask(with: upload, fromFile: file)
        let meta = BackgroundJobMeta(backendID: backendID,
                                     backendName: backendName,
                                     conversationID: conversationID,
                                     messageID: messageID,
                                     model: model,
                                     runID: nil,
                                     kind: "upload")
        task.taskDescription = meta.encodeTaskDescription() ?? "\(conversationID)|\(messageID)|\(model)"
        lock.lock()
        jobs[task.taskIdentifier] = meta.toUserInfo()
        lock.unlock()
        task.resume()
        return true
    }

    /// Follows a gateway run through its event stream from a background download
    /// task. Deduplicates by `(backendID, runID)` so the same run isn't watched twice.
    @discardableResult
    func watch(request: URLRequest,
               conversationID: String,
               messageID: String,
               model: String,
               runID: String,
               backendID: String = BackendStore.legacyID,
               backendName: String = "") -> Bool {
        activate()
        guard let session else { return false }
        let key = Self.watchKey(backendID: backendID, runID: runID)
        lock.lock()
        if activeWatchKeys.contains(key) {
            lock.unlock()
            return false
        }
        activeWatchKeys.insert(key)
        lock.unlock()

        let task = session.downloadTask(with: request)
        let meta = BackgroundJobMeta(backendID: backendID,
                                     backendName: backendName,
                                     conversationID: conversationID,
                                     messageID: messageID,
                                     model: model,
                                     runID: runID,
                                     kind: "run")
        task.taskDescription = meta.encodeTaskDescription() ?? "\(conversationID)|\(messageID)|\(model)|\(runID)"
        lock.lock()
        jobs[task.taskIdentifier] = meta.toUserInfo()
        lock.unlock()
        task.resume()
        return true
    }

    /// Cancels background *watch* downloads only. A watch is just a read of the
    /// run event stream, so dropping it leaves the gateway run untouched and stops
    /// the background task from writing a second copy of the same answer while the
    /// foreground watcher is reattaching.
    func cancelRunWatches() {
        guard let session else { return }
        session.getAllTasks { tasks in
            for task in tasks where task is URLSessionDownloadTask {
                let meta = BackgroundJobMeta.decodeTaskDescription(task.taskDescription)
                if meta?.kind == "run" || meta?.runID != nil {
                    task.cancel()
                }
            }
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let data = (try? Data(contentsOf: location)) ?? Data()
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        finish(data: data, status: status, info: takeJob(downloadTask))
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        buffers[dataTask.taskIdentifier, default: Data()].append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as? URLError)?.code == .cancelled {
                _ = takeJob(task)
                return
            }
            deliver(text: nil, failure: error.localizedDescription, info: takeJob(task))
            return
        }
        if task is URLSessionDownloadTask { return }
        let data = takeBuffer(task)
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        finish(data: data, status: status, info: takeJob(task))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { [weak self] in
            self?.completionHandler?()
            self?.completionHandler = nil
        }
    }

    // MARK: - Helpers

    private func deliver(text: String?, failure: String?, info: [String: String], notify: Bool = true) {
        guard !info.isEmpty else { return }
        var payload = info
        if let text { payload["text"] = text }
        if let failure { payload["failure"] = failure }
        payload["notify"] = notify ? "1" : "0"
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.finished, object: nil, userInfo: payload)
        }
    }

    private func takeJob(_ task: URLSessionTask) -> [String: String] {
        lock.lock()
        let stored = jobs.removeValue(forKey: task.taskIdentifier)
        let resolved = stored ?? Self.describe(task)
        if let runID = resolved["run"], !runID.isEmpty {
            let backendID = resolved["backend_id"] ?? BackendStore.legacyID
            activeWatchKeys.remove(Self.watchKey(backendID: backendID, runID: runID))
        }
        lock.unlock()
        return resolved
    }

    private func takeBuffer(_ task: URLSessionTask) -> Data {
        lock.lock()
        let data = buffers.removeValue(forKey: task.taskIdentifier) ?? Data()
        lock.unlock()
        return data
    }

    private func finish(data: Data, status: Int, info: [String: String]) {
        if info["run"] != nil {
            finishRun(data: data, status: status, info: info)
            return
        }
        if let text = Self.answer(from: data), !text.isEmpty {
            deliver(text: text, failure: nil, info: info)
        } else if status >= 400 {
            deliver(text: nil, failure: Self.message(from: data) ?? "服务器返回 \(status)", info: info)
        } else {
            deliver(text: nil, failure: Self.message(from: data) ?? "模型没有返回内容", info: info)
        }
    }

    private func finishRun(data: Data, status: Int, info: [String: String]) {
        var info = info
        if status >= 400 {
            deliver(text: nil, failure: Self.message(from: data) ?? "服务器返回 \(status)", info: info)
            return
        }
        let frames = RunEventParser.parse(String(decoding: data, as: UTF8.self))
        var streamed = ""
        var terminal: RunEventKind?
        for frame in frames {
            switch frame.kind {
            case let .delta(chunk), let .interim(chunk):
                streamed += chunk
            case let .usage(usage):
                info["prompt"] = String(usage.prompt)
                info["completion"] = String(usage.completion)
            case let .completed(output, usage, runtime):
                if let usage {
                    info["prompt"] = String(usage.prompt)
                    info["completion"] = String(usage.completion)
                }
                if let model = runtime?.model, !model.isEmpty { info["model"] = model }
                if !output.isEmpty { streamed = output }
                terminal = frame.kind
            case .failed, .cancelled, .interrupted:
                terminal = frame.kind
            default:
                break
            }
        }
        let text: String? = streamed.isEmpty ? nil : streamed
        guard let terminal else {
            info["pending"] = "1"
            deliver(text: text, failure: nil, info: info, notify: false)
            return
        }
        switch terminal {
        case .completed:
            deliver(text: text, failure: nil, info: info)
        case let .failed(message, _):
            deliver(text: text, failure: message, info: info)
        case .cancelled:
            deliver(text: text, failure: "已停止", info: info)
        case let .interrupted(message):
            deliver(text: text, failure: message ?? "网关重启，运行已中断", info: info)
        default:
            deliver(text: text, failure: "运行失败", info: info)
        }
    }

    private static func describe(_ task: URLSessionTask) -> [String: String] {
        guard let meta = BackgroundJobMeta.decodeTaskDescription(task.taskDescription) else {
            return [:]
        }
        return meta.toUserInfo()
    }

    private static func answer(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { return nil }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func message(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return String(data: data.prefix(200), encoding: .utf8)
        }
        if let error = object["error"] as? [String: Any], let text = error["message"] as? String {
            return text
        }
        return nil
    }

    /// Asked once at launch: a permission prompt cannot appear while the app is
    /// already in the background, so requesting it at completion time is too late.
    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
