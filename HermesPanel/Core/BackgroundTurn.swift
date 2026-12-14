import Foundation
import UIKit
import UserNotifications

/// Runs a single non-streaming turn in a background `URLSession`.
///
/// iOS suspends an app shortly after it leaves the foreground and a data task
/// streaming SSE dies with it. Upload/download tasks in a background session are
/// the one exception: the system keeps them running while the app is suspended,
/// wakes the app to hand over the response, and even relaunches it after
/// termination. That is how the answer is still there when the user comes back.
///
/// Streaming is not possible here — the turn is re-issued with `stream: false` and
/// the finished text is appended to the conversation when the download completes.
final class BackgroundTurnRunner: NSObject, URLSessionDownloadDelegate, URLSessionDataDelegate {
    static let shared = BackgroundTurnRunner()
    static let sessionIdentifier = "com.example.hermespanel.turns"
    static let finished = Notification.Name("HermesPanel.backgroundTurnFinished")

    private var session: URLSession?
    private var jobs: [Int: [String: String]] = [:]
    /// A background *upload* task delivers its response body through the data
    /// delegate (spooled to disk, handed over in one chunk), never through
    /// `didFinishDownloadingTo`. The bytes are collected here until the task
    /// completes. Without this the answer was silently dropped: the task ended
    /// with `error == nil` and nothing was ever appended to the conversation.
    private var buffers: [Int: Data] = [:]
    /// `submit` runs on the main actor while the delegate callbacks arrive on the
    /// session's own queue; every job lookup goes through this lock.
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

    /// Hands one turn to the system. Returns false when the body cannot be staged,
    /// in which case the caller keeps its normal foreground behaviour.
    @discardableResult
    func submit(request: URLRequest,
                body: Data,
                conversationID: String,
                messageID: String,
                model: String) -> Bool {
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
        task.taskDescription = "\(conversationID)|\(messageID)|\(model)"
        lock.lock()
        jobs[task.taskIdentifier] = ["conversation": conversationID,
                                     "message": messageID,
                                     "model": model]
        lock.unlock()
        task.resume()
        return true
    }

    /// Follows a gateway run through its event stream from a background download
    /// task. The stream closes once the run reaches a terminal state; iOS keeps
    /// the download alive while the app is suspended and hands the whole body
    /// over when it finishes.
    @discardableResult
    func watch(request: URLRequest,
               conversationID: String,
               messageID: String,
               model: String,
               runID: String) -> Bool {
        activate()
        guard let session else { return false }
        let task = session.downloadTask(with: request)
        task.taskDescription = "\(conversationID)|\(messageID)|\(model)|\(runID)"
        lock.lock()
        jobs[task.taskIdentifier] = ["conversation": conversationID,
                                     "message": messageID,
                                     "model": model,
                                     "run": runID]
        lock.unlock()
        task.resume()
        return true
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

    /// Response body of the background upload task. iOS hands it over in one
    /// chunk when the request is done; it is applied in `didCompleteWithError`.
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        buffers[dataTask.taskIdentifier, default: Data()].append(data)
        lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            if (error as? URLError)?.code == .cancelled { return }
            deliver(text: nil, failure: error.localizedDescription, info: takeJob(task))
            return
        }
        // Download tasks deliver their body in `didFinishDownloadingTo`; this
        // callback fires again afterwards with an empty buffer. Without the
        // guard a finished run was reported a second time as "still running".
        if task is URLSessionDownloadTask { return }
        // Upload tasks report success only here; the body sits in `buffers`.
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
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.finished, object: nil, userInfo: payload)
            if notify { Self.notifyUser(text: text, failure: failure) }
        }
    }

    private func takeJob(_ task: URLSessionTask) -> [String: String] {
        lock.lock()
        let stored = jobs.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        return stored ?? Self.describe(task)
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

    /// Turns a downloaded run event stream into the payload the app applies. The
    /// terminal event is authoritative; deltas only fill in when its output is
    /// missing. A body without a terminal event means the run was still going
    /// when the stream closed: the run id stays on the message so the foreground
    /// watcher reattaches, and no "completed" notification is posted.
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
        let parts = (task.taskDescription ?? "").split(separator: "|").map(String.init)
        guard parts.count >= 3 else { return [:] }
        var info = ["conversation": parts[0], "message": parts[1], "model": parts[2]]
        if parts.count >= 4, !parts[3].isEmpty { info["run"] = parts[3] }
        return info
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

    private static func notifyUser(text: String?, failure: String?) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "Hermes"
            content.body = failure.map { "回复失败：\($0)" } ?? "回复已完成"
            content.sound = .default
            let request = UNNotificationRequest(identifier: UUID().uuidString,
                                                content: content,
                                                trigger: nil)
            center.add(request)
        }
    }
}
