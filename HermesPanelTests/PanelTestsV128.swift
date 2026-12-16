import XCTest
@testable import HermesPanel

final class PanelTestsV128: XCTestCase {

    // MARK: - C-04: Capabilities, Skill Detail & Config Encoding

    func testCapabilities128FlagsAndEndpoints() throws {
        let json = """
        {
          "version": "1.28.0",
          "features": {
            "skills_api": true,
            "skills_write": true,
            "skills_config_write": true,
            "mcp_probe": true
          },
          "endpoints": {
            "skill_detail": { "method": "GET", "path": "/v1/skills/{skill_name}" },
            "skill_config_write": { "method": "PATCH", "path": "/v1/skills/{skill_name}" },
            "mcp_probe": { "method": "POST", "path": "/v1/mcp/servers/{server_name}/probe" }
          }
        }
        """
        let parsed = try XCTUnwrap(GatewayCapabilities.parse(from: Data(json.utf8)))
        XCTAssertTrue(parsed.capabilities.skillsConfigWrite)
        XCTAssertTrue(parsed.capabilities.mcpProbe)
        XCTAssertEqual(
            parsed.capabilities.endpointPath(for: "mcp_probe",
                                             default: "/v1/mcp/servers/{server_name}/probe",
                                             substituting: ["{server_name}": "my srv"]),
            "/v1/mcp/servers/my%20srv/probe"
        )
    }

    func testSkillDetailDecodingAndSecretMasking() {
        let json = Data("""
        {
          "ok": true,
          "skill": {
            "name": "weather",
            "description": "天气查询",
            "enabled": true,
            "essential": false,
            "source": "user",
            "enabled_source": "default",
            "config_vars": [
              {"key": "units", "description": "温度单位", "default": "metric", "prompt": "单位"},
              {"key": "api_key", "description": "密钥", "default": null, "prompt": "API Key"}
            ],
            "config": {
              "units": {"value": "imperial", "is_default": false, "is_secret": false, "has_value": true},
              "api_key": {"value": "SHOULD_BE_IGNORED", "is_default": false, "is_secret": true, "has_value": true}
            }
          }
        }
        """.utf8)
        if case let .success(detail) = HermesClient.decodeSkillDetailResponse(status: 200, data: json) {
            XCTAssertEqual(detail.name, "weather")
            XCTAssertEqual(detail.configVars.count, 2)
            XCTAssertEqual(detail.config["units"]?.value, .string("imperial"))
            XCTAssertEqual(detail.config["api_key"]?.isSecret, true)
            XCTAssertEqual(detail.config["api_key"]?.value, .null)
            XCTAssertEqual(detail.config["api_key"]?.hasValue, true)
        } else {
            XCTFail("Expected skill detail decode success")
        }
    }

    func testEncodeSkillConfigUpdateBodyWithNullReset() throws {
        let data = try HermesClient.encodeSkillConfigUpdateBody(
            enabled: nil,
            config: [
                "units": .string("metric"),
                "retries": .int(3),
                "verbose": .bool(true),
                "output_dir": .null
            ]
        )
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(obj["enabled"])
        let cfg = try XCTUnwrap(obj["config"] as? [String: Any])
        XCTAssertEqual(cfg["units"] as? String, "metric")
        XCTAssertEqual(cfg["retries"] as? Int, 3)
        XCTAssertEqual(cfg["verbose"] as? Bool, true)
        XCTAssertTrue(cfg["output_dir"] is NSNull)
    }

    // MARK: - C-05: MCP Probe Decoding

    func testDecodeMCPProbeReachableAndTimeout() {
        let okData = Data("""
        {
          "ok": true, "name": "fs", "transport": "stdio", "enabled": true,
          "reachable": true, "latency_ms": 812, "tool_count": 2,
          "tools": [{"name": "read_file", "description": "Read a file"}, {"name": "list_dir"}],
          "error": null
        }
        """.utf8)
        if case let .success(res) = HermesClient.decodeMCPProbeResponse(status: 200, data: okData, fallbackName: "fs") {
            XCTAssertTrue(res.reachable)
            XCTAssertEqual(res.latencyMs, 812)
            XCTAssertEqual(res.toolCount, 2)
            XCTAssertEqual(res.tools.map(\.name), ["read_file", "list_dir"])
        } else {
            XCTFail("Expected reachable probe result")
        }

        let failData = Data("""
        {
          "ok": true, "name": "remote", "transport": "http", "enabled": true,
          "reachable": false, "latency_ms": 5001, "tool_count": 0, "tools": [],
          "error": {"message": "连接超时（5000ms）", "type": "timeout"}
        }
        """.utf8)
        if case let .success(res) = HermesClient.decodeMCPProbeResponse(status: 200, data: failData, fallbackName: "remote") {
            XCTAssertFalse(res.reachable)
            XCTAssertEqual(res.errorType, "timeout")
            XCTAssertEqual(res.errorMessage, "连接超时（5000ms）")
        } else {
            XCTFail("Expected unreachable probe result")
        }
    }

