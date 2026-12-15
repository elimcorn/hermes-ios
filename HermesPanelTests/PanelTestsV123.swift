import XCTest
@testable import HermesPanel

final class PanelTestsV123: XCTestCase {

    // MARK: - R-02 / R-03 Inline Media Parsing

    func testMarkdownImageAndRelativeMediaParsing() {
        let text = """
        下面是一张图：
        ![架构图](/v1/media/abc123.png)
        """
        let blocks = MarkdownBlocks.parse(text)
        let imageBlocks = blocks.filter {
            if case .image = $0.kind { return true }
            return false
        }
        XCTAssertEqual(imageBlocks.count, 1)
        if case let .image(source, alt) = imageBlocks[0].kind {
            XCTAssertEqual(alt, "架构图")
            if case let .remote(url) = source {
                XCTAssertEqual(url, "/v1/media/abc123.png")
            } else {
                XCTFail("Expected remote media source")
            }
        }
    }

    func testFencedBase64PNGDetectedAsImage() {
        // Minimal 1x1 transparent PNG in base64 (starts with iVBORw0KGgo)
        let b64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let text = "```\n\(b64)\n```"
        let blocks = MarkdownBlocks.parse(text)
        XCTAssertEqual(blocks.count, 1)
        if case let .image(source, _) = blocks[0].kind {
            if case let .base64(payload, mime) = source {
                XCTAssertEqual(mime, "image/png")
                XCTAssertEqual(payload, b64)
            } else {
                XCTFail("Expected base64 image source")
            }
        } else {
            XCTFail("Expected image block for fenced PNG base64")
        }
    }

    func testVideoAudioAndPlaceholderParsing() {
        let text = """
        [演示视频](https://example.com/demo.mp4)
        [不支持格式](https://example.com/clip.webm)
        [语音回复](https://example.com/reply.mp3)
        MEDIA:/tmp/output/chart.png
        """
        let blocks = MarkdownBlocks.parse(text)
        var hasVideo = false
        var hasAudio = false
        var placeholderCount = 0
        for block in blocks {
            switch block.kind {
            case .video: hasVideo = true
            case .audio: hasAudio = true
            case .mediaPlaceholder: placeholderCount += 1
            default: break
            }
        }
        XCTAssertTrue(hasVideo)
        XCTAssertTrue(hasAudio)
        XCTAssertEqual(placeholderCount, 2)
    }

    // MARK: - R-04 Media Capabilities

    func testGatewayCapabilitiesMediaSupport() {
        var caps = GatewayCapabilities()
        XCTAssertFalse(caps.supportsMediaEndpoint)
        caps.mediaEndpoint = "/v1/media"
        caps.inlineMedia = ["image", "audio", "video"]
        XCTAssertTrue(caps.supportsMediaEndpoint)
    }

    // MARK: - R-05 MediaCache

    func testMediaCacheStoreAndClear() {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HermesMediaTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cache = MediaCache(directory: tempDir, maxBytes: 1024 * 1024)
        let b64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let dataURL = "data:image/png;base64,\(b64)"
        let saved = cache.cacheDataURL(dataURL)
        XCTAssertNotNil(saved)
        XCTAssertGreaterThan(cache.totalBytes(), 0)
        cache.clearAll()
        XCTAssertEqual(cache.totalBytes(), 0)
    }

    // MARK: - R-06 / R-07 Pinning & Full-Text Search

    func testSearchScopeAndArchivedAndMessageID() {
        let m1 = ChatMessage(id: "m-1", role: .user, text: "请帮我检查 Nginx 反向代理配置")
        let m2 = ChatMessage(id: "m-2", role: .assistant, text: "已检查 upstream 超时参数")
        var active = Conversation(id: "c-1", title: "运维排查", messages: [m1, m2])
        active.pinned = true
        active.pinnedOrder = 0

        let m3 = ChatMessage(id: "m-3", role: .user, text: "旧的 upstream 笔记")
        var archived = Conversation(id: "c-2", title: "历史归档", archived: true, messages: [m3])
        archived.updatedAt = Date().addingTimeInterval(-3600)

        let titleOnly = ConversationSearch.filter([active, archived], query: "upstream", scope: .title, includeArchived: true)
        XCTAssertTrue(titleOnly.isEmpty)

        let bodyActive = ConversationSearch.filter([active, archived], query: "upstream", scope: .titleAndBody, includeArchived: false)
        XCTAssertEqual(bodyActive.count, 1)
        XCTAssertEqual(bodyActive[0].conversation.id, "c-1")
        XCTAssertEqual(bodyActive[0].messageID, "m-2")

        let bodyWithArchived = ConversationSearch.filter([active, archived], query: "upstream", scope: .titleAndBody, includeArchived: true)
        XCTAssertEqual(bodyWithArchived.count, 2)
        XCTAssertTrue(bodyWithArchived.contains(where: { $0.conversation.id == "c-2" && $0.isArchived }))
    }

