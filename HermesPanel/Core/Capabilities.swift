import Foundation

/// Endpoint metadata advertised in `GET /v1/capabilities` under `endpoints`.
struct EndpointSpec: Equatable, Hashable, Codable {
    var method: String
    var path: String
}

/// Feature flags advertised by `GET /v1/capabilities`. Any missing or malformed
/// flag degrades safely to `false`.
struct GatewayCapabilities: Equatable {
    var sessionResources: Bool = false
    var jobsRuns: Bool = false
    var skillsWrite: Bool = false
    var toolsetsWrite: Bool = false
    var runsMultimodal: Bool = false
    /// N-01 (1.26): newly exposed v1 gateway capability switches (default false for older gateways).
    var agentsAPI: Bool = false
    var mcpAPI: Bool = false
    var memoryReadAPI: Bool = false
    var memoryWriteAPI: Bool = false
    /// N-12 (1.27): Agents & MCP write capability switches (default false for older gateways).
    var agentsWrite: Bool = false
    var mcpWrite: Bool = false
    /// C-04 / C-05 (1.28): Skill config write & MCP probe capability switches (default false for older gateways).
    var skillsConfigWrite: Bool = false
    var mcpProbe: Bool = false
    /// N-01 / N-12: endpoint path mapping keyed by capability endpoint name
    /// (e.g. "agents", "agents_create", "agents_update", "agents_delete",
    /// "mcp_servers", "mcp_create", "mcp_update", "mcp_delete", "memory").
    var endpoints: [String: EndpointSpec] = [:]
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

    /// Resolves an advertised endpoint path by name, falling back to `defaultPath` when absent.
    func endpointPath(for name: String, default defaultPath: String) -> String {
        if let path = endpoints[name]?.path.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            return path
        }
        return defaultPath
    }

    /// Resolves an advertised endpoint path and substitutes percent-encoded path parameters
    /// (e.g. `["{agent_name}": name]`, `["{server_name}": name]`).
    func endpointPath(for name: String,
                      default defaultPath: String,
                      substituting replacements: [String: String]) -> String {
        var resolved = endpointPath(for: name, default: defaultPath)
        for (placeholder, rawValue) in replacements {
            let escaped = Self.escapePathSegment(rawValue)
            resolved = resolved.replacingOccurrences(of: placeholder, with: escaped)
        }
        return resolved
    }

    private static let pathSegmentAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func escapePathSegment(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? value
    }

    /// Parses a raw `GET /v1/capabilities` JSON payload into capabilities + runs support.
    /// Returns `nil` when the payload lacks a valid `features` dictionary.
    static func parse(from data: Data) -> (capabilities: GatewayCapabilities, supportsRuns: Bool)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = object["features"] as? [String: Any] else {
            return nil
        }
        let mediaEndpoint = (object["media_endpoint"] as? String) ?? (features["media_endpoint"] as? String)
        let inlineMedia = (object["inline_media"] as? [String]) ?? (features["inline_media"] as? [String]) ?? []
        var mediaMaxBytes: [String: Int64] = [:]
        if let rawMax = (object["media_max_bytes"] as? [String: Any]) ?? (features["media_max_bytes"] as? [String: Any]) {
            for (k, v) in rawMax {
                if let n = v as? NSNumber { mediaMaxBytes[k] = n.int64Value }
            }
        }
        var endpoints: [String: EndpointSpec] = [:]
        if let rawEndpoints = object["endpoints"] as? [String: Any] {
            for (name, value) in rawEndpoints {
                if let dict = value as? [String: Any],
                   let path = dict["path"] as? String, !path.isEmpty {
                    let method = (dict["method"] as? String) ?? "GET"
                    endpoints[name] = EndpointSpec(method: method, path: path)
                } else if let path = value as? String, !path.isEmpty {
                    endpoints[name] = EndpointSpec(method: "GET", path: path)
                }
            }
        }
        let caps = GatewayCapabilities(
            sessionResources: (features["session_resources"] as? Bool) == true,
            jobsRuns: (features["jobs_runs"] as? Bool) == true,
            skillsWrite: (features["skills_write"] as? Bool) == true,
            toolsetsWrite: (features["toolsets_write"] as? Bool) == true,
            runsMultimodal: (features["runs_multimodal"] as? Bool) == true,
            agentsAPI: (features["agents_api"] as? Bool) == true,
            mcpAPI: (features["mcp_api"] as? Bool) == true,
            memoryReadAPI: (features["memory_read_api"] as? Bool) == true,
            memoryWriteAPI: (features["memory_write_api"] as? Bool) == true,
            agentsWrite: (features["agents_write"] as? Bool) == true,
            mcpWrite: (features["mcp_write"] as? Bool) == true,
            skillsConfigWrite: (features["skills_config_write"] as? Bool) == true,
            mcpProbe: (features["mcp_probe"] as? Bool) == true,
            endpoints: endpoints,
            mediaEndpoint: mediaEndpoint,
            inlineMedia: inlineMedia,
            mediaMaxBytes: mediaMaxBytes,
            version: (object["version"] as? String) ?? (object["gateway_version"] as? String),
            missingFields: Set(["jobs_runs", "skills_write", "toolsets_write", "runs_multimodal"].filter { !(features[$0] is Bool) })
        )
        let runs = (features["run_submission"] as? Bool) == true
            && (features["run_events_sse"] as? Bool) == true
        return (caps, runs)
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


