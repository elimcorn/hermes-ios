import SwiftUI
import XCTest
@testable import HermesPanel

final class PanelTestsV129: XCTestCase {

    // MARK: - F-02: Abbreviated token formatting & cache hit ratio

    func testAbbreviatedTokenFormatting() {
        XCTAssertEqual(ContextLimits.abbreviated(0), "0")
        XCTAssertEqual(ContextLimits.abbreviated(850), "850")
        XCTAssertEqual(ContextLimits.abbreviated(1_000), "1k")
        XCTAssertEqual(ContextLimits.abbreviated(12_340), "12.3k")
        XCTAssertEqual(ContextLimits.abbreviated(128_400), "128k")
        XCTAssertEqual(ContextLimits.abbreviated(1_000_000), "1M")
        XCTAssertEqual(ContextLimits.abbreviated(1_250_000), "1.3M")
    }

    func testRunUsageCacheTokenDecoding() throws {
        let json = """
        {
          "input_tokens": 6000,
          "output_tokens": 1200,
          "total_tokens": 7200,
          "cache_read_tokens": 10000,
          "cache_write_tokens": 3200,
          "reasoning_tokens": 450
        }
        """.data(using: .utf8)!
        let usage = try JSONDecoder().decode(RunUsage.self, from: json)
        XCTAssertEqual(usage.inputTokens, 6000)
        XCTAssertEqual(usage.outputTokens, 1200)
        XCTAssertEqual(usage.cacheReadTokens, 10000)
        XCTAssertEqual(usage.cacheWriteTokens, 3200)
        XCTAssertEqual(usage.reasoningTokens, 450)
    }

    func testContextBreakdownCacheHitPercent() {
        let withCache = ContextBreakdown(
            systemEstimate: 1200,
            historyEstimate: 4000,
            attachmentsEstimate: 0,
            draftEstimate: 100,
            limit: 200_000,
            actualPromptTokens: 6_000,
            actualCompletionTokens: 1_000,
            actualCacheReadTokens: 10_000,
            actualCacheWriteTokens: 3_200
        )
        XCTAssertEqual(withCache.cacheHitText, "62.5%")

        let withoutCache = ContextBreakdown(
            systemEstimate: 1200,
            historyEstimate: 4000,
            attachmentsEstimate: 0,
            draftEstimate: 0,
            limit: 200_000,
            actualPromptTokens: 6_000,
            actualCompletionTokens: 1_000
        )
        XCTAssertNil(withoutCache.cacheHitPercent)
        XCTAssertEqual(withoutCache.cacheHitText, "—")
    }

    // MARK: - F-07: Server media path inline parsing

    func testServerMediaPathParsing() {
        let bare = MarkdownBlocks.parse("/v1/media/abc123.png")
        XCTAssertEqual(bare.count, 1)
        if case let .image(source, _) = bare[0].kind {
            XCTAssertEqual(source, .url("/v1/media/abc123.png"))
        } else {
            XCTFail("Expected image block for bare /v1/media path")
        }

        let fullLink = MarkdownBlocks.parse("[查看图片](https://hermes.example.com/v1/media/xyz999.jpg)")
        XCTAssertEqual(fullLink.count, 1)
        if case let .image(source, alt) = fullLink[0].kind {
            XCTAssertEqual(source, .url("https://hermes.example.com/v1/media/xyz999.jpg"))
            XCTAssertEqual(alt, "查看图片")
        } else {
            XCTFail("Expected image block for full /v1/media URL link")
        }
    }

    // MARK: - C-06 & C-19: ServerSession extended decoding & UsageStats aggregation

    func testServerSessionExtendedDecodingAndStats() throws {
        let now = Date().timeIntervalSince1970
        let json = """
        {
          "id": "sess-1",
          "source": "telegram",
          "model": "claude-sonnet-4",
          "title": "部署讨论",
          "last_active": \(now),
          "pinned": true,
          "model_locked": true,
          "input_tokens": 12000,
          "output_tokens": 3000,
          "cache_read_tokens": 8000,
          "cache_write_tokens": 1500,
          "reasoning_tokens": 500,
          "estimated_cost_usd": 0.42,
          "api_call_count": 6,
          "match": { "snippet": "命中关键内容" }
        }
        """.data(using: .utf8)!
        let session = try JSONDecoder().decode(ServerSession.self, from: json)
        XCTAssertEqual(session.pinned, true)
        XCTAssertEqual(session.modelLocked, true)
        XCTAssertEqual(session.inputTokens, 12000)
        XCTAssertEqual(session.cacheReadTokens, 8000)
        XCTAssertEqual(session.estimatedCostUSD, 0.42)
        XCTAssertEqual(session.apiCallCount, 6)
        XCTAssertEqual(session.matchSnippet, "命中关键内容")

        let stats = UsageStatsView.aggregateServer(sessions: [session], range: .today)
        XCTAssertEqual(stats.sessionCount, 1)
        XCTAssertEqual(stats.inputTokens, 12000)
        XCTAssertEqual(stats.outputTokens, 3000)
        XCTAssertEqual(stats.cacheHitText, "40.0%")
        XCTAssertEqual(stats.costText, "$0.42")
        XCTAssertEqual(stats.apiCallCount, 6)
        XCTAssertEqual(stats.topModels.first?.model, "claude-sonnet-4")
    }

