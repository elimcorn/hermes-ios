import XCTest
@testable import HermesPanel

final class PanelTestsV126: XCTestCase {

    // MARK: - N-01: Capabilities parsing (legacy vs new)

    func testCapabilitiesParseLegacyPayloadDegradesSafely() {
        let json = """
        {
          "version": "1.22.0",
          "features": {
            "run_submission": true,
            "run_events_sse": true,
            "jobs_runs": true
          }
        }
        """.data(using: .utf8)!

        let parsed = GatewayCapabilities.parse(from: json)
        XCTAssertNotNil(parsed)
        let caps = parsed!.capabilities
        XCTAssertTrue(parsed!.supportsRuns)
        XCTAssertFalse(caps.agentsAPI)
        XCTAssertFalse(caps.mcpAPI)
        XCTAssertFalse(caps.memoryReadAPI)
        XCTAssertFalse(caps.memoryWriteAPI)
        XCTAssertEqual(caps.endpointPath(for: "agents", default: "/v1/agents"), "/v1/agents")
        XCTAssertEqual(caps.endpointPath(for: "mcp_servers", default: "/v1/mcp/servers"), "/v1/mcp/servers")
        XCTAssertEqual(caps.endpointPath(for: "memory", default: "/v1/memory"), "/v1/memory")
    }

    func testCapabilitiesParseNewPayloadWithEndpoints() {
        let json = """
        {
          "version": "1.0.0",
          "features": {
            "run_submission": true,
            "run_events_sse": true,
            "jobs_runs": true,
            "skills_write": true,
            "toolsets_write": true,
            "runs_multimodal": true,
            "agents_api": true,
            "mcp_api": true,
            "memory_read_api": true,
            "memory_write_api": true
          },
          "endpoints": {
            "agents": { "method": "GET", "path": "/v1/custom/agents" },
            "mcp_servers": { "method": "GET", "path": "/v1/custom/mcp" },
            "memory": { "method": "GET", "path": "/v1/custom/memory" },
            "memory_write": { "method": "POST", "path": "/v1/custom/memory/write" }
          }
        }
        """.data(using: .utf8)!

        let parsed = GatewayCapabilities.parse(from: json)
        XCTAssertNotNil(parsed)
        let caps = parsed!.capabilities
        XCTAssertTrue(caps.agentsAPI)
        XCTAssertTrue(caps.mcpAPI)
        XCTAssertTrue(caps.memoryReadAPI)
        XCTAssertTrue(caps.memoryWriteAPI)
        XCTAssertEqual(caps.endpointPath(for: "agents", default: "/v1/agents"), "/v1/custom/agents")
        XCTAssertEqual(caps.endpointPath(for: "mcp_servers", default: "/v1/mcp/servers"), "/v1/custom/mcp")
        XCTAssertEqual(caps.endpointPath(for: "memory", default: "/v1/memory"), "/v1/custom/memory")
        XCTAssertEqual(caps.endpointPath(for: "memory_write", default: "/v1/memory"), "/v1/custom/memory/write")
    }

    // MARK: - N-02 & N-03: Agents & MCP decoding

    func testAgentAndMCPDecoding() throws {
        let agentJSON = """
        {
          "name": "default",
          "display_name": "",
          "description": "Main assistant",
          "is_default": true,
          "model": null,
          "provider": "deepseek",
          "alias": "main",
          "skill_count": 5,
          "gateway_running": true,
          "has_env": true
        }
        """.data(using: .utf8)!
        let agent = try JSONDecoder().decode(AgentInfo.self, from: agentJSON)
        XCTAssertEqual(agent.title, "default")
        XCTAssertTrue(agent.isDefault)
        XCTAssertTrue(agent.hasEnv)
        XCTAssertEqual(agent.metaSummary, "未指定模型 · deepseek · 5 个技能")

        let mcpJSON = """
        {
          "name": "github",
          "enabled": true,
          "enabled_override": true,
          "transport": "http",
          "url": "https://mcp.example.com/sse",
          "command": null,
          "has_env": false,
          "has_headers": true,
          "tools_include": ["a", "b"],
          "tools_exclude": ["c"]
        }
        """.data(using: .utf8)!
        let server = try JSONDecoder().decode(MCPServerInfo.self, from: mcpJSON)
        XCTAssertEqual(server.connectionSummary.text, "https://mcp.example.com/sse")
        XCTAssertTrue(server.connectionSummary.isURL)
        XCTAssertEqual(server.toolsFilterSummary, "包含 2 / 排除 1 个工具")
    }