    // MARK: - C-06: Multi-image Batch Size Validation

    func testImageBatchSizeValidation() {
        let small = [
            ChatAttachment(name: "图片 1.jpg", kind: .image, data: Data(count: 1_000_000)),
            ChatAttachment(name: "图片 2.jpg", kind: .image, data: Data(count: 1_500_000))
        ]
        XCTAssertNil(ImagePrep.validateBatchSize(small))

        let oversized = [
            ChatAttachment(name: "图片 1.jpg", kind: .image, data: Data(count: 3_000_000)),
            ChatAttachment(name: "图片 2.jpg", kind: .image, data: Data(count: 2_600_000))
        ]
        let err = ImagePrep.validateBatchSize(oversized)
        XCTAssertNotNil(err)
        XCTAssertTrue(err?.contains("图片 1.jpg") == true)
    }

    // MARK: - C-07: Offline Queue Persistence & Retry Cap

    func testOfflineQueuePersistenceAndFailureCap() throws {
        var item = QueuedMessage(conversationID: "conv-1", text: "离线测试消息")
        item = AppStore.recordQueueFailure(for: item, error: "timeout")
        XCTAssertFalse(item.failed)
        item = AppStore.recordQueueFailure(for: item, error: "timeout")
        XCTAssertFalse(item.failed)
        item = AppStore.recordQueueFailure(for: item, error: "timeout")
        XCTAssertTrue(item.failed)
        XCTAssertEqual(item.retryCount, 3)

        let state = PersistedState(
            conversations: [],
            models: [],
            serverURL: "https://example.com",
            selectedID: nil,
            appearance: "dark",
            modelHealth: nil,
            defaultModelID: nil,
            modelOrder: nil,
            queuedMessages: [item]
        )
        let data = try JSONEncoder().encode(state)
        let decoded = try XCTUnwrap(Persistence.decode(data))
        XCTAssertEqual(decoded.queuedMessages?.count, 1)
        XCTAssertEqual(decoded.queuedMessages?.first?.text, "离线测试消息")
        XCTAssertEqual(decoded.queuedMessages?.first?.failed, true)
    }

    // MARK: - C-08: Long Conversation Pagination

    func testChatPaginationWindowAndExpansion() {
        XCTAssertEqual(ChatPagination.windowRange(totalCount: 50, visibleCount: 80), 0..<50)
        XCTAssertEqual(ChatPagination.windowRange(totalCount: 200, visibleCount: 80), 0..<200)
        XCTAssertEqual(ChatPagination.windowRange(totalCount: 300, visibleCount: 80), 220..<300)
        let expanded = ChatPagination.expandedVisibleCount(totalCount: 300, currentVisible: 80, targetIndex: 100)
        XCTAssertEqual(expanded, 200)
        XCTAssertEqual(ChatPagination.windowRange(totalCount: 300, visibleCount: expanded), 100..<300)
    }

    // MARK: - C-11: Speech Markdown Stripping

    func testSpeechPlainTextStripsCodeAndMarkdown() {
        let md = """
        ## 标题说明
        这是 **重点** 文本，带 [链接](https://example.com) 和 `inlineCode()`。
        ```swift
        let secret = 42
        ```
        - 第一项
        ![图](https://example.com/a.png)
        """
        let plain = SpeechSpeaker.plainTextForSpeech(md)
        XCTAssertTrue(plain.contains("标题说明"))
        XCTAssertTrue(plain.contains("这是 重点 文本，带 链接"))
        XCTAssertTrue(plain.contains("第一项"))
        XCTAssertFalse(plain.contains("inlineCode"))
        XCTAssertFalse(plain.contains("let secret"))
        XCTAssertFalse(plain.contains("https://"))
    }
}
