import Foundation
import PDFKit

/// Price per million tokens as reported by `/api/model/options`.
/// Values are already display-ready strings (e.g. `"$1.20"`, `"free"`).
struct ModelPricing: Codable, Hashable {
    var input: String?
    var output: String?
    var cache: String?
    var free: Bool?

    enum CodingKeys: String, CodingKey {
        case input, output, cache, free
    }

    init(input: String? = nil, output: String? = nil, cache: String? = nil, free: Bool? = nil) {
        self.input = input
        self.output = output
        self.cache = cache
        self.free = free
    }

    /// Tolerates gateways that send numbers instead of pre-formatted strings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input = Self.string(c, .input)
        output = Self.string(c, .output)
        cache = Self.string(c, .cache)
        if let flag = try? c.decode(Bool.self, forKey: .free) {
            free = flag
        } else if let text = try? c.decode(String.self, forKey: .free) {
            let lower = text.lowercased()
            free = (lower == "true" || lower == "free") ? true : nil
        } else {
            free = nil
        }
    }

    private static func string(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> String? {
        if let text = try? c.decode(String.self, forKey: key) { return text }
        if let number = try? c.decode(Double.self, forKey: key) {
            let formatted = number == number.rounded() && abs(number) < 1e9
                ? String(Int(number))
                : String(number)
            return "$\(formatted)"
        }
        return nil
    }

    /// `输入 $1.20 · 输出 $4.80 · 缓存 $0.12`, or `免费`; nil when nothing usable.
    var summary: String? {
        if free == true { return "免费" }
        var parts: [String] = []
        for (label, value) in [("输入", input), ("输出", output), ("缓存", cache)] {
            guard let value else { continue }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed != "?", trimmed.lowercased() != "unknown" else { continue }
            parts.append(trimmed.lowercased() == "free" ? "\(label)免费" : "\(label) \(trimmed)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct ModelEntry: Identifiable, Codable, Hashable {
    var id: String
    var provider: String
    var model: String
    var displayName: String
    /// Custom endpoints talk to their own base URL; nil means "use the Hermes gateway".
    var baseURL: String?
    var keychainAccount: String?
    /// Context window reported by the gateway; nil falls back to the built-in table.
    var contextWindow: Int?
    /// Whether the gateway advertises reasoning support for this model.
    var reasoning: Bool? = nil
    /// Pricing reported by `/api/model/options`; nil when the gateway has none.
    var pricing: ModelPricing? = nil

    var isCustom: Bool { baseURL != nil }

    /// Third line in the model list: context window plus pricing when known.
    var specsText: String? {
        var parts: [String] = []
        if let pricing, let summary = pricing.summary { parts.append(summary) }
        guard !parts.isEmpty else { return nil }
        parts.insert("上下文 \(ContextLimits.kValue(ContextLimits.limit(for: self)))", at: 0)
        return parts.joined(separator: " · ")
    }

    /// The picker row format from the spec: `{provider} / {model name}`.
    var label: String { "\(provider) / \(displayName)" }

    /// What the settings list shows as the second line.
    var subtitle: String {
        isCustom ? "自定义 · \(model)" : "\(provider) · \(model)"
    }

    static func seeded(provider: String,
                       model: String,
                       displayName: String,
                       contextWindow: Int? = nil,
                       reasoning: Bool? = nil,
                       pricing: ModelPricing? = nil) -> ModelEntry {
        ModelEntry(id: "\(provider)|\(model)",
                   provider: provider,
                   model: model,
                   displayName: displayName,
                   baseURL: nil,
                   keychainAccount: nil,
                   contextWindow: contextWindow,
                   reasoning: reasoning,
                   pricing: pricing)
    }
}

struct ChatAttachment: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case image
        case file
    }

    var id: String = UUID().uuidString
    var name: String
    var kind: Kind
    var data: Data?
    var textBody: String?
    /// Explicit placeholder explanation for unsupported binary or empty files.
    var placeholderNote: String? = nil
    /// True when a large text file was truncated to `AttachmentPrep.maxTextChars`.
    var isTruncated: Bool? = nil
    /// Optional image URL from server session history (`http`/`https` or `data:`).
    var remoteURL: String? = nil
}

/// Classifies non-image files into UTF-8 text attachments (capped at 20,000 chars)
/// or explicit placeholder attachments (empty, oversized >5MB, or binary).
enum AttachmentPrep {
    static let maxTextChars = 20_000
    static let maxBinaryReadBytes = 5 * 1024 * 1024

    static func utf8Prefix(_ text: String, limit: Int) -> String {
        var bytes = Array(text.utf8.prefix(max(0, limit)))
        while !bytes.isEmpty {
            if let result = String(bytes: bytes, encoding: .utf8) { return result }
            bytes.removeLast()
        }
        return ""
    }

    static func classifyFile(name: String, data: Data, totalSize: Int? = nil) -> (attachment: ChatAttachment, warning: String?) {
        let size = totalSize ?? data.count
        if size == 0 || data.isEmpty {
            return (
                ChatAttachment(name: name, kind: .file, data: nil, textBody: nil, placeholderNote: "空文件"),
                "「\(name)」是空文件，将以占位说明发送"
            )
        }
        if size > maxBinaryReadBytes {
            return (
                ChatAttachment(name: name, kind: .file, data: nil, textBody: nil, placeholderNote: "不支持预览，仅保留文件名"),
                "「\(name)」超过 5MB，不支持预览，仅保留文件名"
            )
        }
        let ext = (name as NSString).pathExtension.lowercased()
        let decodedText: String?
        if ext == "pdf" {
            decodedText = PDFDocument(data: data)?.string
        } else {
            decodedText = !data.contains(0) ? String(data: data, encoding: .utf8) : nil
        }
        if let decoded = decodedText, !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if decoded.utf8.count > maxTextChars {
                let prefixText = utf8Prefix(decoded, limit: maxTextChars)
                return (
                    ChatAttachment(name: name, kind: .file, data: nil, textBody: prefixText, isTruncated: true),
                    "「\(name)」内容较长，仅发送前 20,000 UTF-8 字节"
                )
            }
            return (
                ChatAttachment(name: name, kind: .file, data: nil, textBody: decoded),
                nil
            )
        }
        return (
            ChatAttachment(name: name, kind: .file, data: nil, textBody: nil, placeholderNote: "不支持预览，仅保留文件名"),
            "「\(name)」不支持预览，将仅保留文件名发送"
        )
    }
}