    // MARK: - N-04 & N-05: Memory § parsing, Beijing time, write body & response decoding

    func testMemoryEntryParserSplitAndJoinAndBeijingTime() {
        let raw = "\n  第一条事实\n多行说明  \n§\n\n第二条事实\n§\n   \n"
        let entries = MemoryEntryParser.split(raw)
        XCTAssertEqual(entries, ["第一条事实\n多行说明", "第二条事实"])

        let rejoined = MemoryEntryParser.join(entries)
        XCTAssertEqual(rejoined, "第一条事实\n多行说明\n§\n第二条事实")
        XCTAssertFalse(rejoined.hasPrefix("\n"))
        XCTAssertFalse(rejoined.hasSuffix("\n"))

        // 2026-01-01 00:00:00 UTC == 2026-01-01 08:00 Beijing Time
        XCTAssertEqual(MemoryEntryParser.formatBeijingTime(1767225600), "2026-01-01 08:00")
    }

    func testMemoryWriteRequestShapes() throws {
        let patchData = try HermesClient.encodeMemoryWriteBody(
            target: .memory,
            action: .patch,
            content: "新条目内容",
            oldText: "旧条目完整原文"
        )
        let patchObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: patchData) as? [String: Any])
        XCTAssertEqual(patchObj["target"] as? String, "memory")
        XCTAssertEqual(patchObj["action"] as? String, "patch")
        XCTAssertEqual(patchObj["content"] as? String, "新条目内容")
        XCTAssertEqual(patchObj["old_text"] as? String, "旧条目完整原文")

        let removeData = try HermesClient.encodeMemoryWriteBody(
            target: .user,
            action: .remove,
            content: nil,
            oldText: "待删除条目"
        )
        let removeObj = try XCTUnwrap(try JSONSerialization.jsonObject(with: removeData) as? [String: Any])
        XCTAssertEqual(removeObj["target"] as? String, "user")
        XCTAssertEqual(removeObj["action"] as? String, "remove")
        XCTAssertEqual(removeObj["old_text"] as? String, "待删除条目")
        XCTAssertNil(removeObj["content"])
    }

    func testMemoryWriteResponseDecodingAllStatuses() {
        // 200 success
        let okData = #"{"ok":true,"result":{"success":true}}"#.data(using: .utf8)!
        if case let .success(outcome) = HermesClient.decodeMemoryWriteResponse(status: 200, data: okData) {
            XCTAssertTrue(outcome.ok)
        } else {
            XCTFail("Expected 200 success")
        }

        // 400 business error
        let bizData = #"{"ok":false,"result":{"success":false,"error":"Memory entry exceeds 2200 char limit"}}"#.data(using: .utf8)!
        if case let .failure(.server(status, message)) = HermesClient.decodeMemoryWriteResponse(status: 400, data: bizData) {
            XCTAssertEqual(status, 400)
            XCTAssertEqual(message, "Memory entry exceeds 2200 char limit")
        } else {
            XCTFail("Expected 400 business failure")
        }

        // 400 standard envelope error
        let paramData = #"{"error":{"message":"invalid target","type":"invalid_request_error"}}"#.data(using: .utf8)!
        if case let .failure(.server(status, message)) = HermesClient.decodeMemoryWriteResponse(status: 400, data: paramData) {
            XCTAssertEqual(status, 400)
            XCTAssertEqual(message, "invalid target")
        } else {
            XCTFail("Expected 400 standard envelope failure")
        }

        // 401 unauthorized
        if case let .failure(.server(status, _)) = HermesClient.decodeMemoryWriteResponse(status: 401, data: Data()) {
            XCTAssertEqual(status, 401)
        } else {
            XCTFail("Expected 401 unauthorized failure")
        }
    }
}
