import Foundation
import PDFKit
import UIKit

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
    /// N-13: Whether the gateway advertises fast-tier support for this model.
    var fast: Bool? = nil
    /// N-05: Allowed reasoning effort levels reported by the gateway (e.g. ["low","medium","high"]).
    var reasoningEfforts: [String]? = nil
    /// Pricing reported by `/api/model/options`; nil when the gateway has none.
    var pricing: ModelPricing? = nil

    var availableReasoningEfforts: [String] {
        let cleaned = (reasoningEfforts ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        return cleaned
    }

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
                       fast: Bool? = nil,
                       reasoningEfforts: [String]? = nil,
                       pricing: ModelPricing? = nil) -> ModelEntry {
        ModelEntry(id: "\(provider)|\(model)",
                   provider: provider,
                   model: model,
                   displayName: displayName,
                   baseURL: nil,
                   keychainAccount: nil,
                   contextWindow: contextWindow,
                   reasoning: reasoning,
                   fast: fast,
                   reasoningEfforts: reasoningEfforts,
                   pricing: pricing)
    }
}

struct ChatAttachment: Identifiable, Codable, Hashable {
    enum Kind: String, Codable {
        case image
        case file
        case video
        case audio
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
    static let maxVideoBytes = 20 * 1024 * 1024
    static let maxAudioBytes = 10 * 1024 * 1024

    /// C-09: Validates size & constructs video (<=20MB) or audio (<=10MB) attachments.
    static func classifyMedia(name: String, data: Data, kind: ChatAttachment.Kind) -> (attachment: ChatAttachment?, warning: String?) {
        guard !data.isEmpty else {
            return (nil, "「\(name)」是空文件，无法发送")
        }
        let limit = kind == .video ? maxVideoBytes : maxAudioBytes
        let limitMB = limit / (1024 * 1024)
        if data.count > limit {
            return (nil, "「\(name)」超过 \(limitMB)MB 上限，已跳过")
        }
        return (ChatAttachment(name: name, kind: kind, data: data, textBody: nil), nil)
    }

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
    /// C-02: Marked true when this user message was edited and resent.
    var edited: Bool? = nil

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
    /// F-02: Last server-reported cache token usage.
    var cacheReadTokens: Int? = nil
    var cacheWriteTokens: Int? = nil
    /// C-05: Model ID locked on the server session (`POST /api/sessions/{id}/model`).
    var lockedModelID: String? = nil
    /// Set once this conversation is bound to a server session (`/api/sessions`),
    /// so the same history is visible to Telegram, CLI and the desktop app.
    var serverSessionID: String? = nil
    /// True after the user renamed the conversation, so the first message no
    /// longer overwrites the chosen title.
    var titleLocked: Bool? = nil
    /// R-06: Pinned conversation flag and stable ordering (smaller = higher).
    var pinned: Bool? = nil
    var pinnedOrder: Int? = nil
    /// C-13: Per-conversation notification mute flag.
    var notificationsMuted: Bool? = nil
    /// N-09: Per-conversation overrides (nil = follow global / server default).
    var systemPrompt: String? = nil
    var temperature: Double? = nil
    var maxTokens: Int? = nil
    var reasoningEffort: String? = nil
    var autoTitle: Bool? = nil
    var sendWithReturn: Bool? = nil
    var streamEnabled: Bool? = nil
    /// N-14: Local folder & tags for organization and drawer filtering.
    var folderName: String? = nil
    var tags: [String]? = nil

    var isPinned: Bool { pinned == true }
    var isMuted: Bool { notificationsMuted == true }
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