struct ChatMessage: Identifiable, Codable, Hashable {
    enum Role: String, Codable {
        case user
        case assistant
    }

    var id: String = UUID().uuidString
    var role: Role
    var text: String
    var date: Date = Date()
    var attachments: [ChatAttachment] = []
    var failed: Bool = false
    /// Why the turn failed. Kept out of `text` so the next request never sees it.
    var failureReason: String?
    var servedModel: String?
    /// Gateway run id while this answer still lives on the server. Persisted so a
    /// relaunch can reattach instead of losing the turn.
    var runID: String?
    /// Tool steps of this turn, shown under the bubble. Nil on messages saved by
    /// older builds that never recorded them.
    var activity: [TurnActivity]?
    /// Pending authorization prompt of this turn, if the run is waiting for one.
    var approval: ApprovalRequest?
    /// Instructions injected into this turn while it was running, shown so the
    /// user can tell what was already sent. Never replayed as history.
    var steers: [String]?
    /// Model reasoning / chain-of-thought streamed via `reasoning.available`.
    /// Shown in a collapsible section; never replayed as history.
    var reasoning: String? = nil

    /// Non-optional view over `activity`.
    var steps: [TurnActivity] { activity ?? [] }
    var steersList: [String] { steers ?? [] }
}

/// One tool call observed on a run's event stream.
struct TurnActivity: Identifiable, Codable, Hashable {
    enum State: String, Codable {
        case running
        case done
        case failed
    }

