import Foundation

// Wire types and the SSE parser for the gateway's run API (`/v1/runs`).
//
// A run is created once (`POST /v1/runs` → 202 + `run_id`) and its answer lives on
// the gateway: the client can attach, drop, reattach or poll status without the turn
// depending on any single HTTP connection.

/// One `tool.started` / `tool.completed` / `tool.failed` event of a run.
struct ToolActivityEvent: Equatable {
    let callID: String?
    let tool: String
    let preview: String?
    let duration: Double?
    let failed: Bool
    var arguments: String? = nil
    var output: String? = nil
}

/// A pending authorization request from the gateway (`approval.request` event or the
/// `approval` field of a run whose status is `waiting_for_approval`). `command` and
/// `detail` are already redacted by the server before egress.
struct ApprovalRequest: Codable, Equatable, Hashable, Identifiable {
    var requestID: String?
    var command: String
    var detail: String?
    var choices: [String]
    var timeoutSeconds: Double?
    /// The execution generation the prompt belongs to. Servers running the session-authority
    /// store reject an approval without it (400 `invalid_params`).
    var executionGeneration: Int?

    var id: String { requestID ?? command }

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        // The session-authority SSE stream names the prompt `prompt_id`; the status
        // snapshot and older gateways use `request_id`. Read both.
        case promptID = "prompt_id"
        case command
        case detail = "description"
        case choices
        case timeoutSeconds = "timeout_s"
        case executionGeneration = "execution_generation"
    }

    init(requestID: String?, command: String, detail: String?, choices: [String],
         timeoutSeconds: Double? = nil, executionGeneration: Int? = nil) {
        self.requestID = requestID
        self.command = command
        self.detail = detail
        self.choices = choices
        self.timeoutSeconds = timeoutSeconds
        self.executionGeneration = executionGeneration
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? container.decode(String.self, forKey: .requestID))
            ?? (try? container.decode(String.self, forKey: .promptID))
        command = (try? container.decode(String.self, forKey: .command)) ?? ""
        detail = try? container.decode(String.self, forKey: .detail)
        choices = (try? container.decode([String].self, forKey: .choices)) ?? ["once", "deny"]
        if let value = try? container.decode(Double.self, forKey: .timeoutSeconds) {
            timeoutSeconds = value
        } else if let value = try? container.decode(Int.self, forKey: .timeoutSeconds) {
            timeoutSeconds = Double(value)
        } else {
            timeoutSeconds = nil
        }
        if let value = try? container.decode(Int.self, forKey: .executionGeneration) {
            executionGeneration = value
        } else if let value = try? container.decode(Double.self, forKey: .executionGeneration) {
            executionGeneration = Int(value)
        } else {
            executionGeneration = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestID, forKey: .requestID)
        try container.encode(command, forKey: .command)
        try container.encodeIfPresent(detail, forKey: .detail)
        try container.encode(choices, forKey: .choices)
        try container.encodeIfPresent(timeoutSeconds, forKey: .timeoutSeconds)
        try container.encodeIfPresent(executionGeneration, forKey: .executionGeneration)
    }
}

struct RunUsage: Decodable, Equatable {
    let inputTokens: Int?
    let outputTokens: Int?
    let totalTokens: Int?
    let cacheReadTokens: Int?
    let cacheWriteTokens: Int?
    let reasoningTokens: Int?

    enum CodingKeys: String, CodingKey {
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case totalTokens = "total_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheWriteTokens = "cache_write_tokens"
        case reasoningTokens = "reasoning_tokens"
    }

