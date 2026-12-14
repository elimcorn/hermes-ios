import Foundation

/// A skill exposed by the gateway's `/v1/skills` endpoint. Read-only here: the
/// phone can browse what the server knows, not edit the server's skill library.
struct SkillInfo: Decodable, Identifiable, Hashable {
    var name: String
    var description: String
    var category: String?

    var id: String { name }

    /// The gateway description carries an English trigger sentence and Chinese
    /// prose mixed together; keep the raw text for the detail view and build a
    /// compact one-line summary for the list row.
    var summary: String {
        let flat = description
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.isEmpty { return "（无说明）" }
        return flat.count > 120 ? String(flat.prefix(120)) + "…" : flat
    }
}

/// One toolset as reported by `/v1/toolsets`.
struct ToolsetInfo: Decodable, Identifiable, Hashable {
    var name: String
    var label: String?
    var description: String?
    var enabled: Bool?
    var configured: Bool?
    var tools: [String]?

    var id: String { name }
    var title: String {
        if let label, !label.isEmpty { return label }
        return name
    }
    var isEnabled: Bool { enabled ?? false }
    var isConfigured: Bool { configured ?? false }
    var toolList: [String] { tools ?? [] }
}

struct CapabilitiesSnapshot {
    var skills: [SkillInfo]
    var toolsets: [ToolsetInfo]
}