    /// N-02 (B-04): Migrates deprecated values (e.g. `oledBlack`) to `.system`.
    static func migrated(from raw: String?) -> AppAppearance {
        guard let raw, !raw.isEmpty else { return .system }
        if raw == "oledBlack" { return .system }
        return AppAppearance(rawValue: raw) ?? .system
    }
}

/// C-15: User-selectable chat body & code font size scale.
enum ChatFontScale: String, CaseIterable, Identifiable, Codable {
    case small
    case standard
    case large
    case extraLarge

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "小"
        case .standard: return "标准"
        case .large: return "大"
        case .extraLarge: return "特大"
        }
    }

    var bodySize: CGFloat {
        switch self {
        case .small: return 14.5
        case .standard: return 16.0
        case .large: return 18.0
        case .extraLarge: return 20.0
        }
    }

    var codeSize: CGFloat {
        switch self {
        case .small: return 12.5
        case .standard: return 13.5
        case .large: return 15.0
        case .extraLarge: return 16.5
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

    static func markdown(for message: ChatMessage, textOverride: String? = nil, includeTools: Bool = true) -> String {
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
        if includeTools, !message.steps.isEmpty {
            let toolLines = message.steps.map { step in
                let dur = step.durationText.map { " (\($0))" } ?? ""
                return "- 工具 `\(step.tool)`\(dur): \(step.summary)"
            }
            sections.append(toolLines.joined(separator: "\n"))
        }
        if !body.isEmpty {
            sections.append(body)
        }
        return sections.joined(separator: "\n\n")
    }

    static func markdown(for conversation: Conversation, includeImages: Bool = false, includeTools: Bool = true) -> String {
        var blocks: [String] = ["# \(conversation.title)"]
        for message in conversation.messages {
            var block = markdown(for: message, includeTools: includeTools)
            if includeImages {
                let imageLines = message.attachments.compactMap { att -> String? in
                    guard att.kind == .image else { return nil }
                    if let data = att.data, !data.isEmpty {
                        return "![\(att.name)](data:image/jpeg;base64,\(data.base64EncodedString()))"
                    }
                    if let remote = att.remoteURL, !remote.isEmpty {
                        return "![\(att.name)](\(remote))"
                    }
                    return nil
                }
                if !imageLines.isEmpty {
                    block += "\n\n" + imageLines.joined(separator: "\n")
                }
            }
            blocks.append(block)
        }
        return blocks.joined(separator: "\n\n")
    }

    /// N-21: Renders the conversation as a paginated A4 PDF with Chinese & code styling.
    static func pdf(for conversation: Conversation, includeTools: Bool = true) -> Data {
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let contentWidth = pageRect.width - margin * 2
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 18, weight: .bold),
            .foregroundColor: UIColor.label
        ]
        let metaAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 10.5, weight: .regular),
            .foregroundColor: UIColor.secondaryLabel
        ]
        let roleAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: UIColor.systemBlue
        ]
        let bodyAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: UIColor.label
        ]
        let codeAttrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: UIColor.darkGray
        ]

        return renderer.pdfData { ctx in
            var y: CGFloat = margin
            func beginPage() {
                ctx.beginPage()
                y = margin
            }
            func drawText(_ text: String, attrs: [NSAttributedString.Key: Any], spacing: CGFloat = 8) {
                let attr = NSAttributedString(string: text, attributes: attrs)
                let box = attr.boundingRect(with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            context: nil)
                if y + box.height > pageRect.height - margin {
                    beginPage()
                }
                attr.draw(in: CGRect(x: margin, y: y, width: contentWidth, height: ceil(box.height)))
                y += ceil(box.height) + spacing
            }

            beginPage()
            drawText(conversation.title, attrs: titleAttrs, spacing: 4)
            drawText("导出时间：\(timestamp(Date())) · 共 \(conversation.messages.count) 条消息", attrs: metaAttrs, spacing: 14)

            for message in conversation.messages {
                let header = "\(roleTitle(message.role)) · \(timestamp(message.date))"
                drawText(header, attrs: roleAttrs, spacing: 4)
                if includeTools && !message.steps.isEmpty {
                    let tools = message.steps.map { "• \($0.tool): \($0.summary)" }.joined(separator: "\n")
                    drawText(tools, attrs: codeAttrs, spacing: 6)
                }
                let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let parts = text.components(separatedBy: "```")
                    for (idx, part) in parts.enumerated() {
                        let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmed.isEmpty { continue }
                        drawText(trimmed, attrs: idx % 2 == 1 ? codeAttrs : bodyAttrs, spacing: 8)
                    }
                }
                y += 6
            }
        }
    }

    /// C-07: Exports the conversation as pretty-printed JSON.
    static func json(for conversation: Conversation, includeImages: Bool = false) -> Data? {
        struct ExportAttachment: Encodable {
            let name: String
            let kind: String
            let remoteURL: String?
            let base64: String?
        }
        struct ExportMessage: Encodable {
            let id: String
            let role: String
            let text: String
            let date: Date
            let servedModel: String?
            let edited: Bool?
            let attachments: [ExportAttachment]
        }
        struct ExportPayload: Encodable {
            let id: String
            let title: String
            let createdAt: Date
            let updatedAt: Date
            let serverSessionID: String?
            let exportedAt: Date
            let messages: [ExportMessage]
        }
        let messages = conversation.messages.map { msg in
            ExportMessage(
                id: msg.id,
                role: msg.role.rawValue,
                text: msg.text,
                date: msg.date,
                servedModel: msg.servedModel,
                edited: msg.edited,
                attachments: msg.attachments.map { att in
                    ExportAttachment(
                        name: att.name,
                        kind: att.kind.rawValue,
                        remoteURL: att.remoteURL,
                        base64: includeImages && att.kind == .image ? att.data?.base64EncodedString() : nil
                    )
                }
            )
        }
        let payload = ExportPayload(
            id: conversation.id,
            title: conversation.title,
            createdAt: conversation.createdAt,
            updatedAt: conversation.updatedAt,
            serverSessionID: conversation.serverSessionID,
            exportedAt: Date(),
            messages: messages
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(payload)
    }

    /// C-07: Safe filename `标题-YYYYMMDD-HHmm.<ext>`.
    static func filename(for conversation: Conversation, ext: String, date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let stamp = formatter.string(from: date)
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleanTitle = conversation.title
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = cleanTitle.isEmpty ? "对话" : String(cleanTitle.prefix(32))
        let cleanExt = ext.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return "\(prefix)-\(stamp).\(cleanExt)"
    }

    /// Writes exported data to a temporary file URL with the target filename for UIActivityViewController.
    static func writeTempFile(data: Data, filename: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - 1.26 Gateway Endpoint Models (N-02 / N-03 / N-04 / N-05)

/// One Hermes Agent profile returned by `GET /v1/agents` (N-02, read-only).
struct AgentInfo: Identifiable, Codable, Equatable, Hashable {
    var name: String
    var displayName: String?
    var description: String?
    var isDefault: Bool
    var model: String?
    var provider: String?
    var alias: String?
    var skillCount: Int
    var gatewayRunning: Bool
    var hasEnv: Bool

    var id: String { name }

    var title: String {
        let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? name : trimmed
    }

    var metaSummary: String {
        let modelPart = (model?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "未指定模型"
        let providerPart = (provider?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        var parts = [modelPart]
        if let providerPart { parts.append(providerPart) }
        parts.append("\(skillCount) 个技能")
        return parts.joined(separator: " · ")
    }

    enum CodingKeys: String, CodingKey {
        case name
        case displayName = "display_name"
        case description
        case isDefault = "is_default"
        case model
        case provider
        case alias
        case skillCount = "skill_count"
        case gatewayRunning = "gateway_running"
        case hasEnv = "has_env"
    }

    init(name: String,
         displayName: String? = nil,
         description: String? = nil,
         isDefault: Bool = false,
         model: String? = nil,
         provider: String? = nil,
         alias: String? = nil,
         skillCount: Int = 0,
         gatewayRunning: Bool = false,
         hasEnv: Bool = false) {
        self.name = name
        self.displayName = displayName
        self.description = description
        self.isDefault = isDefault
        self.model = model
        self.provider = provider
        self.alias = alias
        self.skillCount = skillCount
        self.gatewayRunning = gatewayRunning
        self.hasEnv = hasEnv
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        isDefault = (try c.decodeIfPresent(Bool.self, forKey: .isDefault)) ?? false
        model = try c.decodeIfPresent(String.self, forKey: .model)
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        alias = try c.decodeIfPresent(String.self, forKey: .alias)
        skillCount = (try c.decodeIfPresent(Int.self, forKey: .skillCount)) ?? 0
        gatewayRunning = (try c.decodeIfPresent(Bool.self, forKey: .gatewayRunning)) ?? false
        hasEnv = (try c.decodeIfPresent(Bool.self, forKey: .hasEnv)) ?? false
    }
}

/// One MCP server returned by `GET /v1/mcp/servers` (N-03, read-only).
struct MCPServerInfo: Identifiable, Codable, Equatable, Hashable {
    var name: String
    var enabled: Bool
    var enabledOverride: Bool?
    var transport: String
    var url: String?
    var command: String?
    var args: [String]
    var hasEnv: Bool
    var hasHeaders: Bool
    var toolsInclude: [String]
    var toolsExclude: [String]

    var id: String { name }

    var connectionSummary: (text: String, isURL: Bool) {
        if let u = url?.trimmingCharacters(in: .whitespacesAndNewlines), !u.isEmpty {
            return (u, true)
        }
        if let cmd = command?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty {
            return (cmd, false)
        }
        return ("未配置地址", false)
    }

    var toolsFilterSummary: String? {
        let inc = toolsInclude.count
        let exc = toolsExclude.count
        if inc == 0 && exc == 0 { return nil }
        if inc > 0 && exc > 0 { return "包含 \(inc) / 排除 \(exc) 个工具" }
        if inc > 0 { return "包含 \(inc) 个工具" }
        return "排除 \(exc) 个工具"
    }

    enum CodingKeys: String, CodingKey {
        case name
        case enabled
        case enabledOverride = "enabled_override"
        case transport
        case url
        case command
        case args
        case hasEnv = "has_env"
        case hasHeaders = "has_headers"
        case toolsInclude = "tools_include"
        case toolsExclude = "tools_exclude"
    }

    init(name: String,
         enabled: Bool = true,
         enabledOverride: Bool? = nil,
         transport: String = "stdio",
         url: String? = nil,
         command: String? = nil,
         args: [String] = [],
         hasEnv: Bool = false,
         hasHeaders: Bool = false,
         toolsInclude: [String] = [],
         toolsExclude: [String] = []) {
        self.name = name
        self.enabled = enabled
        self.enabledOverride = enabledOverride
        self.transport = transport
        self.url = url
        self.command = command
        self.args = args
        self.hasEnv = hasEnv
        self.hasHeaders = hasHeaders
        self.toolsInclude = toolsInclude
        self.toolsExclude = toolsExclude
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        enabled = (try c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
        enabledOverride = try c.decodeIfPresent(Bool.self, forKey: .enabledOverride)
        transport = (try c.decodeIfPresent(String.self, forKey: .transport)) ?? "unknown"
        url = try c.decodeIfPresent(String.self, forKey: .url)
        command = try c.decodeIfPresent(String.self, forKey: .command)
        args = (try c.decodeIfPresent([String].self, forKey: .args)) ?? []
        hasEnv = (try c.decodeIfPresent(Bool.self, forKey: .hasEnv)) ?? false
        hasHeaders = (try c.decodeIfPresent(Bool.self, forKey: .hasHeaders)) ?? false
        toolsInclude = (try c.decodeIfPresent([String].self, forKey: .toolsInclude)) ?? []
        toolsExclude = (try c.decodeIfPresent([String].self, forKey: .toolsExclude)) ?? []
    }
}

/// Target file for `/v1/memory` (N-04 / N-05).
enum MemoryTarget: String, Codable, CaseIterable, Hashable {
    case memory
    case user

    var title: String {
        switch self {
        case .memory: return "记忆"
        case .user: return "用户画像"
        }
    }

    var defaultFilename: String {
        switch self {
        case .memory: return "MEMORY.md"
        case .user: return "USER.md"
        }
    }

    /// Soft advisory character budget shown in UI (server enforces authoritative limit).
    var softCharLimit: Int {
        switch self {
        case .memory: return 2200
        case .user: return 1375
        }
    }
}

/// One memory file entry returned by `GET /v1/memory`.
struct MemoryFile: Identifiable, Codable, Equatable, Hashable {
    var target: MemoryTarget
    var filename: String
    var content: String
    /// Epoch seconds (numeric, not RFC3339).
    var updatedAt: Double?
    var exists: Bool

    var id: String { target.rawValue }

    var entries: [String] {
        MemoryEntryParser.split(content)
    }

    /// N-17: entries preserving exact raw text between `§` delimiter lines for `old_text` matching.
    var rawEntries: [MemoryEntry] {
        MemoryEntryParser.splitRaw(content)
    }

    var charCount: Int {
        content.count
    }

    enum CodingKeys: String, CodingKey {
        case target, filename, content, exists
        case updatedAt = "updated_at"
    }

    init(target: MemoryTarget,
         filename: String? = nil,
         content: String = "",
         updatedAt: Double? = nil,
         exists: Bool = false) {
        self.target = target
        self.filename = filename ?? target.defaultFilename
        self.content = content
        self.updatedAt = updatedAt
        self.exists = exists
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawTarget = (try c.decodeIfPresent(String.self, forKey: .target)) ?? "memory"
        target = MemoryTarget(rawValue: rawTarget) ?? .memory
        filename = (try c.decodeIfPresent(String.self, forKey: .filename)) ?? target.defaultFilename
        content = (try c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt)
        exists = (try c.decodeIfPresent(Bool.self, forKey: .exists)) ?? !content.isEmpty
    }
}

/// A single memory entry retaining both its exact raw text (for `old_text` matching, N-17)
/// and its trimmed display text.
struct MemoryEntry: Identifiable, Equatable, Hashable {
    var index: Int
    var rawText: String
    var displayText: String

    var id: Int { index }
}

/// Utilities for `§`-delimited memory entries and Beijing time formatting (N-04 / N-05 / N-17).
enum MemoryEntryParser {
    /// N-17: Splits a memory file's raw content on standalone `§` delimiter lines,
    /// preserving exact raw text (including leading/trailing whitespace) for `old_text` matching
    /// while trimming only `displayText` and dropping whitespace-only entries.
    static func splitRaw(_ content: String) -> [MemoryEntry] {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var entries: [MemoryEntry] = []
        var buffer: [String] = []

        func flush() {
            let raw = buffer.joined(separator: "\n")
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                entries.append(MemoryEntry(index: entries.count, rawText: raw, displayText: trimmed))
            }
            buffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces) == "§" {
                flush()
            } else {
                buffer.append(line)
            }
        }
        flush()
        return entries
    }

    /// Splits a memory file's raw content on standalone `§` delimiter lines,
    /// trimming leading/trailing whitespace on each entry and dropping empty entries.
    static func split(_ content: String) -> [String] {
        splitRaw(content).map(\.displayText)
    }

    /// Rejoins trimmed non-empty entries with a standalone `§` delimiter line,
    /// with no leading or trailing blank lines.
    static func join(_ entries: [String]) -> String {
        entries
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n§\n")
    }

    /// Formats a Unix epoch-seconds timestamp in Beijing time (`Asia/Shanghai`).
    static func formatBeijingTime(_ epochSeconds: Double) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? TimeZone(secondsFromGMT: 8 * 3600)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: epochSeconds))
    }
}