    var id: String
    var tool: String
    /// One-line summary: the call preview while running, the result preview once done.
    var preview: String = ""
    var state: State = .running
    var duration: Double?
    var startedAt: Date?
    /// Optional serialized tool call arguments for expandable inspection.
    var arguments: String? = nil
    /// Optional full tool output/result text for expandable inspection.
    var output: String? = nil

    var summary: String {
        let source = preview.isEmpty ? (output ?? "") : preview
        let flat = source
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.isEmpty { return "" }
        return flat.count > 90 ? String(flat.prefix(90)) + "…" : flat
    }

    /// True when this step represents a delegated subagent / worker task.
    var isSubagent: Bool {
        let lower = tool.lowercased()
        return lower.contains("delegate")
            || lower.contains("subagent")
            || lower.contains("sub_agent")
            || lower.contains("spawn_agent")
    }

    /// Full expandable output text (prefers explicit `output`, falls back to full `preview`).
    var detailText: String? {
        let trimmedOut = output?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedOut.isEmpty { return trimmedOut }
        let trimmedPreview = preview.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedPreview.count > 90 || trimmedPreview.contains("\n") {
            return trimmedPreview
        }
        return nil
    }

    var hasExpandableDetail: Bool {
        let hasArgs = !(arguments?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasArgs || detailText != nil
    }

    var durationText: String? {
        // The gateway may send 0 for an unmeasured call; treat it as unknown
        // rather than showing a misleading "0ms".
        guard let duration, duration > 0 else { return nil }
        if duration < 1 { return "\(Int((duration * 1000).rounded()))ms" }
        if duration < 60 { return String(format: "%.1fs", duration) }
        return String(format: "%d:%02d", Int(duration) / 60, Int(duration) % 60)
    }
}

struct Conversation: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var title: String = "新对话"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var archived: Bool = false
    var modelID: String?
    var messages: [ChatMessage] = []
    var promptTokens: Int = 0
    var completionTokens: Int = 0
    /// Set once this conversation is bound to a server session (`/api/sessions`),
    /// so the same history is visible to Telegram, CLI and the desktop app.
    var serverSessionID: String? = nil
    /// True after the user renamed the conversation, so the first message no
    /// longer overwrites the chosen title.
    var titleLocked: Bool? = nil
    /// R-06: Pinned conversation flag and stable ordering (smaller = higher).
    var pinned: Bool? = nil
    var pinnedOrder: Int? = nil

    var isPinned: Bool { pinned == true }
    var usedTokens: Int { promptTokens + completionTokens }

    /// Two-character fallback used by older builds and accessibility labels.
    var badge: String { String(title.prefix(2)) }

    /// Gateway session key. It is scoped to the model as well as the conversation,
    /// so switching model starts a session the gateway cannot confuse with the
    /// previous model's state; switching back deterministically resumes the old one.
    func sessionKey(for modelID: String?) -> String {
        let base = "hermespanel-\(id)"
        guard let modelID, !modelID.isEmpty else { return base }
        return base + "-" + Self.sessionTag(modelID)
    }

    /// Readable ASCII prefix plus a full 32-bit FNV-1a hash in 8 hex digits.
    /// HTTP header values must stay ASCII, so anything else is dropped before use.
    static func sessionTag(_ modelID: String) -> String {
        let canon = modelID.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let short = canon.count > 16 ? String(canon.prefix(16)) : canon
        var hash: UInt32 = 2_166_136_261
        for byte in modelID.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        let suffix = String(format: "%08x", hash)
        return short.isEmpty ? suffix : short + "-" + suffix
    }
}

