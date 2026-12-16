import XCTest
@testable import HermesPanel

final class PanelTestsV127: XCTestCase {

    // MARK: - N-12: Capabilities write switches & endpoint substitution

    func testCapabilities127FlagsAndPathSubstitution() throws {
        let json = """
        {
          "version": "1.27.0",
          "features": {
            "jobs_runs": true,
            "skills_write": true,
            "toolsets_write": true,
            "runs_multimodal": true,
            "agents_api": true,
            "mcp_api": true,
            "memory_read_api": true,
            "memory_write_api": true,
            "agents_write": true,
            "mcp_write": true
          },
          "endpoints": {
            "agents_create": { "method": "POST", "path": "/v1/agents" },
            "agents_update": { "method": "PATCH", "path": "/v1/agents/{agent_name}" },
            "agents_delete": { "method": "DELETE", "path": "/v1/agents/{agent_name}" },
            "mcp_create": { "method": "POST", "path": "/v1/mcp/servers" },
            "mcp_update": { "method": "PATCH", "path": "/v1/mcp/servers/{server_name}" },
            "mcp_delete": { "method": "DELETE", "path": "/v1/mcp/servers/{server_name}" }
          }
        }
        """
        let parsed = try XCTUnwrap(GatewayCapabilities.parse(from: Data(json.utf8)))
        XCTAssertTrue(parsed.capabilities.agentsWrite)
        XCTAssertTrue(parsed.capabilities.mcpWrite)
        XCTAssertEqual(
            parsed.capabilities.endpointPath(for: "agents_update",
                                             default: "/v1/agents/{agent_name}",
                                             substituting: ["{agent_name}": "research bot"]),
            "/v1/agents/research%20bot"
        )
        XCTAssertEqual(
            parsed.capabilities.endpointPath(for: "mcp_delete",
                                             default: "/v1/mcp/servers/{server_name}",
                                             substituting: ["{server_name}": "my/srv"]),
            "/v1/mcp/servers/my%2Fsrv"
        )
    }

    func testCapabilitiesLegacyDefaultsWriteFlagsToFalse() throws {
        let legacyJSON = """
        {
          "version": "1.26.0",
          "features": {
            "agents_api": true,
            "mcp_api": true
          }
        }
        """
        let parsed = try XCTUnwrap(GatewayCapabilities.parse(from: Data(legacyJSON.utf8)))
        XCTAssertTrue(parsed.capabilities.agentsAPI)
        XCTAssertTrue(parsed.capabilities.mcpAPI)
        XCTAssertFalse(parsed.capabilities.agentsWrite)
        XCTAssertFalse(parsed.capabilities.mcpWrite)
        // Fallback path works even when endpoints map is omitted.
        XCTAssertEqual(
            parsed.capabilities.endpointPath(for: "agents_delete",
                                             default: "/v1/agents/{agent_name}",
                                             substituting: ["{agent_name}": "helper"]),
            "/v1/agents/helper"
        )
    }

    // MARK: - N-13 / N-14: Agents CRUD Encoders & Decoders

