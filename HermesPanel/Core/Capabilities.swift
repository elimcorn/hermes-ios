import Foundation

/// Feature flags advertised by `GET /v1/capabilities`. Any missing or malformed
/// flag degrades safely to `false`.
struct GatewayCapabilities: Equatable {
    var sessionResources: Bool = false
    var jobsRuns: Bool = false
    var skillsWrite: Bool = false
    var toolsetsWrite: Bool = false
    var runsMultimodal: Bool = false
    /// R-04: optional media endpoint path (e.g. `"/v1/media"`).
    var mediaEndpoint: String? = nil
    /// R-04: supported inline media types advertised by gateway (e.g. `["image", "audio", "video"]`).
    var inlineMedia: [String] = []
    /// R-04: optional per-type max byte limits advertised by gateway.
    var mediaMaxBytes: [String: Int64] = [:]
    var version: String? = nil
    var probeError: String? = nil
    var missingFields: Set<String> = []
    static let minimumVersion = "1.22"
    static let requiredProtocol = "v1 (jobs_runs / skills_write / toolsets_write)"

    var supportsMediaEndpoint: Bool {
        if let mediaEndpoint, !mediaEndpoint.isEmpty { return true }
        return !inlineMedia.isEmpty
    }
}

/// Response from `PATCH /v1/skills/{name}` or `PUT /v1/toolsets/{name}`.
struct CapabilityMutationResponse: Decodable {
    var ok: Bool?
    var name: String?
    var enabled: Bool?
    var platform: String?
    var restartRequired: Bool?

    enum CodingKeys: String, CodingKey {
        case ok, name, enabled, platform
        case restartRequired = "restart_required"
    }
}

/// A skill exposed by the gateway's `/v1/skills` endpoint.
struct SkillInfo: Decodable, Identifiable, Hashable {
    var name: String
    var description: String
    var category: String?
    var enabled: Bool? = nil
    var essential: Bool? = nil
    var source: String? = nil
    var enabledSource: String? = nil

    enum CodingKeys: String, CodingKey {
        case name, description, category, enabled, essential, source
        case enabledSource = "enabled_source"
    }

    init(name: String,
         description: String,
         category: String? = nil,
         enabled: Bool? = nil,
         essential: Bool? = nil,
         source: String? = nil,
         enabledSource: String? = nil) {
        self.name = name
        self.description = description
        self.category = category
        self.enabled = enabled
        self.essential = essential
        self.source = source
        self.enabledSource = enabledSource
    }

    var id: String { name }

    /// Older gateways omit `enabled`; treat missing as installed/enabled.
    var isEnabled: Bool { enabled ?? true }
    var isEssential: Bool { essential ?? false }

    var sourceTitle: String {
        switch (source ?? "").lowercased() {
        case "project": return "项目"
        case "user": return "用户"
        case "create_dir": return "自建目录"
        case "external": return "外部"
        default: return "未知"
        }
    }

    var enabledSourceTitle: String {
        switch (enabledSource ?? "").lowercased() {
        case "essential": return "必需技能"
        case "platform": return "平台配置"
        case "global": return "全局配置"
        case "default": return "默认启用"
        default: return "未知"
        }
    }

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
