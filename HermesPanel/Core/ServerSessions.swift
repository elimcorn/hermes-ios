import Foundation

/// One row of `GET /api/sessions` — a Hermes session that lives on the server and
/// is shared with Telegram, CLI and the desktop app.
struct ServerSession: Identifiable, Codable, Hashable {
    var id: String
    var source: String?
    var model: String?
    var title: String?
    var preview: String?
    var lastActive: Double?
    var startedAt: Double?
    var messageCount: Int?
    var archived: Bool?
    var parentSessionID: String?
    var pinned: Bool? = nil
    var modelLocked: Bool? = nil
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
    var cacheReadTokens: Int? = nil
    var cacheWriteTokens: Int? = nil
    var reasoningTokens: Int? = nil
    var estimatedCostUSD: Double? = nil
    var apiCallCount: Int? = nil
    var matchSnippet: String? = nil

    private struct MatchPayload: Decodable {
        var snippet: String?
        var text: String?
    }

    enum CodingKeys: String, CodingKey {
        case id, source, model, title, preview, archived, pinned, match
        case lastActive = "last_active"
        case startedAt = "started_at"
        case messageCount = "message_count"
        case parentSessionID = "parent_session_id"
        case modelLocked = "model_locked"
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case cacheReadTokens = "cache_read_tokens"
        case cacheWriteTokens = "cache_write_tokens"
        case reasoningTokens = "reasoning_tokens"
        case estimatedCostUSD = "estimated_cost_usd"
        case apiCallCount = "api_call_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        source = try? c.decode(String.self, forKey: .source)
        model = try? c.decode(String.self, forKey: .model)
        title = try? c.decode(String.self, forKey: .title)
        preview = try? c.decode(String.self, forKey: .preview)
        lastActive = Self.flexibleDouble(c, .lastActive)
        startedAt = Self.flexibleDouble(c, .startedAt)
        messageCount = try? c.decode(Int.self, forKey: .messageCount)
        archived = try? c.decode(Bool.self, forKey: .archived)
        parentSessionID = try? c.decode(String.self, forKey: .parentSessionID)
        pinned = try? c.decode(Bool.self, forKey: .pinned)
        modelLocked = try? c.decode(Bool.self, forKey: .modelLocked)
        inputTokens = Self.flexibleInt(c, .inputTokens)
        outputTokens = Self.flexibleInt(c, .outputTokens)
        cacheReadTokens = Self.flexibleInt(c, .cacheReadTokens)
        cacheWriteTokens = Self.flexibleInt(c, .cacheWriteTokens)
        reasoningTokens = Self.flexibleInt(c, .reasoningTokens)
        estimatedCostUSD = Self.flexibleDouble(c, .estimatedCostUSD)
        apiCallCount = Self.flexibleInt(c, .apiCallCount)
        if let str = try? c.decode(String.self, forKey: .match) {
            matchSnippet = str
        } else if let obj = try? c.decode(MatchPayload.self, forKey: .match) {
            matchSnippet = obj.snippet ?? obj.text
        } else {
            matchSnippet = nil
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(preview, forKey: .preview)
        try c.encodeIfPresent(lastActive, forKey: .lastActive)
        try c.encodeIfPresent(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(messageCount, forKey: .messageCount)
        try c.encodeIfPresent(archived, forKey: .archived)
        try c.encodeIfPresent(parentSessionID, forKey: .parentSessionID)
        try c.encodeIfPresent(pinned, forKey: .pinned)
        try c.encodeIfPresent(modelLocked, forKey: .modelLocked)
        try c.encodeIfPresent(inputTokens, forKey: .inputTokens)
        try c.encodeIfPresent(outputTokens, forKey: .outputTokens)
        try c.encodeIfPresent(cacheReadTokens, forKey: .cacheReadTokens)
        try c.encodeIfPresent(cacheWriteTokens, forKey: .cacheWriteTokens)
        try c.encodeIfPresent(reasoningTokens, forKey: .reasoningTokens)
        try c.encodeIfPresent(estimatedCostUSD, forKey: .estimatedCostUSD)
        try c.encodeIfPresent(apiCallCount, forKey: .apiCallCount)
        try c.encodeIfPresent(matchSnippet, forKey: .match)
    }

    init(id: String, source: String? = nil, model: String? = nil, title: String? = nil,
         preview: String? = nil, lastActive: Double? = nil, startedAt: Double? = nil,
         messageCount: Int? = nil, archived: Bool? = nil, parentSessionID: String? = nil,
         pinned: Bool? = nil, modelLocked: Bool? = nil,
         inputTokens: Int? = nil, outputTokens: Int? = nil,
         cacheReadTokens: Int? = nil, cacheWriteTokens: Int? = nil,
         reasoningTokens: Int? = nil, estimatedCostUSD: Double? = nil,
         apiCallCount: Int? = nil, matchSnippet: String? = nil) {
        self.id = id
        self.source = source
        self.model = model
        self.title = title
        self.preview = preview
        self.lastActive = lastActive
        self.startedAt = startedAt
        self.messageCount = messageCount
        self.archived = archived
        self.parentSessionID = parentSessionID
        self.pinned = pinned
        self.modelLocked = modelLocked
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.reasoningTokens = reasoningTokens
        self.estimatedCostUSD = estimatedCostUSD
        self.apiCallCount = apiCallCount
        self.matchSnippet = matchSnippet
    }

    static func flexibleInt(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Int? {
        if let value = try? c.decode(Int.self, forKey: key) { return value }
        if let value = try? c.decode(Double.self, forKey: key) { return Int(value) }
        if let text = try? c.decode(String.self, forKey: key) { return Int(text) }
        return nil
    }

    static func flexibleDouble(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double? {
        if let value = try? c.decode(Double.self, forKey: key) { return value }
        if let text = try? c.decode(String.self, forKey: key) { return Double(text) }
        return nil
    }

    var displayTitle: String {
        let trimmed = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let hint = (preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return hint.isEmpty ? "未命名会话" : String(hint.prefix(24))
    }

    var updatedAt: Date {
        Date(timeIntervalSince1970: lastActive ?? startedAt ?? 0)
    }

    var sourceLabel: String {
        switch (source ?? "").lowercased() {
        case "telegram": return "Telegram"
        case "cli": return "CLI"
        case "api_server": return "API"
        case "discord": return "Discord"
        case "slack": return "Slack"
        case "": return "服务器"
        default: return source ?? "服务器"
        }
    }

    var timeText: String {
        let date = updatedAt
        guard date.timeIntervalSince1970 > 0 else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

struct ServerSessionsPage: Decodable {
    var data: [ServerSession]
    var hasMore: Bool?

    enum CodingKeys: String, CodingKey {
        case data
        case hasMore = "has_more"
    }
}

/// One row of `GET /api/sessions/{id}/messages`. Content may be a plain string or
/// an array of multimodal parts; both are flattened to text.
struct ServerMessage: Decodable {
    var id: String?
    var role: String
    var content: String?
    var imageURLs: [String] = []
    var timestamp: Double?
    var displayKind: String?
    var finishReason: String?

    private struct ImageURLObject: Decodable {
        var url: String?
    }

    private struct Part: Decodable {
        var type: String?
        var text: String?
        var imageURL: ImageURLObject?

        enum CodingKeys: String, CodingKey {
            case type, text
            case imageURL = "image_url"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try? c.decodeIfPresent(String.self, forKey: .type)
            text = try? c.decodeIfPresent(String.self, forKey: .text)
            if let obj = try? c.decodeIfPresent(ImageURLObject.self, forKey: .imageURL) {
                imageURL = obj
            } else if let raw = try? c.decodeIfPresent(String.self, forKey: .imageURL) {
                imageURL = ImageURLObject(url: raw)
            } else {
                imageURL = nil
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, role, content, timestamp
        case displayKind = "display_kind"
        case finishReason = "finish_reason"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = (try? c.decode(String.self, forKey: .role)) ?? ""
        if let text = try? c.decode(String.self, forKey: .content) {
            content = text
        } else if let parts = try? c.decode([Part].self, forKey: .content) {
            content = parts.compactMap { $0.text }.joined(separator: "\n")
            imageURLs = parts.compactMap { $0.imageURL?.url?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        } else {
            content = nil
        }
        if let text = try? c.decode(String.self, forKey: .id) {
            id = text
        } else if let number = try? c.decode(Int.self, forKey: .id) {
            id = String(number)
        } else {
            id = nil
        }
        if let value = try? c.decode(Double.self, forKey: .timestamp) {
            timestamp = value
        } else if let text = try? c.decode(String.self, forKey: .timestamp) {
            timestamp = Double(text)
        } else {
            timestamp = nil
        }
        displayKind = try? c.decode(String.self, forKey: .displayKind)
        finishReason = try? c.decode(String.self, forKey: .finishReason)
    }
}

/// Turns a server transcript into chat bubbles. Tool rows and empty assistant
/// rows (the ones that only carried tool calls) are dropped.
enum ServerTranscript {
    static func messages(from rows: [ServerMessage]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        result.reserveCapacity(rows.count)
        for row in rows {
            let role: ChatMessage.Role
            switch row.role {
            case "user": role = .user
            case "assistant": role = .assistant
            default: continue
            }
            let text = (row.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let attachments: [ChatAttachment] = row.imageURLs.enumerated().map { idx, urlString in
                var inlineData: Data?
                if urlString.hasPrefix("data:image/"),
                   let comma = urlString.firstIndex(of: ",") {
                    let b64 = String(urlString[urlString.index(after: comma)...])
                    inlineData = Data(base64Encoded: b64)
                }
                return ChatAttachment(name: "图片 \(idx + 1)",
                                      kind: .image,
                                      data: inlineData,
                                      textBody: nil,
                                      remoteURL: inlineData == nil ? urlString : nil)
            }
            guard !text.isEmpty || !attachments.isEmpty else { continue }
            let date = row.timestamp.map { Date(timeIntervalSince1970: $0) } ?? Date()
            let id = row.id.map { "m-\($0)" } ?? UUID().uuidString
            result.append(ChatMessage(id: id, role: role, text: text, date: date, attachments: attachments))
        }
        return result
    }
}