/// Allowed write actions for `POST /v1/memory` (`replace` is deprecated and intentionally omitted).
enum MemoryWriteAction: String, Codable, Equatable {
    case add
    case patch
    case remove
}

struct MemoryWriteOutcome: Equatable {
    var ok: Bool
    var message: String?
}


// MARK: - 1.27 Agents & MCP CRUD Models (N-13 / N-14 / N-15 / N-16)

struct AgentCreateRequest: Equatable {
    var name: String
    var displayName: String? = nil
    var description: String? = nil
    var cloneFrom: String? = nil
    var noSkills: Bool = false
    var provider: String? = nil
    var model: String? = nil
}

struct AgentUpdateRequest: Equatable {
    /// `nil` omits the field; `""` explicitly clears it on the gateway.
    var displayName: String? = nil
    /// `nil` omits the field; `""` explicitly clears it on the gateway.
    var description: String? = nil
    var provider: String? = nil
    var model: String? = nil
}

struct AgentDeleteOutcome: Equatable {
    var ok: Bool
    var name: String
    var settlementPending: Bool = false
    var retryCommand: String? = nil
}

struct MCPServerCreateRequest: Equatable {
    var name: String
    var transport: String = "http"
    var url: String? = nil
    var command: String? = nil
    var args: [String] = []
    var env: [String: String]? = nil
    var headers: [String: String]? = nil
    var enabled: Bool = true
    var toolsInclude: [String] = []
    var toolsExclude: [String] = []
}

struct MCPServerUpdateRequest: Equatable {
    var transport: String? = nil
    var url: String? = nil
    var command: String? = nil
    var args: [String]? = nil
    /// `nil` omits `env` (preserving existing values on gateway); `[:]` sends `{}` to clear.
    var env: [String: String]? = nil
    /// `nil` omits `headers` (preserving existing values on gateway); `[:]` sends `{}` to clear.
    var headers: [String: String]? = nil
    var enabled: Bool? = nil
    var toolsInclude: [String]? = nil
    var toolsExclude: [String]? = nil
}

struct MCPServerDeleteOutcome: Equatable {
    var ok: Bool
    var name: String
}


// MARK: - 1.28 MCP Probe Models (C-05)

struct MCPProbeTool: Identifiable, Equatable, Hashable {
    var name: String
    var description: String?

    var id: String { name }
}

struct MCPProbeResult: Equatable {
    var ok: Bool
    var name: String
    var transport: String
    var enabled: Bool
    var reachable: Bool
    var latencyMs: Int
    var toolCount: Int
    var tools: [MCPProbeTool]
    var errorMessage: String?
    var errorType: String?
}