struct ModelHealth: Codable, Hashable {
    /// ok | limited | unauth | failed
    var state: String
    var until: Date?
    var label: String {
        switch state {
        case "limited": return "限流中"
        case "unauth": return "未接通"
        case "failed": return "上次失败"
        default: return "可用"
        }
    }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

enum ModelDisplay {
    private static let known: [String: String] = [
        "deepseekv41flash": "DeepSeek V4.1",
        "deepseekv41pro": "DeepSeek V4.1 Pro",
        "deepseekv41": "DeepSeek V4.1",
        "deepseekv4pro": "DeepSeek V4 Pro",
        "deepseekv4flash": "DeepSeek V4 Flash",
        "deepseekv4": "DeepSeek V4",
        "gpt6luna": "GPT-6 Luna",
        "gpt6astra": "GPT-6 Astra",
        "glm53flash": "GLM-5.3 Flash",
        "glm53": "GLM-5.3",
        "kimik3": "Kimi K3",
        "qwen38max": "Qwen3.8 Max",
        "gemini4neon": "Gemini 4 Neon",
        "gemini4argon": "Gemini 4 Argon"
    ]

    /// Longest first: "deepseekv41pro" must not be swallowed by "deepseekv41".
    private static let knownKeys: [String] = known.keys.sorted { $0.count > $1.count }

    /// "deepseek-v4-1-flash-1017" -> "deepseekv41flash1017"
    static func canonical(_ raw: String) -> String {
        var text = raw
        if let slash = text.lastIndex(of: "/") {
            text = String(text[text.index(after: slash)...])
        }
        return text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func pretty(_ raw: String) -> String {
        var text = raw
        if let slash = text.lastIndex(of: "/") {
            text = String(text[text.index(after: slash)...])
        }
        let canon = canonical(text)
        if let exact = known[canon] { return exact }
        for key in knownKeys where canon.hasPrefix(key) {
            if let value = known[key] { return value }
        }

        let parts = text.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard !parts.isEmpty else { return text }
        return parts.map { part -> String in
            let word = String(part)
            guard let first = word.first else { return word }
            return String(first).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}

/// Ordered list of models to try for one turn: the selected one first, then the
/// rest of the list in user-defined order, skipping providers known to be down.
enum ModelChain {
    static let attempts = 3

    static func ordered(_ models: [ModelEntry],
                        current: ModelEntry?,
                        isUnavailable: (ModelEntry) -> Bool,
                        limit: Int = ModelChain.attempts) -> [ModelEntry] {
        guard !models.isEmpty else { return [] }
        let start: Int
        if let current, let index = models.firstIndex(where: { $0.id == current.id }) {
            start = index
        } else {
            start = 0
        }
        let rotated = Array(models[start...]) + Array(models[..<start])
        let healthy = rotated.filter { !isUnavailable($0) }
        // If nothing looks healthy, still try in order so the real error surfaces.
        let usable = healthy.isEmpty ? rotated : healthy
        return Array(usable.prefix(max(limit, 1)))
    }
}

/// Applies the user's saved order to a freshly fetched gateway list. Entries the
/// user has never seen keep the gateway's order and land after the known ones.
enum ModelOrdering {
    static func apply(_ order: [String], to entries: [ModelEntry]) -> [ModelEntry] {
        guard !order.isEmpty else { return entries }
        var rank: [String: Int] = [:]
        rank.reserveCapacity(order.count)
        for (index, id) in order.enumerated() where rank[id] == nil {
            rank[id] = index
        }
        let sorted = entries.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.id] ?? Int.max
            let right = rank[rhs.element.id] ?? Int.max
            if left == right { return lhs.offset < rhs.offset }
            return left < right
        }
        return sorted.map { $0.element }
    }
}


/// Result of a local conversation search: the conversation plus optional body
/// excerpt, matched message ID (for R-07 jump-to-message), and server metadata.
struct ConversationSearchHit: Identifiable, Equatable {
    let conversation: Conversation
    let snippet: String?
    let messageID: String?
    let backendID: String?
    let backendName: String?

    init(conversation: Conversation,
         snippet: String?,
         messageID: String? = nil,
         backendID: String? = nil,
         backendName: String? = nil) {
        self.conversation = conversation
        self.snippet = snippet
        self.messageID = messageID
        self.backendID = backendID
        self.backendName = backendName
    }