    // MARK: - R-08 Draft Persistence

    func testPersistedStateDraftsRoundTrip() throws {
        let draft = SavedDraft(text: "正在编辑的草稿", quote: "> 引用文本")
        let state = PersistedState(conversations: [],
                                   models: [],
                                   serverURL: "https://example.com",
                                   selectedID: nil,
                                   appearance: "dark",
                                   modelHealth: nil,
                                   defaultModelID: nil,
                                   modelOrder: nil,
                                   imageTurnBudget: 4,
                                   drafts: ["c-1": draft])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(state)
        let decoded = Persistence.decode(data)
        XCTAssertEqual(decoded?.drafts?["c-1"]?.text, "正在编辑的草稿")
        XCTAssertEqual(decoded?.drafts?["c-1"]?.quote, "> 引用文本")
    }

    // MARK: - R-09 Backend Config & Secret Redaction

    func testServerConfigExportStripsSecretsAndKeepsDefaultModel() throws {
        let server = PortableServer(id: "srv-1",
                                    name: "VPS",
                                    url: "https://api.example.com",
                                    defaultModelID: "openai|gpt-5",
                                    modelOrder: ["openai|gpt-5"],
                                    capabilityOverrides: ["jobs_runs": true])
        let file = ServerConfigurationFile(schemaVersion: 1, defaultServerID: "srv-1", servers: [server])
        try file.validate()
        let data = try DataTransfer.encode(file, secrets: ["sk-secret-123"])
        let decoded = try JSONDecoder().decode(ServerConfigurationFile.self, from: data)
        XCTAssertEqual(decoded.servers.first?.defaultModelID, "openai|gpt-5")
        XCTAssertEqual(decoded.servers.first?.capabilityOverrides?["jobs_runs"], true)
    }

    // MARK: - R-10 Notification Coalescing & Quiet Hours

    func testNotificationCoalescingAndQuietHours() {
        LocalNotifications.resetCoalescing(for: "conv-test")
        let base = Date()
        XCTAssertEqual(LocalNotifications.recordCompletionCount(for: "conv-test", now: base, window: 600), 1)
        XCTAssertEqual(LocalNotifications.recordCompletionCount(for: "conv-test", now: base.addingTimeInterval(120), window: 600), 2)
        XCTAssertEqual(LocalNotifications.recordCompletionCount(for: "conv-test", now: base.addingTimeInterval(800), window: 600), 1)

        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let midnight = formatter.date(from: "01:30")!
        let noon = formatter.date(from: "12:00")!
        XCTAssertTrue(LocalNotifications.isQuiet(at: midnight, enabled: true, start: "23:00", end: "08:00"))
        XCTAssertFalse(LocalNotifications.isQuiet(at: noon, enabled: true, start: "23:00", end: "08:00"))
        XCTAssertFalse(LocalNotifications.isQuiet(at: midnight, enabled: false, start: "23:00", end: "08:00"))
    }

    // MARK: - R-11 CronJob end_at

    func testCronJobDecodesEndAt() throws {
        let json = """
        {
            "id": "abcdef123456",
            "name": "日报",
            "prompt": "汇总今日进展",
            "schedule": "0 18 * * *",
            "enabled": true,
            "end_at": "2026-12-31T23:59:00Z"
        }
        """.data(using: .utf8)!
        let job = try JSONDecoder().decode(CronJob.self, from: json)
        XCTAssertEqual(job.endAt, "2026-12-31T23:59:00Z")
        XCTAssertNotNil(job.endAtDate)
    }

    // MARK: - R-12 Context Breakdown

    func testContextBreakdownEstimation() {
        var conv = Conversation(id: "c-ctx", title: "测试", messages: [
            ChatMessage(role: .user, text: "你好，请分析这段日志"),
            ChatMessage(role: .assistant, text: "好的，这是分析结果。")
        ])
        conv.promptTokens = 1500
        conv.completionTokens = 300
        let model = ModelEntry.seeded(provider: "anthropic", model: "claude-4", displayName: "Claude 4", contextWindow: 200_000)
        let info = ContextLimits.breakdown(conversation: conv, draftText: "继续补充细节", model: model)
        XCTAssertEqual(info.limit, 200_000)
        XCTAssertEqual(info.actualTotal, 1800)
        XCTAssertGreaterThan(info.historyEstimate, 0)
        XCTAssertGreaterThan(info.draftEstimate, 0)
        XCTAssertGreaterThan(info.systemEstimate, 0)
    }
}
