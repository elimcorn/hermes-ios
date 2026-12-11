import Foundation

struct ModelEntry: Identifiable, Codable, Hashable {
    var id: String
    var provider: String
    var model: String
    var displayName: String
    /// Custom endpoints talk to their own base URL; nil means "use the Hermes gateway".
    var baseURL: String?
    var keychainAccount: String?

    var isCustom: Bool { baseURL != nil }
    var label: String { "\(provider) / \(displayName)" }

    static func seeded(provider: String, model: String, displayName: String) -> ModelEntry {
        ModelEntry(id: "\(provider)|\(model)",
                   provider: provider,
                   model: model,
                   displayName: displayName,
                   baseURL: nil,
                   keychainAccount: nil)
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
    var servedModel: String?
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

    var sessionKey: String { "hermespanel-\(id)" }
    var usedTokens: Int { promptTokens + completionTokens }
    var badge: String { String(title.prefix(2)) }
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
        "deepseekv4pro": "DeepSeek V4 Pro",
        "deepseekv4flash": "DeepSeek V4 Flash",
        "gpt6luna": "GPT-6 Luna",
        "gpt6astra": "GPT-6 Astra",
        "glm53flash": "GLM-5.3 Flash",
        "glm53": "GLM-5.3",
        "kimik3": "Kimi K3",
        "qwen38max": "Qwen3.8 Max",
        "gemini4neon": "Gemini 4 Neon",
        "gemini4argon": "Gemini 4 Argon"
    ]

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
        for (key, value) in known where canon.hasPrefix(key) { return value }

        let parts = text.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard !parts.isEmpty else { return text }
        return parts.map { part -> String in
            let word = String(part)
            guard let first = word.first else { return word }
            return String(first).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }
}