    var id: String { "\(backendID ?? ""):\(conversation.id)" }
    var isArchived: Bool { conversation.archived }
}

/// Pure local filtering for the conversation drawer (R-07).
enum ConversationSearch {
    enum Scope: String, CaseIterable, Identifiable {
        case titleAndBody = "titleAndBody"
        case title = "title"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .titleAndBody: return "标题+正文"
            case .title: return "仅标题"
            }
        }
    }

    static func filter(_ conversations: [Conversation],
                       query: String,
                       scope: Scope = .titleAndBody,
                       includeArchived: Bool = false,
                       backendID: String? = nil,
                       backendName: String? = nil) -> [ConversationSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = conversations
            .filter { includeArchived || !$0.archived }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                if lhs.isPinned && rhs.isPinned {
                    let lo = lhs.pinnedOrder ?? Int.max
                    let ro = rhs.pinnedOrder ?? Int.max
                    if lo != ro { return lo < ro }
                }
                return lhs.updatedAt > rhs.updatedAt
            }
        guard !trimmed.isEmpty else {
            return pool.map {
                ConversationSearchHit(conversation: $0, snippet: nil, messageID: nil,
                                      backendID: backendID, backendName: backendName)
            }
        }
        var results: [ConversationSearchHit] = []
        for conversation in pool {
            let titleMatches = conversation.title.localizedCaseInsensitiveContains(trimmed)
            let bodyMatch: (messageID: String, snippet: String)? = (scope == .titleAndBody)
                ? firstMatch(in: conversation.messages, query: trimmed)
                : nil
            if titleMatches || bodyMatch != nil {
                results.append(ConversationSearchHit(
                    conversation: conversation,
                    snippet: bodyMatch?.snippet,
                    messageID: bodyMatch?.messageID,
                    backendID: backendID,
                    backendName: backendName
                ))
            }
        }
        return results
    }

    static func firstSnippet(in messages: [ChatMessage], query: String, radius: Int = 22) -> String? {
        firstMatch(in: messages, query: query, radius: radius)?.snippet
    }

    static func firstMatch(in messages: [ChatMessage], query: String, radius: Int = 22) -> (messageID: String, snippet: String)? {
        guard !query.isEmpty else { return nil }
        for message in messages.reversed() {
            if let range = message.text.range(of: query, options: .caseInsensitive) {
                let text = message.text
                let start = text.index(range.lowerBound, offsetBy: -radius, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(range.upperBound, offsetBy: radius, limitedBy: text.endIndex) ?? text.endIndex
                var raw = String(text[start..<end])
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if start > text.startIndex { raw = "…" + raw }
                if end < text.endIndex { raw += "…" }
                return (message.id, raw)
            }
        }
        return nil
    }
}

/// Formats a single message or a whole conversation as Markdown for sharing/export.
enum ConversationExport {
    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.locale = Locale(identifier: "zh_CN")
        return formatter.string(from: date)
    }

    private static func roleTitle(_ role: ChatMessage.Role) -> String {
        role == .user ? "我" : "Hermes"
    }

    static func markdown(for message: ChatMessage, textOverride: String? = nil) -> String {
        let body = (textOverride ?? message.text).trimmingCharacters(in: .whitespacesAndNewlines)
        var header = "### \(roleTitle(message.role)) · \(timestamp(message.date))"
        if let served = message.servedModel, !served.isEmpty {
            header += "（\(ModelDisplay.pretty(served))）"
        }
        var sections = [header]
        if !message.attachments.isEmpty {
            let names = message.attachments.map { "[\($0.kind == .image ? "图片" : "文件") \($0.name)]" }
            sections.append(names.joined(separator: " "))
        }
        if !body.isEmpty {
            sections.append(body)
        }
        return sections.joined(separator: "\n\n")
    }

    static func markdown(for conversation: Conversation) -> String {
        var blocks: [String] = ["# \(conversation.title)"]
        for message in conversation.messages {
            blocks.append(markdown(for: message))
        }
        return blocks.joined(separator: "\n\n")
    }
}