// MARK: - 1.28 Skill Detail & Config Models (C-04)

/// JSON scalar value for a skill configuration entry (`string` | `number` | `bool` | `null`).
enum SkillConfigValue: Equatable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case null

    var displayString: String {
        switch self {
        case let .string(s): return s
        case let .int(i): return String(i)
        case let .double(d): return String(d)
        case let .bool(b): return b ? "true" : "false"
        case .null: return ""
        }
    }

    var boolValue: Bool? {
        if case let .bool(b) = self { return b }
        return nil
    }

    var isNumber: Bool {
        switch self {
        case .int, .double: return true
        default: return false
        }
    }

    var jsonObject: Any {
        switch self {
        case let .string(s): return s
        case let .int(i): return i
        case let .double(d): return d
        case let .bool(b): return b
        case .null: return NSNull()
        }
    }

    static func fromAny(_ raw: Any?) -> SkillConfigValue {
        guard let raw, !(raw is NSNull) else { return .null }
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let d = num.doubleValue
            if floor(d) == d && d >= Double(Int.min) && d <= Double(Int.max) {
                return .int(num.intValue)
            }
            return .double(d)
        }
        if let s = raw as? String { return .string(s) }
        return .string(String(describing: raw))
    }
}

/// Declaration of a single config variable from `SKILL.md` (`metadata.hermes.config`).
struct SkillConfigVar: Identifiable, Equatable, Hashable {
    var key: String
    var description: String?
    var defaultValue: SkillConfigValue?
    var prompt: String?

    var id: String { key }

    enum Kind {
        case bool
        case number
        case string
    }

    func inferredKind(currentValue: SkillConfigValue?) -> Kind {
        if let d = defaultValue {
            if case .bool = d { return .bool }
            if d.isNumber { return .number }
        }
        if let c = currentValue {
            if case .bool = c { return .bool }
            if c.isNumber { return .number }
        }
        return .string
    }
}

/// Runtime value metadata for one skill config key returned by `GET /v1/skills/{name}`.
struct SkillConfigEntry: Equatable, Hashable {
    var value: SkillConfigValue
    var isDefault: Bool
    var isSecret: Bool
    var hasValue: Bool
}

/// Full detail payload returned by `GET /v1/skills/{skill_name}` (G-01 / C-04).
struct SkillDetail: Equatable {
    var name: String
    var description: String
    var enabled: Bool
    var essential: Bool
    var source: String?
    var enabledSource: String?
    var configVars: [SkillConfigVar]
    var config: [String: SkillConfigEntry]
}