    func testEncodeAgentCreateAndUpdateBodies() throws {
        let create = AgentCreateRequest(
            name: "research",
            displayName: "调研助手",
            description: "深度检索",
            cloneFrom: "default",
            noSkills: true,
            provider: "deepseek",
            model: "deepseek-v4-1-flash"
        )
        let createData = try HermesClient.encodeAgentCreateBody(create)
        let createObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: createData) as? [String: Any])
        XCTAssertEqual(createObj["name"] as? String, "research")
        XCTAssertEqual(createObj["display_name"] as? String, "调研助手")
        XCTAssertEqual(createObj["clone_from"] as? String, "default")
        XCTAssertEqual(createObj["no_skills"] as? Bool, true)
        XCTAssertEqual(createObj["provider"] as? String, "deepseek")
        XCTAssertEqual(createObj["model"] as? String, "deepseek-v4-1-flash")

        // Clearing display_name via empty string must keep the key in JSON.
        let update = AgentUpdateRequest(displayName: "", description: "新简介", provider: nil, model: nil)
        let updateData = try HermesClient.encodeAgentUpdateBody(update)
        let updateObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: updateData) as? [String: Any])
        XCTAssertEqual(updateObj["display_name"] as? String, "")
        XCTAssertEqual(updateObj["description"] as? String, "新简介")
        XCTAssertNil(updateObj["provider"])
        XCTAssertNil(updateObj["model"])
    }

    func testDecodeAgentMutationAndDeleteResponses() {
        let okJSON = Data(#"{"ok":true,"agent":{"name":"research","display_name":"调研助手","is_default":false,"skill_count":3}}"#.utf8)
        if case let .success(agent) = HermesClient.decodeAgentMutationResponse(status: 200, data: okJSON) {
            XCTAssertEqual(agent.name, "research")
            XCTAssertEqual(agent.displayName, "调研助手")
            XCTAssertEqual(agent.skillCount, 3)
        } else {
            XCTFail("Expected success decoding agent mutation")
        }

        let conflictJSON = Data(#"{"error":{"message":"agent already exists","type":"invalid_request_error"}}"#.utf8)
        if case let .failure(.server(status, message)) = HermesClient.decodeAgentMutationResponse(status: 409, data: conflictJSON) {
            XCTAssertEqual(status, 409)
            XCTAssertEqual(message, "agent already exists")
        } else {
            XCTFail("Expected 409 server error")
        }

        let deletePending = Data(#"{"ok":true,"name":"research","settlement_pending":true,"retry_command":"hermes agent stop research"}"#.utf8)
        if case let .success(outcome) = HermesClient.decodeAgentDeleteResponse(status: 200, data: deletePending, fallbackName: "research") {
            XCTAssertTrue(outcome.ok)
            XCTAssertTrue(outcome.settlementPending)
            XCTAssertEqual(outcome.retryCommand, "hermes agent stop research")
        } else {
            XCTFail("Expected delete outcome with settlement_pending")
        }
    }

    // MARK: - N-15 / N-16: MCP CRUD Encoders, Decoders & Key-Value Parser

    func testEncodeMCPUpdateToggleOnlyAndSecretPreservation() throws {
        // Toggle-only update must send ONLY {"enabled": false}
        let toggleData = try HermesClient.encodeMCPServerUpdateBody(MCPServerUpdateRequest(enabled: false))
        let toggleObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: toggleData) as? [String: Any])
        XCTAssertEqual(toggleObj.count, 1)
        XCTAssertEqual(toggleObj["enabled"] as? Bool, false)

        // Omitting env/headers preserves existing secrets; passing [:] explicitly sends {} to clear.
        let preserveData = try HermesClient.encodeMCPServerUpdateBody(
            MCPServerUpdateRequest(transport: "http", url: "https://example.com/sse", env: nil, headers: [:])
        )
        let preserveObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: preserveData) as? [String: Any])
        XCTAssertNil(preserveObj["env"])
        let clearedHeaders = try XCTUnwrap(preserveObj["headers"] as? [String: Any])
        XCTAssertTrue(clearedHeaders.isEmpty)
    }

    func testParseMCPKeyValueLines() {
        let envRaw = "API_KEY=sec=ret123\n  REGION = ap-northeast-1  \n\n"
        if case let .success(env) = HermesClient.parseMCPKeyValueLines(envRaw, separator: "=") {
            XCTAssertEqual(env["API_KEY"], "sec=ret123")
            XCTAssertEqual(env["REGION"], "ap-northeast-1")
            XCTAssertEqual(env.count, 2)
        } else {
            XCTFail("Expected valid env parse")
        }

        let badHeader = "AuthorizationBearerTokenWithoutColon"
        if case let .failure(.server(status, message)) = HermesClient.parseMCPKeyValueLines(badHeader, separator: ":") {
            XCTAssertEqual(status, 400)
            // Must never echo raw secret line in error message.
            XCTAssertFalse(message.contains("AuthorizationBearerTokenWithoutColon"))
        } else {
            XCTFail("Expected parse error for missing colon")
        }
    }

    // MARK: - N-17: Memory Entry Whitespace Preservation

    func testMemoryEntryParserSplitRawPreservesLeadingAndTrailingWhitespace() {
        let rawContent = "  首尾含空格条目  \n§\n\n第二条含前后空行\n\n§\n   \n§\n第三条"
        let entries = MemoryEntryParser.splitRaw(rawContent)
        XCTAssertEqual(entries.count, 3)

        XCTAssertEqual(entries[0].rawText, "  首尾含空格条目  ")
        XCTAssertEqual(entries[0].displayText, "首尾含空格条目")

        XCTAssertEqual(entries[1].rawText, "\n第二条含前后空行\n")
        XCTAssertEqual(entries[1].displayText, "第二条含前后空行")

        XCTAssertEqual(entries[2].rawText, "第三条")
        XCTAssertEqual(entries[2].displayText, "第三条")

        // Existing `split` stays trimmed for display compatibility.
        XCTAssertEqual(MemoryEntryParser.split(rawContent), ["首尾含空格条目", "第二条含前后空行", "第三条"])
    }
}
