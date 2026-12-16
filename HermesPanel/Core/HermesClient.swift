import Foundation

struct ChatEndpoint {
    let url: URL
    let token: String
    let provider: String?
    let model: String
    let sessionKey: String
    var reasoningEffort: String? = nil
    var temperature: Double? = nil
    var maxTokens: Int? = nil
}

enum HermesError: LocalizedError {
    case badURL
    case server(status: Int, message: String)
    case transport(String)
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "API 地址格式不正确"
        case let .server(status, message):
            let detail = message.isEmpty ? "请求失败" : message
            return "服务器返回 \(status)：\(detail)"
        case let .transport(message):
            return message
        case let .decode(message):
            return message
        }
    }

    var message: String { errorDescription ?? "请求失败" }
}

struct ModelOptionsProvider: Decodable {
    let slug: String
    let models: [String]?
    let isCurrent: Bool?
    /// Optional: gateways that know the real window can report it per provider.
    let contextWindow: Int?
    /// Per-model capability flags keyed by the raw model name.
    let capabilities: [String: ModelCapabilities]?
    /// Optional per-model pricing keyed by the raw model name.
    let pricing: [String: ModelPricing]?

    enum CodingKeys: String, CodingKey {
        case slug
        case models
        case isCurrent = "is_current"
        case contextWindow = "context_window"
        case capabilities
        case pricing
    }
}

struct ModelCapabilities: Decodable {
    let fast: Bool?
    let reasoning: Bool?
    /// Optional per-model context window reported by newer gateways.
    let contextWindow: Int?
    /// N-05: Allowed reasoning effort levels per model.
    let reasoningEfforts: [String]?

    enum CodingKeys: String, CodingKey {
        case fast
        case reasoning
        case contextWindow = "context_window"
        case reasoningEfforts = "reasoning_efforts"
    }
}

private struct ModelOptionsResponse: Decodable {
    let providers: [ModelOptionsProvider]
}

private struct ModelsResponse: Decodable {
    struct Entry: Decodable {
        let id: String
        let contextWindow: Int?

        enum CodingKeys: String, CodingKey {
            case id
            case contextWindow = "context_window"
        }
    }
    let data: [Entry]
}

/// Tracks the last frame that actually carried work (content, tool progress, finish).
final class ActivityClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date()

    func touch() {
        lock.lock(); last = Date(); lock.unlock()
    }

    var idle: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return Date().timeIntervalSince(last)
    }
}

final class HermesClient {
    /// Mobile links stall while the gateway runs tools, and a 60s default request
    /// timeout kills long streams. Keep the resource timeout well above one turn.
    private let session: URLSession

    /// The session is injectable so tests can drive it through a URLProtocol stub.
    init(session: URLSession? = nil) {
        self.session = session ?? HermesClient.makeSession()
    }

