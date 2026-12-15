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

    enum CodingKeys: String, CodingKey {
        case id, source, model, title, preview, archived
        case lastActive = "last_active"
        case startedAt = "started_at"
        case messageCount = "message_count"
        case parentSessionID = "parent_session_id"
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
    }

    init(id: String, source: String? = nil, model: String? = nil, title: String? = nil,
         preview: String? = nil, lastActive: Double? = nil, startedAt: Double? = nil,
         messageCount: Int? = nil, archived: Bool? = nil, parentSessionID: String? = nil) {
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
