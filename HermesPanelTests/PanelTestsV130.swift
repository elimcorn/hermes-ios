import XCTest
@testable import HermesPanel

final class PanelTestsV130: XCTestCase {

    // MARK: - N-02 (B-04): Appearance migration from deprecated oledBlack

    func testAppearanceMigrationFromOledBlackToSystem() {
        XCTAssertEqual(AppAppearance.migrated(from: "oledBlack"), .system)
        XCTAssertEqual(AppAppearance.migrated(from: "dark"), .dark)
        XCTAssertEqual(AppAppearance.migrated(from: "light"), .light)
        XCTAssertEqual(AppAppearance.migrated(from: nil), .system)
        XCTAssertFalse(AppAppearance.allCases.map(\.rawValue).contains("oledBlack"))
    }

    // MARK: - N-04 (B-06): SSEParser cache_read_tokens & cache_write_tokens

    func testSSEParserExtractsCacheTokens() {
        var parser = SSEParser()
        let frame = """
        data: {"model":"claude-sonnet-4","usage":{"prompt_tokens":1200,"completion_tokens":300,"cache_read_tokens":4800,"cache_write_tokens":600,"reasoning_tokens":150}}

        """
        let events = parser.feed(frame)
        XCTAssertTrue(events.contains(.served("claude-sonnet-4")))
        XCTAssertTrue(events.contains(.usage(prompt: 1200, completion: 300, cacheRead: 4800, cacheWrite: 600, reasoning: 150)))
    }

    // MARK: - N-05 (B-07): reasoning_efforts decoding & DeepSeek context fallback

    func testModelCapabilitiesReasoningEffortsAndDeepSeekFallback() throws {
        let json = """
        {
          "fast": true,
          "reasoning": true,
          "context_window": 131072,
          "reasoning_efforts": ["low", "medium", "high"]
        }
        """.data(using: .utf8)!
        let caps = try JSONDecoder().decode(ModelCapabilities.self, from: json)
        XCTAssertEqual(caps.fast, true)
        XCTAssertEqual(caps.reasoning, true)
        XCTAssertEqual(caps.contextWindow, 131_072)
        XCTAssertEqual(caps.reasoningEfforts, ["low", "medium", "high"])

        XCTAssertEqual(ContextLimits.limit(forModel: "deepseek-chat"), 131_072)
        XCTAssertEqual(ContextLimits.limit(forModel: "gemini-2.5-pro"), 1_048_576)
    }

    // MARK: - N-07 (B-09): Model picker horizontal anchor clamping

    @MainActor
    func testModelPickerClampedX() {
        // Left edge clamp
        XCTAssertEqual(ChatView.clampedPickerX(pillMidX: 30, pickerWidth: 220, containerWidth: 390, margin: 10), 10)
        // Center alignment
        XCTAssertEqual(ChatView.clampedPickerX(pillMidX: 195, pickerWidth: 200, containerWidth: 390, margin: 10), 95)
        // Right edge clamp
        XCTAssertEqual(ChatView.clampedPickerX(pillMidX: 380, pickerWidth: 220, containerWidth: 390, margin: 10), 160)
    }

    // MARK: - N-09 / N-14: Conversation overrides & folder persistence

    func testConversationSettingsAndFolderRoundTrip() throws {
        var conv = Conversation(title: "工作讨论")
        conv.systemPrompt = "请保持简洁"
        conv.temperature = 0.4
        conv.maxTokens = 2048
        conv.reasoningEffort = "high"
        conv.folderName = "项目"
        conv.tags = ["Swift", "iOS"]

        let state = PersistedState(
            conversations: [conv],
            models: [],
            serverURL: "https://example.com",
            selectedID: conv.id,
            appearance: AppAppearance.system.rawValue,
            modelHealth: nil,
            defaultModelID: nil,
            modelOrder: nil,
            conversationFolders: ["项目", "学习"]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        let decoded = try XCTUnwrap(Persistence.decode(data))
        XCTAssertEqual(decoded.conversationFolders, ["项目", "学习"])
        let dc = try XCTUnwrap(decoded.conversations.first)
        XCTAssertEqual(dc.systemPrompt, "请保持简洁")
        XCTAssertEqual(dc.temperature, 0.4)
        XCTAssertEqual(dc.maxTokens, 2048)
        XCTAssertEqual(dc.reasoningEffort, "high")
        XCTAssertEqual(dc.folderName, "项目")
    }

    // MARK: - N-16 / N-17 / N-21: Idempotency key, update comparison & PDF export

    @MainActor
    func testQueueIdempotencyUpdateCheckAndPDFExport() throws {
        let q = QueuedMessage(conversationID: "c1", text: "离线消息", idempotencyKey: "idem-123")
        XCTAssertEqual(q.idempotencyKey, "idem-123")

        XCTAssertTrue(UpdateChecker.isNewer(manifestBuild: 46, currentBuild: 45))
        XCTAssertFalse(UpdateChecker.isNewer(manifestBuild: 45, currentBuild: 45))
        XCTAssertEqual(UpdateChecker.manifestURLString, "https://dl.lcorn.top:8443/version.json")

        var conv = Conversation(title: "PDF 测试")
        conv.messages = [
            ChatMessage(role: .user, text: "写一段 Swift 代码"),
            ChatMessage(role: .assistant, text: "```swift\nprint(\"hello\")\n```")
        ]
        let pdfData = ConversationExport.pdf(for: conv, includeTools: false)
        XCTAssertGreaterThan(pdfData.count, 500)
        XCTAssertEqual(String(data: pdfData.prefix(4), encoding: .ascii), "%PDF")
    }
}