    private static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 300
        config.timeoutIntervalForResource = 3600
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }

    static func describe(_ error: Error) -> String {
        if let urlError = error as? URLError {
            let suffix = "（\(urlError.code.rawValue)）"
            switch urlError.code {
            case .notConnectedToInternet:
                return "设备当前没有网络" + suffix
            case .cannotFindHost, .dnsLookupFailed:
                return "找不到服务器地址" + suffix
            case .cannotConnectToHost:
                return "连不上服务器，检查地址和端口" + suffix
            case .networkConnectionLost:
                return "连接中断，可点重试" + suffix
            case .timedOut:
                return "请求超时" + suffix
            case .secureConnectionFailed, .serverCertificateUntrusted:
                return "HTTPS 证书校验失败" + suffix
            default:
                return "网络错误" + suffix
            }
        }
        return error.localizedDescription
    }

    static func endpointURL(base: String, path: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty else { return nil }
        var root = text
        if root.lowercased().hasSuffix("/v1") { root = String(root.dropLast(3)) }
        guard let url = URL(string: root + path), url.host != nil else { return nil }
        return url
    }

    static func chatURL(base: String) -> URL? {
        var text = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix("/chat/completions") { return URL(string: text) }
        return endpointURL(base: text, path: "/v1/chat/completions")
    }

    private func request(url: URL, token: String, method: String = "GET", body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        request.timeoutInterval = 30
        return request
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw HermesError.transport("响应格式无法解析")
        }
    }

    /// Validates a gateway URL/key pair and returns every model each provider
    /// offers, so the picker can actually switch between them instead of being
    /// locked to a single hard-coded name per provider.
    func fetchModelOptions(base: String, token: String) async throws -> [ModelEntry] {
        guard let url = Self.endpointURL(base: base, path: "/api/model/options") else {
            throw HermesError.badURL
        }
        let (data, response) = try await session.data(for: request(url: url, token: token))
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("无响应") }
        guard (200...299).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode,
                                     message: String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        let decoded = try decode(ModelOptionsResponse.self, from: data)
        let current = decoded.providers.filter { $0.isCurrent ?? false }
        let rest = decoded.providers.filter { !($0.isCurrent ?? false) }

        var seen = Set<String>()
        var entries: [ModelEntry] = []
        for provider in (current + rest) {
            let names = (provider.models ?? [])
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !names.isEmpty else { continue }

            // Default pick first, but keep the rest reachable.
            let preferred = names.filter { ModelDisplay.pretty($0) == "DeepSeek V4.1" }
            let ordered = preferred + names.filter { !preferred.contains($0) }

            for name in ordered {
                let caps = provider.capabilities?[name]
                let entry = ModelEntry.seeded(provider: provider.slug,
                                              model: name,
                                              displayName: ModelDisplay.pretty(name),
                                              contextWindow: caps?.contextWindow ?? provider.contextWindow,
                                              reasoning: caps?.reasoning,
                                              fast: caps?.fast,
                                              reasoningEfforts: caps?.reasoningEfforts,
                                              pricing: provider.pricing?[name])
                if seen.insert(entry.id).inserted {
                    entries.append(entry)
                }
            }
        }
        return entries
    }

    /// Cheap reachability/auth check for the server settings screen.
    func probeConnection(base: String, token: String) async throws -> Int {
        guard let url = Self.endpointURL(base: base, path: "/v1/models") else { throw HermesError.badURL }
        var probe = request(url: url, token: token)
        probe.timeoutInterval = 20
        let (data, response) = try await session.data(for: probe)
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("无响应") }
        guard (200...299).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode,
                                     message: String(data: data, encoding: .utf8)?.prefix(160).description ?? "")
        }
        return http.statusCode
    }

    /// Fallback for gateways without /api/model/options.
    func fetchModels(base: String, token: String) async throws -> [ModelEntry] {
        guard let url = Self.endpointURL(base: base, path: "/v1/models") else { throw HermesError.badURL }
        let (data, response) = try await session.data(for: request(url: url, token: token))
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("无响应") }
        guard (200...299).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode,
                                     message: String(data: data, encoding: .utf8)?.prefix(200).description ?? "")
        }
        let decoded = try decode(ModelsResponse.self, from: data)
        return decoded.data.map {
            .seeded(provider: "hermes",
                    model: $0.id,
                    displayName: ModelDisplay.pretty($0.id),
                    contextWindow: $0.contextWindow)
        }
    }

    /// Non-streaming twin of `streamChat`, used when the turn has to survive the
    /// app being suspended: a background URLSession can keep an upload alive.
    func backgroundRequest(endpoint: ChatEndpoint,
                           messages: [[String: Any]]) throws -> (request: URLRequest, body: Data) {
        var payload: [String: Any] = [
            "model": endpoint.model,
            "stream": false,
            "messages": messages
        ]
        if let provider = endpoint.provider, !provider.isEmpty {
            payload["provider"] = provider
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = self.request(url: endpoint.url, token: endpoint.token, method: "POST", body: body)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(endpoint.sessionKey, forHTTPHeaderField: "X-Hermes-Session-Key")
        // `request(...)` sets a 30 s timeout for short metadata calls. A
        // non-streaming turn sends nothing until the whole answer is ready, so
        // 30 s would cancel any task that takes longer than half a minute.
        request.timeoutInterval = 900
        return (request, body)
    }

    func streamChat(endpoint: ChatEndpoint, messages: [[String: Any]]) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var body: [String: Any] = [
                        "model": endpoint.model,
                        "stream": true,
                        "messages": messages
                    ]
                    if let provider = endpoint.provider, !provider.isEmpty {
                        body["provider"] = provider
                    }
                    if let effort = endpoint.reasoningEffort, !effort.isEmpty {
                        body["reasoning_effort"] = effort
                    }
                    if let temperature = endpoint.temperature {
                        body["temperature"] = temperature
                    }
                    if let maxTokens = endpoint.maxTokens, maxTokens > 0 {
                        body["max_tokens"] = maxTokens
                    }
                    var request = self.request(url: endpoint.url,
                                               token: endpoint.token,
                                               method: "POST",
                                               body: try JSONSerialization.data(withJSONObject: body))
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.setValue(endpoint.sessionKey, forHTTPHeaderField: "X-Hermes-Session-Key")
                    request.timeoutInterval = 600

                    let (bytes, response) = try await self.session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        var text = ""
                        for try await line in bytes.lines { text += line }
                        throw HermesError.server(status: http.statusCode,
                                                 message: String(text.prefix(300)))
                    }

                    let clock = ActivityClock()
                    let reader = Task {
                        var parser = SSEParser()
                        for try await line in bytes.lines {
                            if line.contains("\"tool\"") || line.contains("\"choices\"") {
                                clock.touch()
                            }
                            for event in parser.feed(line + "\n") {
                                continuation.yield(event)
                            }
                        }
                        for event in parser.flush() { continuation.yield(event) }
                    }
                    // A gateway stuck retrying a 429 upstream sends keepalives but no work;
                    // abort so the caller can fail over instead of hanging for 10+ minutes.
                    let watchdog = Task {
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                            if clock.idle > 100 {
                                reader.cancel()
                                continuation.finish(throwing: HermesError.transport("等待模型响应超时（100 秒）"))
                                return
                            }
                        }
                    }
                    defer { watchdog.cancel() }
                    do {
                        try await reader.value
                    } catch is CancellationError {
                        return
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as HermesError {
                    continuation.finish(throwing: error)
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: HermesError.transport(Self.describe(error)))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Run API (`/v1/runs`)

    /// Whether the gateway offers resumable runs. Anything unexpected (older gateway,
    /// proxy without `/v1/capabilities`) is a plain "no" so callers keep streaming.
    /// Fetches `/v1/capabilities` once and returns all known feature flags plus
    /// whether the gateway supports resumable runs. Missing fields default to false.
    func fetchCapabilities(base: String, token: String) async -> (capabilities: GatewayCapabilities, supportsRuns: Bool) {
        guard let url = Self.endpointURL(base: base, path: "/v1/capabilities") else {
            return (GatewayCapabilities(), false)
        }
        let start = Date()
        do {
            let (data, response) = try await session.data(for: request(url: url, token: token))
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            Diagnostics.shared.record(.http, status: status, duration: Date().timeIntervalSince(start))
            guard (200...299).contains(status) else {
                let message = status == 401 ? "401 密钥错误，请检查访问密钥" : "能力探测失败（HTTP \(status)）"
                return (GatewayCapabilities(probeError: message), false)
            }
            guard let parsed = GatewayCapabilities.parse(from: data) else {
                return (GatewayCapabilities(probeError: "网关未提供能力字段，请升级网关"), false)
            }
            return parsed
        } catch {
            Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
            return (GatewayCapabilities(probeError: "网络错误：" + Self.describe(error)), false)
        }
    }

    func supportsRuns(base: String, token: String) async -> Bool {
        guard let url = Self.endpointURL(base: base, path: "/v1/capabilities") else { return false }
        do {
            let (data, response) = try await session.data(for: request(url: url, token: token))
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = object["features"] as? [String: Any],
                  (features["run_submission"] as? Bool) == true,
                  (features["run_events_sse"] as? Bool) == true
            else { return false }
            return true
        } catch {
            return false
        }
    }

    /// Submits the turn once. The same `idempotencyKey` on a retry returns the run
    /// that was already created instead of starting a second turn.
    /// With a `sessionID` the gateway resumes that stored session (and its own
    /// history/model), so no model and no `conversation_history` are sent.
    func submitRun(base: String, token: String,
                   model: String, provider: String?,
                   sessionKey: String,
                   input: String, history: [[String: String]],
                   idempotencyKey: String,
                   sessionID: String? = nil,
                   reasoningEffort: String? = nil,
                   temperature: Double? = nil,
                   maxTokens: Int? = nil) async throws -> RunHandle {
        guard let url = Self.endpointURL(base: base, path: "/v1/runs") else { throw HermesError.badURL }
        var payload: [String: Any] = ["input": input]
        let boundSession = (sessionID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if boundSession.isEmpty {
            payload["model"] = model
            if let provider, !provider.isEmpty { payload["provider"] = provider }
            if !history.isEmpty { payload["conversation_history"] = history }
        } else {
            payload["session_id"] = boundSession
        }
        var modelOptions: [String: Any] = [:]
        if let reasoningEffort, !reasoningEffort.isEmpty {
            modelOptions["reasoning_effort"] = reasoningEffort
        }
        if let temperature {
            modelOptions["temperature"] = temperature
        }
        if let maxTokens, maxTokens > 0 {
            modelOptions["max_tokens"] = maxTokens
        }
        if !modelOptions.isEmpty {
            payload["model_options"] = modelOptions
        }
        var request = self.request(url: url, token: token, method: "POST",
                                   body: try JSONSerialization.data(withJSONObject: payload))
        if boundSession.isEmpty {
            request.setValue(sessionKey, forHTTPHeaderField: "X-Hermes-Session-Key")
        }
        request.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key")
        request.timeoutInterval = 60
        let start = Date()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
                throw HermesError.transport("服务器没有响应")
            }
            guard (200...299).contains(http.statusCode) else {
                Diagnostics.shared.record(.http, status: http.statusCode, duration: Date().timeIntervalSince(start))
                throw HermesError.server(status: http.statusCode, message: Self.errorMessage(data))
            }
            return try decode(RunHandle.self, from: data)
        } catch let err as HermesError {
            throw err
        } catch {
            Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
            throw error
        }
    }

    func runStatus(base: String, token: String, runID: String) async throws -> RunStatus {
        guard let url = Self.endpointURL(base: base, path: "/v1/runs/\(runID)") else { throw HermesError.badURL }
        var request = self.request(url: url, token: token)
        request.timeoutInterval = 30
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HermesError.transport("服务器没有响应") }
        guard (200...299).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode, message: Self.errorMessage(data))
        }
        return try decode(RunStatus.self, from: data)
    }

    /// Best effort: the local UI clears the turn either way.
    func stopRun(base: String, token: String, runID: String) async {
        guard let url = Self.endpointURL(base: base, path: "/v1/runs/\(runID)/stop") else { return }
        var request = self.request(url: url, token: token, method: "POST")
        request.timeoutInterval = 15
        _ = try? await session.data(for: request)
    }

    /// Answers a pending approval of a run. A 409 means it was already answered or
    /// timed out on the server (`approval_not_pending`), so the caller clears the card.
    /// Servers backed by the session-authority store also require `execution_generation`;
    /// when the prompt did not carry one, fetch it from the run status first.
    func runApproval(base: String, token: String, runID: String,
                     choice: String, requestID: String?,
                     executionGeneration: Int? = nil) async throws {
        guard let url = Self.endpointURL(base: base, path: "/v1/runs/\(runID)/approval") else {
            throw HermesError.badURL
        }
        var generation = executionGeneration
        if generation == nil {
            generation = try? await runStatus(base: base, token: token, runID: runID).executionGeneration
        }
        var payload: [String: Any] = ["choice": choice]
        if let requestID, !requestID.isEmpty { payload["request_id"] = requestID }
        if let generation { payload["execution_generation"] = generation }
        let body = try JSONSerialization.data(withJSONObject: payload)
        var request = self.request(url: url, token: token, method: "POST", body: body)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HermesError.transport("服务器没有响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode, message: Self.errorMessage(data))
        }
    }

    /// Injects guidance into a running agent. 409 means the run no longer accepts
    /// steer input (finished, stopped, or not steerable).
    func runSteer(base: String, token: String, runID: String, input: String) async throws {
        guard let url = Self.endpointURL(base: base, path: "/v1/runs/\(runID)/steer") else {
            throw HermesError.badURL
        }
        let body = try JSONSerialization.data(withJSONObject: ["input": input])
        var request = self.request(url: url, token: token, method: "POST", body: body)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw HermesError.transport("服务器没有响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw HermesError.server(status: http.statusCode, message: Self.errorMessage(data))
        }
    }

    /// The request a background download task uses to follow a run to completion.
    func runWatchRequest(base: String, token: String, runID: String) -> URLRequest? {
        guard let url = Self.endpointURL(base: base, path: "/v1/runs/\(runID)/events") else { return nil }
        var request = self.request(url: url, token: token)
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 3600
        return request
    }

    func runEvents(base: String, token: String, runID: String) -> AsyncThrowingStream<RunFrame, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = Self.endpointURL(base: base, path: "/v1/runs/\(runID)/events") else {
                        throw HermesError.badURL
                    }
                    var request = self.request(url: url, token: token)
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.timeoutInterval = 3600
                    let (bytes, response) = try await self.session.bytes(for: request)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        var text = ""
                        for try await line in bytes.lines {
                            text += line
                            if text.count > 300 { break }
                        }
                        throw HermesError.server(status: http.statusCode, message: String(text.prefix(300)))
                    }
                    let clock = ActivityClock()
                    let reader = Task {
                        var parser = RunEventParser()
                        for try await line in bytes.lines {
                            // Keepalive comments count too: they prove the link is alive
                            // even while a tool call is silent for minutes.
                            clock.touch()
                            for frame in parser.feed(line + "\n") {
                                continuation.yield(frame)
                            }
                        }
                        for frame in parser.flush() { continuation.yield(frame) }
                    }
                    let watchdog = Task {
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds: 5_000_000_000)
                            if clock.idle > 90 {
                                reader.cancel()
                                continuation.finish(throwing: HermesError.transport("事件流超时"))
                                return
                            }
                        }
                    }
                    defer { watchdog.cancel() }
                    do {
                        try await reader.value
                    } catch is CancellationError {
                        return
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch let error as HermesError {
                    continuation.finish(throwing: error)
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: HermesError.transport(Self.describe(error)))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Session API (`/api/sessions`)

    /// Whether the gateway exposes server-side sessions that this client can list,
    /// read, fork and continue. Older gateways simply answer no.
    func supportsSessions(base: String, token: String) async -> Bool {
        guard let url = Self.endpointURL(base: base, path: "/v1/capabilities") else { return false }
        do {
            let (data, response) = try await session.data(for: request(url: url, token: token))
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = object["features"] as? [String: Any],
                  (features["session_resources"] as? Bool) == true
            else { return false }
            return true
        } catch {
            return false
        }
    }

    private func sessionSend(_ request: URLRequest) async throws -> Data {
        var request = request
        if request.timeoutInterval <= 0 { request.timeoutInterval = 20 }
        let start = Date()
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
                throw HermesError.transport("服务器没有响应")
            }
            guard (200...299).contains(http.statusCode) else {
                Diagnostics.shared.record(.http, status: http.statusCode, duration: Date().timeIntervalSince(start))
                throw HermesError.server(status: http.statusCode, message: Self.errorMessage(data))
            }
            return data
        } catch let err as HermesError {
            throw err
        } catch {
            Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
            throw error
        }
    }

    private static func sessionPath(_ sessionID: String) -> String {
        let escaped = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        return "/api/sessions/\(escaped)"
    }

    func listServerSessions(base: String, token: String, limit: Int = 40, offset: Int = 0, query: String? = nil) async throws -> ServerSessionsPage {
        var path = "/api/sessions?limit=\(limit)&offset=\(offset)"
        if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            let escaped = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
            path += "&q=\(escaped)"
        }
        guard let url = Self.endpointURL(base: base, path: path) else {
            throw HermesError.badURL
        }
        let data = try await sessionSend(request(url: url, token: token))
        return try decode(ServerSessionsPage.self, from: data)
    }

    func serverSessionMessages(base: String, token: String, sessionID: String, limit: Int = 500) async throws -> [ServerMessage] {
        guard let url = Self.endpointURL(base: base, path: Self.sessionPath(sessionID) + "/messages?limit=\(limit)") else {
            throw HermesError.badURL
        }
        let data = try await sessionSend(request(url: url, token: token))
        struct Page: Decodable { var data: [ServerMessage] }
        return try decode(Page.self, from: data).data
    }

    private struct SessionEnvelope: Decodable {
        var session: ServerSession
    }

    func forkServerSession(base: String, token: String, sessionID: String, messageIndex: Int? = nil) async throws -> ServerSession {
        guard let url = Self.endpointURL(base: base, path: Self.sessionPath(sessionID) + "/fork") else {
            throw HermesError.badURL
        }
        var payload: [String: Any] = [:]
        if let messageIndex { payload["message_index"] = messageIndex }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await sessionSend(request(url: url, token: token, method: "POST", body: body))
        return try decode(SessionEnvelope.self, from: data).session
    }

    func updateServerSession(base: String, token: String, sessionID: String,
                             title: String? = nil, archived: Bool? = nil, pinned: Bool? = nil) async throws -> ServerSession {
        guard let url = Self.endpointURL(base: base, path: Self.sessionPath(sessionID)) else {
            throw HermesError.badURL
        }
        var payload: [String: Any] = [:]
        if let title { payload["title"] = title }
        if let archived { payload["archived"] = archived }
        if let pinned { payload["pinned"] = pinned }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await sessionSend(request(url: url, token: token, method: "PATCH", body: body))
        return try decode(SessionEnvelope.self, from: data).session
    }

    /// C-05: Locks a server session to a specific model (`POST /api/sessions/{id}/model`).
    func lockServerSessionModel(base: String, token: String, sessionID: String,
                                model: String, provider: String? = nil) async throws -> ServerSession? {
        guard let url = Self.endpointURL(base: base, path: Self.sessionPath(sessionID) + "/model") else {
            throw HermesError.badURL
        }
        var payload: [String: Any] = ["model": model]
        if let provider, !provider.isEmpty { payload["provider"] = provider }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await sessionSend(request(url: url, token: token, method: "POST", body: body))
        return try? decode(SessionEnvelope.self, from: data).session
    }

    func deleteServerSession(base: String, token: String, sessionID: String) async throws {
        guard let url = Self.endpointURL(base: base, path: Self.sessionPath(sessionID)) else {
            throw HermesError.badURL
        }
        _ = try await sessionSend(request(url: url, token: token, method: "DELETE"))
    }

    // MARK: - Capabilities (`/v1/skills`, `/v1/toolsets`)

    /// Skills the gateway has installed. Read-only browsing from the phone.
    func listSkills(base: String, token: String) async throws -> [SkillInfo] {
        guard let url = Self.endpointURL(base: base, path: "/v1/skills") else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        struct Page: Decodable { var data: [SkillInfo] }
        return try decode(Page.self, from: data).data
    }

    /// Toolsets and their tool names as configured on the server.
    func listToolsets(base: String, token: String) async throws -> [ToolsetInfo] {
        guard let url = Self.endpointURL(base: base, path: "/v1/toolsets") else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        struct Page: Decodable { var data: [ToolsetInfo] }
        return try decode(Page.self, from: data).data
    }

    func setSkillEnabled(base: String, token: String, name: String, enabled: Bool) async throws -> CapabilityMutationResponse {
        let escaped = Self.pathSegmentEscape(name)
        guard let url = Self.endpointURL(base: base, path: "/v1/skills/\(escaped)") else { throw HermesError.badURL }
        let body = try JSONSerialization.data(withJSONObject: ["enabled": enabled])
        let data = try await sessionSend(request(url: url, token: token, method: "PATCH", body: body))
        return try decode(CapabilityMutationResponse.self, from: data)
    }

    func setToolsetEnabled(base: String, token: String, name: String, enabled: Bool) async throws -> CapabilityMutationResponse {
        let escaped = Self.pathSegmentEscape(name)
        guard let url = Self.endpointURL(base: base, path: "/v1/toolsets/\(escaped)") else { throw HermesError.badURL }
        let body = try JSONSerialization.data(withJSONObject: ["enabled": enabled])
        let data = try await sessionSend(request(url: url, token: token, method: "PUT", body: body))
        return try decode(CapabilityMutationResponse.self, from: data)
    }

    // MARK: - Routines (`/api/jobs`)

    private struct JobsPage: Decodable { var jobs: [CronJob] }
    private struct JobEnvelope: Decodable { var job: CronJob }

    func listJobs(base: String, token: String, includeDisabled: Bool = true) async throws -> [CronJob] {
        let flag = includeDisabled ? "true" : "false"
        guard let url = Self.endpointURL(base: base, path: "/api/jobs?include_disabled=\(flag)") else {
            throw HermesError.badURL
        }
        let data = try await sessionSend(request(url: url, token: token))
        return try decode(JobsPage.self, from: data).jobs
    }

    func createJob(base: String, token: String, name: String, schedule: String,
                   prompt: String, deliver: String,
                   skills: [String] = [],
                   repeatTimes: Int? = nil,
                   timezone: String = "Asia/Shanghai",
                   endAt: String? = nil) async throws -> CronJob {
        guard let url = Self.endpointURL(base: base, path: "/api/jobs") else { throw HermesError.badURL }
        var payload: [String: Any] = [
            "name": name,
            "schedule": schedule,
            "prompt": prompt,
            "deliver": deliver,
            "timezone": timezone.isEmpty ? "Asia/Shanghai" : timezone
        ]
        if !skills.isEmpty {
            payload["skills"] = skills
        }
        if let repeatTimes, repeatTimes > 0 {
            payload["repeat"] = repeatTimes
        }
        if let endAt, !endAt.isEmpty {
            payload["end_at"] = endAt
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let data = try await sessionSend(request(url: url, token: token, method: "POST", body: body))
        return try decode(JobEnvelope.self, from: data).job
    }

    func updateJob(base: String, token: String, jobID: String,
                   fields: [String: Any]) async throws -> CronJob {
        guard let url = Self.endpointURL(base: base, path: "/api/jobs/\(Self.pathEscape(jobID))") else {
            throw HermesError.badURL
        }
        let body = try JSONSerialization.data(withJSONObject: fields)
        let data = try await sessionSend(request(url: url, token: token, method: "PATCH", body: body))
        return try decode(JobEnvelope.self, from: data).job
    }

    /// Best-effort: the caller refreshes the list either way.
    func deleteJob(base: String, token: String, jobID: String) async throws {
        guard let url = Self.endpointURL(base: base, path: "/api/jobs/\(Self.pathEscape(jobID))") else {
            throw HermesError.badURL
        }
        _ = try await sessionSend(request(url: url, token: token, method: "DELETE"))
    }

    /// Pause/resume/run share the same POST-without-body shape; each answers
    /// with the updated job, which the caller merges into its list.
    func jobAction(base: String, token: String, jobID: String, action: String) async throws -> CronJob {
        let path = "/api/jobs/\(Self.pathEscape(jobID))/\(action)"
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token, method: "POST"))
        return try decode(JobEnvelope.self, from: data).job
    }

    private struct JobRunEnvelope: Decodable { var run: CronRun }

    func listJobRuns(base: String, token: String, jobID: String, limit: Int = 20, before: String? = nil) async throws -> JobRunsPage {
        var path = "/api/jobs/\(Self.pathSegmentEscape(jobID))/runs?limit=\(limit)"
        if let before, !before.isEmpty {
            let escapedBefore = Self.queryValueEscape(before)
            path += "&before=\(escapedBefore)"
        }
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        return try decode(JobRunsPage.self, from: data)
    }

    func getJobRun(base: String, token: String, jobID: String, runID: String) async throws -> CronRun {
        let path = "/api/jobs/\(Self.pathSegmentEscape(jobID))/runs/\(Self.pathSegmentEscape(runID))"
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        return try decode(JobRunEnvelope.self, from: data).run
    }

    /// Strict single path-segment percent encoding: escapes `/`, `:`, `?`, `#`,
    /// `%`, spaces and non-ASCII characters so skill/toolset names like
    /// `owner:name/sub` never break URL routing.
    static func pathSegmentEscape(_ value: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/:?#%")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func queryValueEscape(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func pathEscape(_ value: String) -> String {
        pathSegmentEscape(value)
    }


    // MARK: - 1.26 Endpoints (Agents / MCP Servers / Memory)

    private struct AgentsEnvelope: Decodable {
        var data: [AgentInfo]?
        var agents: [AgentInfo]?
    }

    private struct MCPServersEnvelope: Decodable {
        var data: [MCPServerInfo]?
        var servers: [MCPServerInfo]?
    }

    private struct MemoryEnvelope: Decodable {
        var files: [MemoryFile]?
    }

    func fetchAgents(base: String, token: String, path: String = "/v1/agents") async throws -> [AgentInfo] {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        let envelope = try decode(AgentsEnvelope.self, from: data)
        return envelope.data ?? envelope.agents ?? []
    }

    func fetchMCPServers(base: String, token: String, path: String = "/v1/mcp/servers") async throws -> [MCPServerInfo] {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        let envelope = try decode(MCPServersEnvelope.self, from: data)
        return envelope.data ?? envelope.servers ?? []
    }

    func fetchMemory(base: String, token: String, path: String = "/v1/memory") async throws -> [MemoryFile] {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let data = try await sessionSend(request(url: url, token: token))
        let envelope = try decode(MemoryEnvelope.self, from: data)
        return envelope.files ?? []
    }

    /// Encodes a single-operation `POST /v1/memory` body (`add` / `patch` / `remove`).
    static func encodeMemoryWriteBody(target: MemoryTarget,
                                      action: MemoryWriteAction,
                                      content: String? = nil,
                                      oldText: String? = nil) throws -> Data {
        var payload: [String: Any] = [
            "target": target.rawValue,
            "action": action.rawValue
        ]
        if let content {
            payload["content"] = content
        }
        if let oldText {
            payload["old_text"] = oldText
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// Parses `POST /v1/memory` responses:
    /// - 200 `{"ok":true,"result":{...}}`
    /// - 400 business error `{"ok":false,"result":{"success":false,"error":"..."}}`
    /// - 400 standard envelope `{"error":{"message":"...","type":"..."}}`
    /// - 401 unauthorized
    static func decodeMemoryWriteResponse(status: Int, data: Data) -> Result<MemoryWriteOutcome, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let ok = obj["ok"] as? Bool {
                let resultObj = obj["result"] as? [String: Any]
                let resultSuccess = (resultObj?["success"] as? Bool) ?? ok
                let resultError = (resultObj?["error"] as? String) ?? (obj["error"] as? String)
                if (200...299).contains(status) && ok && resultSuccess {
                    return .success(MemoryWriteOutcome(ok: true, message: resultObj?["message"] as? String))
                }
                let msg = (resultError?.isEmpty == false ? resultError : nil) ?? errorMessage(data)
                return .failure(.server(status: status, message: msg))
            }
            if let errDict = obj["error"] as? [String: Any],
               let msg = errDict["message"] as? String, !msg.isEmpty {
                return .failure(.server(status: status, message: msg))
            }
        }
        if (200...299).contains(status) {
            return .success(MemoryWriteOutcome(ok: true, message: nil))
        }
        return .failure(.server(status: status, message: errorMessage(data)))
    }

    func writeMemory(base: String,
                     token: String,
                     path: String = "/v1/memory",
                     target: MemoryTarget,
                     action: MemoryWriteAction,
                     content: String? = nil,
                     oldText: String? = nil) async throws -> MemoryWriteOutcome {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        var req = request(url: url, token: token, method: "POST")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try Self.encodeMemoryWriteBody(target: target, action: action, content: content, oldText: oldText)

        let start = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
            throw HermesError.transport(Self.describe(error))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        Diagnostics.shared.record(.http, status: status, duration: Date().timeIntervalSince(start))
        switch Self.decodeMemoryWriteResponse(status: status, data: data) {
        case let .success(outcome):
            return outcome
        case let .failure(error):
            throw error
        }
    }

    // MARK: - 1.27 Endpoints (Agents CRUD / MCP Servers CRUD + N-31 Diagnostics)

    /// Sends a JSON request and records `.http` / `.transport` diagnostics without logging bodies or secrets (N-31).
    private func sendJSONRequest(url: URL,
                                 token: String,
                                 method: String,
                                 body: Data? = nil) async throws -> (Int, Data) {
        var req = request(url: url, token: token, method: method)
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let start = Date()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            Diagnostics.shared.record(.transport, duration: Date().timeIntervalSince(start))
            throw HermesError.transport(Self.describe(error))
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        Diagnostics.shared.record(.http, status: status, duration: Date().timeIntervalSince(start))
        return (status, data)
    }

    // MARK: Agents CRUD (N-13 / N-14)

    static func encodeAgentCreateBody(_ req: AgentCreateRequest) throws -> Data {
        var payload: [String: Any] = [
            "name": req.name.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        if let dn = req.displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !dn.isEmpty {
            payload["display_name"] = dn
        }
        if let desc = req.description?.trimmingCharacters(in: .whitespacesAndNewlines), !desc.isEmpty {
            payload["description"] = desc
        }
        if let clone = req.cloneFrom?.trimmingCharacters(in: .whitespacesAndNewlines), !clone.isEmpty {
            payload["clone_from"] = clone
        }
        if req.noSkills {
            payload["no_skills"] = true
        }
        if let provider = req.provider?.trimmingCharacters(in: .whitespacesAndNewlines), !provider.isEmpty {
            payload["provider"] = provider
        }
        if let model = req.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            payload["model"] = model
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    static func encodeAgentUpdateBody(_ req: AgentUpdateRequest) throws -> Data {
        var payload: [String: Any] = [:]
        if let dn = req.displayName {
            payload["display_name"] = dn.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let desc = req.description {
            payload["description"] = desc.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let provider = req.provider?.trimmingCharacters(in: .whitespacesAndNewlines), !provider.isEmpty {
            payload["provider"] = provider
        }
        if let model = req.model?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            payload["model"] = model
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    private struct AgentMutationEnvelope: Decodable {
        var ok: Bool?
        var agent: AgentInfo?
    }

    static func decodeAgentMutationResponse(status: Int, data: Data) -> Result<AgentInfo, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        if (200...299).contains(status) {
            if let env = try? JSONDecoder().decode(AgentMutationEnvelope.self, from: data),
               let agent = env.agent {
                return .success(agent)
            }
            if let agent = try? JSONDecoder().decode(AgentInfo.self, from: data) {
                return .success(agent)
            }
            return .failure(.decode("无法解析网关返回的智能体信息"))
        }
        return .failure(.server(status: status, message: errorMessage(data)))
    }

    static func decodeAgentDeleteResponse(status: Int,
                                          data: Data,
                                          fallbackName: String) -> Result<AgentDeleteOutcome, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        if (200...299).contains(status) {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let ok = (obj["ok"] as? Bool) ?? true
                let name = (obj["name"] as? String) ?? fallbackName
                let pending = (obj["settlement_pending"] as? Bool) ?? false
                let retryCmd = obj["retry_command"] as? String
                return .success(AgentDeleteOutcome(ok: ok, name: name, settlementPending: pending, retryCommand: retryCmd))
            }
            return .success(AgentDeleteOutcome(ok: true, name: fallbackName))
        }
        return .failure(.server(status: status, message: errorMessage(data)))
    }

    func createAgent(base: String,
                     token: String,
                     path: String = "/v1/agents",
                     request payload: AgentCreateRequest) async throws -> AgentInfo {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let body = try Self.encodeAgentCreateBody(payload)
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "POST", body: body)
        switch Self.decodeAgentMutationResponse(status: status, data: data) {
        case let .success(agent): return agent
        case let .failure(error): throw error
        }
    }

    func updateAgent(base: String,
                     token: String,
                     path: String,
                     request payload: AgentUpdateRequest) async throws -> AgentInfo {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let body = try Self.encodeAgentUpdateBody(payload)
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "PATCH", body: body)
        switch Self.decodeAgentMutationResponse(status: status, data: data) {
        case let .success(agent): return agent
        case let .failure(error): throw error
        }
    }

    func deleteAgent(base: String,
                     token: String,
                     path: String,
                     name: String) async throws -> AgentDeleteOutcome {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "DELETE", body: nil)
        switch Self.decodeAgentDeleteResponse(status: status, data: data, fallbackName: name) {
        case let .success(outcome): return outcome
        case let .failure(error): throw error
        }
    }

    // MARK: MCP Servers CRUD (N-15 / N-16)

    /// Parses multi-line `KEY=VALUE` (`env`) or `Name: value` (`headers`) input.
    /// Never echoes secret values in error messages.
    static func parseMCPKeyValueLines(_ raw: String, separator: Character) -> Result<[String: String], HermesError> {
        var result: [String: String] = [:]
        let lines = raw.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let sepIdx = trimmed.firstIndex(of: separator) else {
                let hint = separator == "=" ? "KEY=VALUE" : "Name: value"
                return .failure(.server(status: 400, message: "第 \(idx + 1) 行格式错误，请使用 \(hint)"))
            }
            let key = String(trimmed[..<sepIdx]).trimmingCharacters(in: .whitespaces)
            let value = String(trimmed[trimmed.index(after: sepIdx)...]).trimmingCharacters(in: .whitespaces)
            if key.isEmpty {
                let hint = separator == "=" ? "环境变量名" : "请求头名"
                return .failure(.server(status: 400, message: "第 \(idx + 1) 行缺少\(hint)"))
            }
            result[key] = value
        }
        return .success(result)
    }

    static func parseMCPStringList(_ raw: String) -> [String] {
        raw.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func encodeMCPServerCreateBody(_ req: MCPServerCreateRequest) throws -> Data {
        var payload: [String: Any] = [
            "name": req.name.trimmingCharacters(in: .whitespacesAndNewlines),
            "transport": req.transport.trimmingCharacters(in: .whitespacesAndNewlines),
            "enabled": req.enabled
        ]
        if let url = req.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            payload["url"] = url
        }
        if let command = req.command?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty {
            payload["command"] = command
        }
        if !req.args.isEmpty {
            payload["args"] = req.args
        }
        if let env = req.env, !env.isEmpty {
            payload["env"] = env
        }
        if let headers = req.headers, !headers.isEmpty {
            payload["headers"] = headers
        }
        if !req.toolsInclude.isEmpty {
            payload["tools_include"] = req.toolsInclude
        }
        if !req.toolsExclude.isEmpty {
            payload["tools_exclude"] = req.toolsExclude
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    /// Encodes `PATCH /v1/mcp/servers/{server_name}`.
    /// - Toggle-only calls pass only `enabled`, producing `{"enabled": bool}`.
    /// - `env == nil` / `headers == nil` are omitted so existing gateway values are preserved.
    /// - `env == [:]` / `headers == [:]` are encoded as `{}` to clear existing values.
    static func encodeMCPServerUpdateBody(_ req: MCPServerUpdateRequest) throws -> Data {
        var payload: [String: Any] = [:]
        if let transport = req.transport?.trimmingCharacters(in: .whitespacesAndNewlines), !transport.isEmpty {
            payload["transport"] = transport
        }
        if let url = req.url {
            payload["url"] = url.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let command = req.command {
            payload["command"] = command.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let args = req.args {
            payload["args"] = args
        }
        if let env = req.env {
            payload["env"] = env
        }
        if let headers = req.headers {
            payload["headers"] = headers
        }
        if let enabled = req.enabled {
            payload["enabled"] = enabled
        }
        if let toolsInclude = req.toolsInclude {
            payload["tools_include"] = toolsInclude
        }
        if let toolsExclude = req.toolsExclude {
            payload["tools_exclude"] = toolsExclude
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    private struct MCPServerMutationEnvelope: Decodable {
        var ok: Bool?
        var server: MCPServerInfo?
    }

    static func decodeMCPServerMutationResponse(status: Int, data: Data) -> Result<MCPServerInfo, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        if (200...299).contains(status) {
            if let env = try? JSONDecoder().decode(MCPServerMutationEnvelope.self, from: data),
               let server = env.server {
                return .success(server)
            }
            if let server = try? JSONDecoder().decode(MCPServerInfo.self, from: data) {
                return .success(server)
            }
            return .failure(.decode("无法解析网关返回的 MCP 服务器信息"))
        }
        return .failure(.server(status: status, message: errorMessage(data)))
    }

    static func decodeMCPServerDeleteResponse(status: Int,
                                              data: Data,
                                              fallbackName: String) -> Result<MCPServerDeleteOutcome, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        if (200...299).contains(status) {
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let ok = (obj["ok"] as? Bool) ?? true
                let name = (obj["name"] as? String) ?? fallbackName
                return .success(MCPServerDeleteOutcome(ok: ok, name: name))
            }
            return .success(MCPServerDeleteOutcome(ok: true, name: fallbackName))
        }
        return .failure(.server(status: status, message: errorMessage(data)))
    }

    func createMCPServer(base: String,
                         token: String,
                         path: String = "/v1/mcp/servers",
                         request payload: MCPServerCreateRequest) async throws -> MCPServerInfo {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let body = try Self.encodeMCPServerCreateBody(payload)
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "POST", body: body)
        switch Self.decodeMCPServerMutationResponse(status: status, data: data) {
        case let .success(server): return server
        case let .failure(error): throw error
        }
    }

    func updateMCPServer(base: String,
                         token: String,
                         path: String,
                         request payload: MCPServerUpdateRequest) async throws -> MCPServerInfo {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let body = try Self.encodeMCPServerUpdateBody(payload)
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "PATCH", body: body)
        switch Self.decodeMCPServerMutationResponse(status: status, data: data) {
        case let .success(server): return server
        case let .failure(error): throw error
        }
    }

    func deleteMCPServer(base: String,
                         token: String,
                         path: String,
                         name: String) async throws -> MCPServerDeleteOutcome {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "DELETE", body: nil)
        switch Self.decodeMCPServerDeleteResponse(status: status, data: data, fallbackName: name) {
        case let .success(outcome): return outcome
        case let .failure(error): throw error
        }
    }

    // MARK: - 1.28 Endpoints (Skill Detail/Config & MCP Probe — C-04 / C-05)

    private static func parseSkillConfigMap(_ raw: [String: Any]?) -> [String: SkillConfigEntry] {
        guard let raw else { return [:] }
        var out: [String: SkillConfigEntry] = [:]
        for (key, value) in raw {
            guard let dict = value as? [String: Any] else { continue }
            let isSecret = (dict["is_secret"] as? Bool) == true
            let isDefault = (dict["is_default"] as? Bool) == true
            let hasValue = (dict["has_value"] as? Bool) == true
            let parsedVal: SkillConfigValue = isSecret ? .null : SkillConfigValue.fromAny(dict["value"])
            out[key] = SkillConfigEntry(value: parsedVal, isDefault: isDefault, isSecret: isSecret, hasValue: hasValue)
        }
        return out
    }

    static func decodeSkillDetailResponse(status: Int, data: Data) -> Result<SkillDetail, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        guard (200...299).contains(status) else {
            return .failure(.server(status: status, message: errorMessage(data)))
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.decode("无法解析技能详情响应"))
        }
        let obj = (root["skill"] as? [String: Any]) ?? root
        guard let name = obj["name"] as? String else {
            return .failure(.decode("技能详情缺少名称"))
        }
        var vars: [SkillConfigVar] = []
        if let rawVars = obj["config_vars"] as? [[String: Any]] {
            for item in rawVars {
                guard let key = item["key"] as? String, !key.isEmpty else { continue }
                let defaultVal: SkillConfigValue? = item.keys.contains("default") && !(item["default"] is NSNull)
                    ? SkillConfigValue.fromAny(item["default"])
                    : nil
                vars.append(SkillConfigVar(
                    key: key,
                    description: item["description"] as? String,
                    defaultValue: defaultVal,
                    prompt: item["prompt"] as? String
                ))
            }
        }
        let detail = SkillDetail(
            name: name,
            description: (obj["description"] as? String) ?? "",
            enabled: (obj["enabled"] as? Bool) ?? true,
            essential: (obj["essential"] as? Bool) ?? false,
            source: obj["source"] as? String,
            enabledSource: obj["enabled_source"] as? String,
            configVars: vars,
            config: parseSkillConfigMap(obj["config"] as? [String: Any])
        )
        return .success(detail)
    }

    static func encodeSkillConfigUpdateBody(enabled: Bool? = nil,
                                            config: [String: SkillConfigValue]? = nil) throws -> Data {
        var payload: [String: Any] = [:]
        if let enabled {
            payload["enabled"] = enabled
        }
        if let config {
            var encodedConfig: [String: Any] = [:]
            for (k, v) in config {
                encodedConfig[k] = v.jsonObject
            }
            payload["config"] = encodedConfig
        }
        return try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    }

    func fetchSkillDetail(base: String, token: String, path: String) async throws -> SkillDetail {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "GET", body: nil)
        switch Self.decodeSkillDetailResponse(status: status, data: data) {
        case let .success(detail): return detail
        case let .failure(error): throw error
        }
    }

    func updateSkillConfig(base: String,
                           token: String,
                           path: String,
                           enabled: Bool? = nil,
                           config: [String: SkillConfigValue]? = nil) async throws -> [String: SkillConfigEntry] {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let body = try Self.encodeSkillConfigUpdateBody(enabled: enabled, config: config)
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "PATCH", body: body)
        if status == 401 {
            throw HermesError.server(status: 401, message: "访问密钥无效或未鉴权")
        }
        guard (200...299).contains(status) else {
            throw HermesError.server(status: status, message: Self.errorMessage(data))
        }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return Self.parseSkillConfigMap(obj["config"] as? [String: Any])
        }
        return [:]
    }

    static func decodeMCPProbeResponse(status: Int,
                                       data: Data,
                                       fallbackName: String) -> Result<MCPProbeResult, HermesError> {
        if status == 401 {
            return .failure(.server(status: 401, message: "访问密钥无效或未鉴权"))
        }
        guard (200...299).contains(status) else {
            return .failure(.server(status: status, message: errorMessage(data)))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.decode("无法解析 MCP 探测结果"))
        }
        var tools: [MCPProbeTool] = []
        if let rawTools = obj["tools"] as? [[String: Any]] {
            for item in rawTools {
                guard let toolName = item["name"] as? String, !toolName.isEmpty else { continue }
                tools.append(MCPProbeTool(name: toolName, description: item["description"] as? String))
            }
        }
        let errObj = obj["error"] as? [String: Any]
        let result = MCPProbeResult(
            ok: (obj["ok"] as? Bool) ?? true,
            name: (obj["name"] as? String) ?? fallbackName,
            transport: (obj["transport"] as? String) ?? "unknown",
            enabled: (obj["enabled"] as? Bool) ?? true,
            reachable: (obj["reachable"] as? Bool) == true,
            latencyMs: (obj["latency_ms"] as? NSNumber)?.intValue ?? 0,
            toolCount: (obj["tool_count"] as? NSNumber)?.intValue ?? tools.count,
            tools: tools,
            errorMessage: (errObj?["message"] as? String) ?? (obj["error"] as? String),
            errorType: errObj?["type"] as? String
        )
        return .success(result)
    }

    func probeMCPServer(base: String,
                        token: String,
                        path: String,
                        name: String,
                        timeoutMs: Int = 5000) async throws -> MCPProbeResult {
        guard let url = Self.endpointURL(base: base, path: path) else { throw HermesError.badURL }
        let clamped = max(1000, min(15000, timeoutMs))
        let body = try JSONSerialization.data(withJSONObject: ["timeout_ms": clamped], options: [.sortedKeys])
        let (status, data) = try await sendJSONRequest(url: url, token: token, method: "POST", body: body)
        switch Self.decodeMCPProbeResponse(status: status, data: data, fallbackName: name) {
        case let .success(res): return res
        case let .failure(error): throw error
        }
    }

    static func errorMessage(_ data: Data) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = object["error"] as? String { return message }
            if let message = object["message"] as? String { return message }
        }
        return String(decoding: data.prefix(300), as: UTF8.self)
    }
}
