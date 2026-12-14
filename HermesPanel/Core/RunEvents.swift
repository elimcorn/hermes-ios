import Foundation

// Wire types and the SSE parser for the gateway's run API (`/v1/runs`).
//
// A run is created once (`POST /v1/runs` → 202 + `run_id`) and its answer lives on
// the gateway: the client can attach, drop, reattach or poll status without the turn
// depending on any single HTTP connection.

struct RunUsage: Decodable, Equatable {
    let inputTokens: Int?
    let outputTokens: Int?
    let totalTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case totalTokens = "total_tokens"
    }

    init(inputTokens: Int?, outputTokens: Int?, totalTokens: Int? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = Self.int(container, .inputTokens)
        outputTokens = Self.int(container, .outputTokens)
        totalTokens = Self.int(container, .totalTokens)
    }

    private static func int(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Int? {
        if let value = try? container.decode(Int.self, forKey: key) { return value }
        if let value = try? container.decode(Double.self, forKey: key) { return Int(value) }
        return nil
    }

    var prompt: Int { inputTokens ?? 0 }
    var completion: Int { outputTokens ?? 0 }
}

struct RunRuntime: Decodable, Equatable {
    let provider: String?
    let model: String?

    enum CodingKeys: String, CodingKey {
        case provider, model
    }

    init(provider: String?, model: String?) {
        self.provider = provider
        self.model = model
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        provider = try? container.decode(String.self, forKey: .provider)
        model = try? container.decode(String.self, forKey: .model)
    }
}

struct RunHandle: Decodable {
    let runID: String
    let status: String
    let replayed: Bool?

    enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case status
        case replayed
    }
}

struct RunStatus: Decodable {
    let status: String
    let output: String?
    let error: String?
    let usage: RunUsage?
    let runtime: RunRuntime?

    static let terminalStates: Set<String> = ["completed", "failed", "cancelled", "interrupted"]

    var terminal: Bool { Self.terminalStates.contains(status) }

    enum CodingKeys: String, CodingKey {
        case status, output, error, usage, runtime
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? container.decode(String.self, forKey: .status)) ?? "unknown"
        output = try? container.decode(String.self, forKey: .output)
        error = try? container.decode(String.self, forKey: .error)
        usage = try? container.decode(RunUsage.self, forKey: .usage)
        runtime = try? container.decode(RunRuntime.self, forKey: .runtime)
    }
}

enum RunEventKind: Equatable {
    case delta(String)
    case interim(String)
    case usage(RunUsage)
    case completed(output: String, usage: RunUsage?, runtime: RunRuntime?)
    case failed(message: String, partial: Bool)
    case cancelled
    case interrupted(message: String?)
    case approval(String?)
    case activity
    case truncated
    case other
}

struct RunFrame: Equatable {
    var seq: Int?
    var kind: RunEventKind
}

/// Incremental parser for the run event stream. Every `data:` line is one JSON event
/// named by its `event` field; `id:` lines and `: keepalive` comments are ignored.
struct RunEventParser {
    private var buffer = ""

    mutating func feed(_ chunk: String) -> [RunFrame] {
        buffer += chunk
        var frames: [RunFrame] = []
        while let newline = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<newline])
            buffer = String(buffer[buffer.index(after: newline)...])
            if let frame = parse(line: line) { frames.append(frame) }
        }
        return frames
    }

    mutating func flush() -> [RunFrame] {
        guard !buffer.isEmpty else { return [] }
        let rest = buffer
        buffer = ""
        return parse(line: rest).map { [$0] } ?? []
    }

    /// Parses a whole SSE body (as delivered by a background download task).
    static func parse(_ body: String) -> [RunFrame] {
        var parser = RunEventParser()
        var frames = parser.feed(body)
        frames.append(contentsOf: parser.flush())
        return frames
    }

    private func parse(line raw: String) -> RunFrame? {
        var line = raw
        if line.hasSuffix("\r") { line.removeLast() }
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, payload != "[DONE]" else { return nil }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let name = object["event"] as? String ?? ""
        let seq = (object["seq"] as? NSNumber)?.intValue

        switch name {
        case "message.delta":
            guard let delta = object["delta"] as? String, !delta.isEmpty else { return nil }
            return RunFrame(seq: seq, kind: .delta(delta))
        case "message.interim":
            // Commentary that was not already streamed as deltas is appended to the
            // visible answer while the turn is running; `run.completed.output` stays
            // authoritative and replaces it.
            guard let text = object["text"] as? String, !text.isEmpty,
                  (object["already_streamed"] as? Bool) != true else { return nil }
            return RunFrame(seq: seq, kind: .interim(text))
        case "usage":
            if let usage = decode(RunUsage.self, object["usage"] ?? object) {
                return RunFrame(seq: seq, kind: .usage(usage))
            }
            return RunFrame(seq: seq, kind: .other)
        case "run.completed":
            let output = object["output"] as? String ?? ""
            let usage = decode(RunUsage.self, object["usage"])
            let runtime = decode(RunRuntime.self, object["runtime"])
            return RunFrame(seq: seq, kind: .completed(output: output, usage: usage, runtime: runtime))
        case "run.failed":
            let message = (object["error"] as? String) ?? "运行失败"
            let partial = (object["partial"] as? Bool) ?? false
            return RunFrame(seq: seq, kind: .failed(message: message, partial: partial))
        case "run.cancelled":
            return RunFrame(seq: seq, kind: .cancelled)
        case "run.interrupted":
            return RunFrame(seq: seq, kind: .interrupted(message: object["error"] as? String))
        case "approval.request":
            let text = (object["command"] as? String) ?? (object["description"] as? String)
            return RunFrame(seq: seq, kind: .approval(text))
        case "tool.started", "tool.completed", "tool.progress", "tool.delta":
            return RunFrame(seq: seq, kind: .activity)
        case "replay.truncated":
            return RunFrame(seq: nil, kind: .truncated)
        default:
            return RunFrame(seq: seq, kind: .other)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value)
        else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