    init(inputTokens: Int?,
         outputTokens: Int?,
         totalTokens: Int? = nil,
         cacheReadTokens: Int? = nil,
         cacheWriteTokens: Int? = nil,
         reasoningTokens: Int? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.reasoningTokens = reasoningTokens
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = Self.int(container, .inputTokens)
        outputTokens = Self.int(container, .outputTokens)
        totalTokens = Self.int(container, .totalTokens)
        cacheReadTokens = Self.int(container, .cacheReadTokens)
        cacheWriteTokens = Self.int(container, .cacheWriteTokens)
        reasoningTokens = Self.int(container, .reasoningTokens)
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
    /// Present while the run waits for the user to answer an approval prompt.
    let approval: ApprovalRequest?
    /// The gateway session this run wrote into — used to bind a fresh local
    /// conversation to the shared server session after its first turn.
    let sessionID: String?
    /// Execution generation of the run; required when answering an approval on servers
    /// backed by the session-authority store.
    let executionGeneration: Int?

    static let terminalStates: Set<String> = ["completed", "failed", "cancelled", "interrupted"]

    var terminal: Bool { Self.terminalStates.contains(status) }

    enum CodingKeys: String, CodingKey {
        case status, output, error, usage, runtime, approval
        case sessionID = "session_id"
        case executionGeneration = "execution_generation"
        case pendingControls = "pending_controls"
    }

    /// One entry of the session-authority run's `pending_controls` list.
    private struct PendingControl: Decodable {
        let kind: String?
        let promptID: String?
        let executionGeneration: Int?
        let command: String?
        let detail: String?
        let choices: [String]?
        let timeoutSeconds: Double?

        enum CodingKeys: String, CodingKey {
            case kind, command, choices
            case detail = "description"
            case promptID = "prompt_id"
            case executionGeneration = "execution_generation"
            case timeoutSeconds = "timeout_s"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            kind = try? container.decode(String.self, forKey: .kind)
            promptID = try? container.decode(String.self, forKey: .promptID)
            if let value = try? container.decode(Int.self, forKey: .executionGeneration) {
                executionGeneration = value
            } else if let value = try? container.decode(Double.self, forKey: .executionGeneration) {
                executionGeneration = Int(value)
            } else {
                executionGeneration = nil
            }
            command = try? container.decode(String.self, forKey: .command)
            detail = try? container.decode(String.self, forKey: .detail)
            choices = try? container.decode([String].self, forKey: .choices)
            if let value = try? container.decode(Double.self, forKey: .timeoutSeconds) {
                timeoutSeconds = value
            } else if let value = try? container.decode(Int.self, forKey: .timeoutSeconds) {
                timeoutSeconds = Double(value)
            } else {
                timeoutSeconds = nil
            }
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = (try? container.decode(String.self, forKey: .status)) ?? "unknown"
        output = try? container.decode(String.self, forKey: .output)
        error = try? container.decode(String.self, forKey: .error)
        usage = try? container.decode(RunUsage.self, forKey: .usage)
        runtime = try? container.decode(RunRuntime.self, forKey: .runtime)
        sessionID = try? container.decode(String.self, forKey: .sessionID)
        if let value = try? container.decode(Int.self, forKey: .executionGeneration) {
            executionGeneration = value
        } else if let value = try? container.decode(Double.self, forKey: .executionGeneration) {
            executionGeneration = Int(value)
        } else {
            executionGeneration = nil
        }
        if let direct = try? container.decode(ApprovalRequest.self, forKey: .approval) {
            approval = direct
        } else if let controls = try? container.decode([PendingControl].self, forKey: .pendingControls),
                  let pending = controls.first(where: { ($0.kind ?? "approval") == "approval" }) {
            approval = ApprovalRequest(
                requestID: pending.promptID,
                command: pending.command ?? "",
                detail: pending.detail,
                choices: pending.choices ?? ["once", "deny"],
                timeoutSeconds: pending.timeoutSeconds,
                executionGeneration: pending.executionGeneration ?? executionGeneration)
        } else {
            approval = nil
        }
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
    case approval(ApprovalRequest)
    case approvalResolved(requestID: String?, choice: String?)
    case toolStarted(ToolActivityEvent)
    case toolCompleted(ToolActivityEvent)
    case reasoning(String)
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
            return RunFrame(seq: seq, kind: .approval(approval(from: object)))
        case "approval.responded":
            return RunFrame(seq: seq, kind: .approvalResolved(requestID: object["request_id"] as? String,
                                                               choice: object["choice"] as? String))
        case "tool.started":
            return RunFrame(seq: seq, kind: .toolStarted(toolEvent(object, failed: false)))
        case "tool.completed", "tool.failed":
            let failed = name == "tool.failed" || (object["error"] as? Bool) == true
                || (object["is_error"] as? Bool) == true
            return RunFrame(seq: seq, kind: .toolCompleted(toolEvent(object, failed: failed)))
        case "tool.progress", "tool.delta":
            return RunFrame(seq: seq, kind: .activity)
        case "reasoning.available":
            let text = (object["text"] as? String) ?? (object["delta"] as? String) ?? ""
            guard !text.isEmpty else { return nil }
            return RunFrame(seq: seq, kind: .reasoning(text))
        case "replay.truncated":
            return RunFrame(seq: nil, kind: .truncated)
        default:
            return RunFrame(seq: seq, kind: .other)
        }
    }

    private func toolEvent(_ object: [String: Any], failed: Bool) -> ToolActivityEvent {
        let tool = (object["tool"] as? String) ?? (object["name"] as? String) ?? "tool"
        let callID = (object["tool_call_id"] as? String) ?? (object["call_id"] as? String)
        let preview = object["preview"] as? String
        let arguments = stringifyField(object["arguments"] ?? object["args"] ?? object["input"])
        let output = stringifyField(object["output"] ?? object["result"] ?? object["content"])
        var duration: Double?
        if let value = object["duration"] as? NSNumber { duration = value.doubleValue }
        else if let value = object["duration"] as? Double { duration = value }
        return ToolActivityEvent(callID: callID, tool: tool, preview: preview,
                                 duration: duration, failed: failed,
                                 arguments: arguments, output: output)
    }

    private func stringifyField(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let str = value as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    /// Lenient: missing fields fall back to sensible defaults so a gateway that
    /// adds or drops keys never breaks the stream.
    private func approval(from object: [String: Any]) -> ApprovalRequest {
        let choices = (object["choices"] as? [String]) ?? ["once", "deny"]
        var timeout: Double?
        if let value = object["timeout_s"] as? NSNumber { timeout = value.doubleValue }
        let generation = (object["execution_generation"] as? NSNumber)?.intValue
        return ApprovalRequest(
            requestID: (object["request_id"] as? String) ?? (object["prompt_id"] as? String),
            command: (object["command"] as? String) ?? "",
            detail: object["description"] as? String,
            choices: choices,
            timeoutSeconds: timeout,
            executionGeneration: generation
        )
    }

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value)
        else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