    // MARK: - C-07: ConversationExport Markdown, JSON & Filename

    func testConversationExportJSONAndFilename() throws {
        var conv = Conversation(title: "测试/导出:标题")
        conv.messages = [
            ChatMessage(role: .user, text: "你好"),
            ChatMessage(role: .assistant, text: "世界")
        ]
        let md = ConversationExport.markdown(for: conv)
        XCTAssertTrue(md.contains("# 测试/导出:标题"))
        XCTAssertTrue(md.contains("你好"))
        XCTAssertTrue(md.contains("世界"))

        let jsonData = try XCTUnwrap(ConversationExport.json(for: conv))
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(obj["title"] as? String, "测试/导出:标题")
        let msgs = try XCTUnwrap(obj["messages"] as? [[String: Any]])
        XCTAssertEqual(msgs.count, 2)

        let fname = ConversationExport.filename(for: conv, ext: "md", date: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertFalse(fname.contains("/"))
        XCTAssertFalse(fname.contains(":"))
        XCTAssertTrue(fname.hasSuffix(".md"))
    }

    // MARK: - C-08, C-15, C-17: PersistedState round-trip

    func testPersistedStateV129RoundTrip() throws {
        let tpl = PromptTemplate(title: "总结", content: "请用三点总结以下内容：", sortOrder: 0)
        let fav = FavoriteMessage(conversationID: "c1", conversationTitle: "工作", messageID: "m1", role: .assistant, snippet: "关键结论")
        let state = PersistedState(
            conversations: [],
            models: [],
            serverURL: "https://example.com",
            selectedID: nil,
            appearance: AppAppearance.oledBlack.rawValue,
            modelHealth: nil,
            defaultModelID: nil,
            modelOrder: nil,
            promptTemplates: [tpl],
            favorites: [fav],
            chatFontScale: ChatFontScale.large.rawValue
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        let decoded = try XCTUnwrap(Persistence.decode(data))
        XCTAssertEqual(decoded.appearance, "oledBlack")
        XCTAssertEqual(decoded.chatFontScale, "large")
        XCTAssertEqual(decoded.promptTemplates?.first?.title, "总结")
        XCTAssertEqual(decoded.favorites?.first?.snippet, "关键结论")
    }

    // MARK: - C-16: Lightweight syntax highlighting

    func testCodeHighlighterProducesAttributedText() {
        let swiftOut = CodeHighlighter.highlight("let x = 42 // comment\nlet s = \"hi\"", language: "swift")
        XCTAssertEqual(String(swiftOut.characters), "let x = 42 // comment\nlet s = \"hi\"")

        let pyOut = CodeHighlighter.highlight("def foo(n):\n    return n + 1 # inc", language: "python")
        XCTAssertEqual(String(pyOut.characters), "def foo(n):\n    return n + 1 # inc")

        let jsonOut = CodeHighlighter.highlight("{\"ok\": true, \"n\": 3}", language: "json")
        XCTAssertEqual(String(jsonOut.characters), "{\"ok\": true, \"n\": 3}")
    }

    // MARK: - C-09: Media attachment classification

    func testMediaAttachmentClassification() {
        let okVideo = AttachmentPrep.classifyMedia(name: "clip.mp4", data: Data(repeating: 0x01, count: 1024), kind: .video)
        XCTAssertEqual(okVideo.attachment?.kind, .video)
        XCTAssertNil(okVideo.warning)

        let emptyAudio = AttachmentPrep.classifyMedia(name: "empty.m4a", data: Data(), kind: .audio)
        XCTAssertNil(emptyAudio.attachment)
        XCTAssertNotNil(emptyAudio.warning)

        let oversizedAudio = AttachmentPrep.classifyMedia(name: "huge.m4a", data: Data(repeating: 0x02, count: AttachmentPrep.maxAudioBytes + 1), kind: .audio)
        XCTAssertNil(oversizedAudio.attachment)
        XCTAssertNotNil(oversizedAudio.warning)
    }

    // MARK: - C-11 / C-12: AppGroupStore snapshot & pending share round-trip

    func testAppGroupSnapshotAndShareRoundTrip() {
        let item = AppGroupStore.ConversationSummary(id: "conv-1", title: "测试对话", preview: "最新消息预览", updatedAt: Date(), isServer: false)
        let snap = AppGroupStore.WidgetSnapshot(
            updatedAt: Date(),
            recentConversations: [item],
            activeRunCount: 1,
            lastJobName: "每日简报",
            lastJobStatus: "success",
            lastJobNextRun: "明天 08:00",
            hidePreviews: false
        )
        AppGroupStore.saveSnapshot(snap)
        let loaded = AppGroupStore.loadSnapshot()
        XCTAssertEqual(loaded.recentConversations.first?.id, "conv-1")
        XCTAssertEqual(loaded.lastJobName, "每日简报")
        XCTAssertEqual(loaded.activeRunCount, 1)

        let share = AppGroupStore.PendingSharePayload(
            text: "分享内容",
            urlString: "https://example.com",
            imageBase64: nil,
            imageName: nil,
            targetConversationID: "conv-1"
        )
        AppGroupStore.savePendingShare(share)
        let consumed = AppGroupStore.consumePendingShare()
        XCTAssertEqual(consumed?.text, "分享内容")
        XCTAssertEqual(consumed?.urlString, "https://example.com")
        XCTAssertEqual(consumed?.targetConversationID, "conv-1")
        XCTAssertNil(AppGroupStore.consumePendingShare())
    }

    // MARK: - C-13: Notification dedup & 80-char preview summary

    func testNotificationDedupAndSummary() {
        let runID = "run-dedup-\(UUID().uuidString)"
        XCTAssertTrue(LocalNotifications.shouldNotify(runID: runID))
        XCTAssertFalse(LocalNotifications.shouldNotify(runID: runID))

        let longText = String(repeating: "测", count: 120)
        let summary = LocalNotifications.summaryBody(from: longText, showPreview: true)
        XCTAssertTrue(summary.count <= 81)
        XCTAssertTrue(summary.hasSuffix("…"))

        let hidden = LocalNotifications.summaryBody(from: longText, showPreview: false)
        XCTAssertEqual(hidden, "有一条新回复")
    }

    // MARK: - C-14: Backend tag color parsing

    func testBackendTagColorParsing() {
        XCTAssertEqual(Theme.tagColor(hex: "#3B82F6"), Color(hex: 0x3B82F6))
        XCTAssertEqual(Theme.tagColor(hex: "10B981"), Color(hex: 0x10B981))
        XCTAssertEqual(Theme.tagColor(hex: nil), Theme.brandAccent)
        XCTAssertEqual(Theme.tagColor(hex: "invalid"), Theme.brandAccent)
    }

    // MARK: - C-18: Server session offline cache (100-msg cap & LRU eviction)

    func testServerSessionOfflineCacheRoundTripAndCap() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ServerSessionCacheTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let cache = ServerSessionCache(rootDirectory: tempDir)
        let backendID = "test-backend"
        let session = ServerSession(
            id: "s-1",
            source: "telegram",
            model: "claude-sonnet-4",
            title: "缓存测试",
            lastActive: Date().timeIntervalSince1970,
            messageCount: 120
        )
        cache.saveSessions([session], backendID: backendID)
        let loadedSessions = cache.loadSessions(backendID: backendID)
        XCTAssertEqual(loadedSessions?.count, 1)
        XCTAssertEqual(loadedSessions?.first?.title, "缓存测试")

        let messages = (0..<125).map { i in
            ChatMessage(role: i % 2 == 0 ? .user : .assistant, text: "消息 \(i)")
        }
        cache.saveMessages(messages, backendID: backendID, sessionID: "s-1")
        let loadedMessages = cache.loadMessages(backendID: backendID, sessionID: "s-1")
        XCTAssertEqual(loadedMessages?.count, ServerSessionCache.maxMessagesPerSession)
        XCTAssertEqual(loadedMessages?.first?.text, "消息 25")
        XCTAssertEqual(loadedMessages?.last?.text, "消息 124")

        cache.evictIfNeeded(maxBytes: 1)
        XCTAssertEqual(cache.totalBytes(), 0)
    }
}
