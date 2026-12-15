import XCTest
@testable import HermesPanel

final class ContextLimitsTests: XCTestCase {
    func testUsageTextMatchesSpecFormat() {
        XCTAssertEqual(ContextLimits.usageText(used: 12400, limit: 1048576),
                       "上下文 12.4k / 1,048k · 1.2%")
    }

    func testZeroUsage() {
        XCTAssertEqual(ContextLimits.usageText(used: 0, limit: 1048576),
                       "上下文 0k / 1,048k · 0.0%")
    }

    func testKValueBoundaries() {
        XCTAssertEqual(ContextLimits.kValue(500), "0.5k")
        XCTAssertEqual(ContextLimits.kValue(99_999), "100k")
        XCTAssertEqual(ContextLimits.kValue(400_000), "400k")
    }

    func testDeepSeekContextWindow() {
        XCTAssertEqual(ContextLimits.limit(forModel: "deepseek-v4-1-flash-1017"), 1_048_576)
        XCTAssertEqual(ContextLimits.limit(forModel: "DeepSeek-V4.1-Flash"), 1_048_576)
    }

    func testUnknownModelFallsBack() {
        XCTAssertEqual(ContextLimits.limit(forModel: "some-local-model"), ContextLimits.fallback)
    }

    func testGatewayWindowWinsOverTable() {
        let entry = ModelEntry.seeded(provider: "alpha",
                                      model: "some-local-model",
                                      displayName: "Local",
                                      contextWindow: 32_000)
        XCTAssertEqual(ContextLimits.limit(for: entry), 32_000)
    }

    func testShortLimitText() {
        XCTAssertEqual(ContextLimits.limitText(forModel: "deepseek-v4-1-flash-1017"), "上下文 1,048k")
    }
}

final class ModelPricingTests: XCTestCase {
    func testSummaryFormatsInputOutputCache() {
        let pricing = ModelPricing(input: "$1.20", output: "$4.80", cache: "$0.12")
        XCTAssertEqual(pricing.summary, "输入 $1.20 · 输出 $4.80 · 缓存 $0.12")
    }

    func testFreeFlagAndFreeStrings() {
        XCTAssertEqual(ModelPricing(free: true).summary, "免费")
        XCTAssertEqual(ModelPricing(input: "free", output: "free").summary, "输入免费 · 输出免费")
        XCTAssertNil(ModelPricing(input: "?", output: "unknown").summary)
    }

    func testSpecsTextShowsContextAndPricing() {
        let entry = ModelEntry.seeded(provider: "alpha",
                                      model: "deepseek-v4-1-flash-1017",
                                      displayName: "DeepSeek V4.1",
                                      pricing: ModelPricing(input: "$0.30", output: "$1.20"))
        XCTAssertEqual(entry.specsText, "上下文 1,048k · 输入 $0.30 · 输出 $1.20")
        let plain = ModelEntry.seeded(provider: "alpha", model: "m", displayName: "M")
        XCTAssertNil(plain.specsText)
    }

    func testDecodesPerModelWindowAndPricing() throws {
        struct Response: Decodable { let providers: [ModelOptionsProvider] }
        let json = """
        {"providers":[{"slug":"wb","models":["m1","m2"],"context_window":128000,
          "capabilities":{"m1":{"fast":true,"reasoning":true,"context_window":262144}},
          "pricing":{"m1":{"input":"$1.20","output":4.8,"cache":"$0.12"},"m2":{"free":true}}}]}
        """
        let response = try JSONDecoder().decode(Response.self, from: Data(json.utf8))
        let provider = try XCTUnwrap(response.providers.first)
        XCTAssertEqual(provider.capabilities?["m1"]?.contextWindow, 262144)
        XCTAssertEqual(provider.capabilities?["m1"]?.reasoning, true)
        XCTAssertEqual(provider.pricing?["m1"]?.input, "$1.20")
        XCTAssertEqual(provider.pricing?["m1"]?.output, "$4.8")
        XCTAssertEqual(provider.pricing?["m2"]?.free, true)
        // A provider-level window still applies when the model has no override.
        XCTAssertEqual(provider.capabilities?["m2"]?.contextWindow ?? provider.contextWindow, 128000)
    }
}

final class ModelDisplayTests: XCTestCase {
    func testKnownModelNames() {
        XCTAssertEqual(ModelDisplay.pretty("deepseek-v4-1-flash-1017"), "DeepSeek V4.1")
        XCTAssertEqual(ModelDisplay.pretty("DeepSeek-V4.1-Flash"), "DeepSeek V4.1")
        XCTAssertEqual(ModelDisplay.pretty("deepseek/deepseek-v4.1-flash"), "DeepSeek V4.1")
    }

    func testLabelMatchesListFormat() {
        let entry = ModelEntry.seeded(provider: "alpha", model: "deepseek-v4-1-flash-1017", displayName: "DeepSeek V4.1")
        XCTAssertEqual(entry.label, "alpha / DeepSeek V4.1")
    }

    func testBareVersionSuffixIsNotMislabelled() {
        XCTAssertEqual(ModelDisplay.pretty("deepseek-v4-1"), "DeepSeek V4.1")
    }

    func testBadgeUsesTwoCharacters() {
        XCTAssertEqual(Conversation(title: "新对话").badge, "新对")
    }

    func testProSuffixIsNotSwallowedByBaseName() {
        XCTAssertEqual(ModelDisplay.pretty("deepseek-v4-1-pro"), "DeepSeek V4.1 Pro")
        XCTAssertEqual(ModelDisplay.pretty("deepseek-v4-pro-1024"), "DeepSeek V4 Pro")
        XCTAssertEqual(ModelDisplay.pretty("glm-5.3-flash"), "GLM-5.3 Flash")
    }
}

final class SessionKeyTests: XCTestCase {
    func testSameModelResumesSameSession() {
        let conversation = Conversation()
        XCTAssertEqual(conversation.sessionKey(for: "alpha|m1"),
                       conversation.sessionKey(for: "alpha|m1"))
    }

    func testSwitchingModelStartsNewSession() {
        let conversation = Conversation()
        XCTAssertNotEqual(conversation.sessionKey(for: "alpha|m1"),
                          conversation.sessionKey(for: "beta|m1"))
        XCTAssertNotEqual(conversation.sessionKey(for: "alpha|m1"),
                          conversation.sessionKey(for: "alpha|m2"))
    }

    func testMissingModelKeepsLegacyKey() {
        let conversation = Conversation()
        XCTAssertEqual(conversation.sessionKey(for: nil), "hermespanel-\(conversation.id)")
        XCTAssertEqual(conversation.sessionKey(for: ""), "hermespanel-\(conversation.id)")
    }

    func testDifferentConversationsDoNotCollide() {
        XCTAssertNotEqual(Conversation().sessionKey(for: "alpha|m1"),
                          Conversation().sessionKey(for: "alpha|m1"))
    }

    func testTagStaysBoundedForLongIds() {
        let tag = Conversation.sessionTag(String(repeating: "a", count: 80))
        XCTAssertLessThanOrEqual(tag.count, 25)
    }

    func testTagIsASCIIOnlyForChineseModelNames() {
        let tag = Conversation.sessionTag("深度求索-模型-一号")
        XCTAssertTrue(tag.allSatisfy { $0.isASCII && ($0.isHexDigit || $0 == "-") },
                      "unexpected header value: \(tag)")
        XCTAssertEqual(tag.count, 8, "a fully non-ASCII id must fall back to the hash alone")
    }

    func testTagUsesEightHexDigits() {
        let tag = Conversation.sessionTag("alpha|m1")
        let suffix = tag.split(separator: "-").last.map(String.init) ?? ""
        XCTAssertEqual(suffix.count, 8)
        XCTAssertTrue(suffix.allSatisfy { $0.isHexDigit })
    }
}

final class ModelOrderingTests: XCTestCase {
    private func entry(_ provider: String) -> ModelEntry {
        .seeded(provider: provider, model: "m-\(provider)", displayName: provider)
    }

    func testSavedOrderWins() {
        let entries = [entry("a"), entry("b"), entry("c")]
        let ordered = ModelOrdering.apply(["c|m-c", "a|m-a", "b|m-b"], to: entries)
        XCTAssertEqual(ordered.map { $0.provider }, ["c", "a", "b"])
    }

    func testUnknownEntriesGoLastInGatewayOrder() {
        let entries = [entry("a"), entry("fresh"), entry("b")]
        let ordered = ModelOrdering.apply(["b|m-b", "a|m-a"], to: entries)
        XCTAssertEqual(ordered.map { $0.provider }, ["b", "a", "fresh"])
    }

    func testEmptyOrderKeepsInput() {
        let entries = [entry("a"), entry("b")]
        XCTAssertEqual(ModelOrdering.apply([], to: entries).map { $0.provider }, ["a", "b"])
    }

    func testStaleIdsAreIgnored() {
        let entries = [entry("a"), entry("b")]
        let ordered = ModelOrdering.apply(["gone|m-gone", "b|m-b"], to: entries)
        XCTAssertEqual(ordered.map { $0.provider }, ["b", "a"])
    }
}

final class ModelChainTests: XCTestCase {
    private func entry(_ provider: String) -> ModelEntry {
        .seeded(provider: provider, model: "m-\(provider)", displayName: provider)
    }

    func testSelectedModelGoesFirstThenRotation() {
        let models = [entry("a"), entry("b"), entry("c"), entry("d")]
        let chain = ModelChain.ordered(models, current: models[2], isUnavailable: { _ in false })
        XCTAssertEqual(chain.map { $0.provider }, ["c", "d", "a"])
    }

    func testUnavailableModelsAreSkipped() {
        let models = [entry("a"), entry("b"), entry("c")]
        let chain = ModelChain.ordered(models, current: models[0], isUnavailable: { $0.provider == "a" })
        XCTAssertEqual(chain.map { $0.provider }, ["b", "c"])
    }

    func testFallsBackToFullRotationWhenNothingIsHealthy() {
        let models = [entry("a"), entry("b")]
        let chain = ModelChain.ordered(models, current: models[1], isUnavailable: { _ in true })
        XCTAssertEqual(chain.map { $0.provider }, ["b", "a"])
    }

    func testUnknownCurrentStartsFromTop() {
        let models = [entry("a"), entry("b")]
        let chain = ModelChain.ordered(models, current: nil, isUnavailable: { _ in false })
        XCTAssertEqual(chain.map { $0.provider }, ["a", "b"])
    }

    func testEmptyList() {
        XCTAssertTrue(ModelChain.ordered([], current: nil, isUnavailable: { _ in false }).isEmpty)
    }
}

final class SSEParserTests: XCTestCase {
    func testParsesContentKeepaliveUsageAndDone() {
        var parser = SSEParser()
        let frames = """
        data: {"choices":[{"delta":{"content":"你"}}]}

        : keepalive
        data: {"choices":[{"delta":{"content":"好"}}]}

        data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"prompt_tokens":12,"completion_tokens":3}}

        data: [DONE]

        """
        XCTAssertEqual(parser.feed(frames),
                       [.delta("你"), .delta("好"), .usage(prompt: 12, completion: 3), .done])
    }

    func testReassemblesSplitFrames() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed("data: {\"choices\":[{\"delta\":{\"cont"), [])
        XCTAssertEqual(parser.feed("ent\":\"OK\"}}]}\n\ndata: [DONE]\n\n"), [.delta("OK"), .done])
    }

    func testIgnoresReasoningAndToolFrames() {
        var parser = SSEParser()
        let frames = """
        data: {"choices":[{"delta":{"reasoning_content":"思考中"}}]}
        event: hermes.tool.progress
        data: {"tool":"browser","status":"running","label":"浏览"}
        data: [DONE]

        """
        XCTAssertEqual(parser.feed(frames), [.done])
    }
}

final class RunEventParserTests: XCTestCase {
    func testParsesDeltasUsageAndTerminalEvent() {
        let body = """
        id: 0
        data: {"event":"run.started","run_id":"r1","seq":0}

        data: {"event":"message.delta","run_id":"r1","delta":"你","seq":1}

        data: {"event":"message.interim","run_id":"r1","text":"注","already_streamed":false,"seq":2}

        data: {"event":"message.interim","run_id":"r1","text":"注","already_streamed":true,"seq":3}

        data: {"event":"usage","run_id":"r1","usage":{"input_tokens":10,"output_tokens":4,"total_tokens":14},"seq":4}

        data: {"event":"run.completed","run_id":"r1","output":"你好","usage":{"input_tokens":10,"output_tokens":4},"runtime":{"provider":"p","model":"m"},"seq":5}

        """
        let frames = RunEventParser.parse(body)
        XCTAssertEqual(frames.map(\.kind), [
            .other,
            .delta("你"),
            .interim("注"),
            .usage(RunUsage(inputTokens: 10, outputTokens: 4, totalTokens: 14)),
            .completed(output: "你好",
                       usage: RunUsage(inputTokens: 10, outputTokens: 4),
                       runtime: RunRuntime(provider: "p", model: "m")),
        ])
        XCTAssertEqual(frames.map(\.seq), [0, 1, 2, 4, 5])
    }

    func testParsesFailureInterruptedAndTruncation() {
        let body = """
        data: {"event":"replay.truncated","run_id":"r1","oldest_retained_seq":3}

        data: {"event":"run.failed","run_id":"r1","error":"boom","partial":true,"seq":7}

        data: {"event":"run.interrupted","run_id":"r1","error":"网关重启","seq":8}

        """
        XCTAssertEqual(RunEventParser.parse(body).map(\.kind), [
            .truncated,
            .failed(message: "boom", partial: true),
            .interrupted(message: "网关重启"),
        ])
    }

    func testIgnoresKeepalivesAndEmptyDeltas() {
        let body = """
        : keepalive

        data: {"event":"tool.started","run_id":"r1","name":"browser","seq":1}

        data: {"event":"message.delta","run_id":"r1","delta":"","seq":2}

        """
        let frames = RunEventParser.parse(body)
        XCTAssertEqual(frames.map(\.seq), [1])
        guard case let .toolStarted(event) = frames[0].kind else {
            return XCTFail("expected toolStarted")
        }
        XCTAssertEqual(event.tool, "browser")
    }

    func testParsesToolEvents() {
        let body = """
        data: {"event":"tool.started","run_id":"r1","tool":"terminal","preview":"ls -la","tool_call_id":"call_1","seq":1}

        data: {"event":"tool.progress","run_id":"r1","tool":"terminal","seq":2}

        data: {"event":"tool.completed","run_id":"r1","tool":"terminal","tool_call_id":"call_1","duration":1.25,"preview":"total 12","error":false,"seq":3}

        data: {"event":"tool.failed","run_id":"r1","tool":"terminal","tool_call_id":"call_2","error":true,"seq":4}

        data: {"event":"reasoning.available","run_id":"r1","text":"thinking","seq":5}

        data: {"event":"something.new","run_id":"r1","seq":6}

        """
        let frames = RunEventParser.parse(body)
        XCTAssertEqual(frames.map(\.seq), [1, 2, 3, 4, 5, 6])
        guard case let .toolStarted(started) = frames[0].kind else { return XCTFail() }
        XCTAssertEqual(started.tool, "terminal")
        XCTAssertEqual(started.preview, "ls -la")
        XCTAssertEqual(started.callID, "call_1")
        XCTAssertFalse(started.failed)
        XCTAssertEqual(frames[1].kind, .activity)
        guard case let .toolCompleted(done) = frames[2].kind else { return XCTFail() }
        XCTAssertEqual(done.duration, 1.25)
        XCTAssertEqual(done.preview, "total 12")
        XCTAssertFalse(done.failed)
        guard case let .toolCompleted(failed) = frames[3].kind else { return XCTFail() }
        XCTAssertTrue(failed.failed)
        guard case let .reasoning(text) = frames[4].kind else { return XCTFail() }
        XCTAssertEqual(text, "thinking")
        XCTAssertEqual(frames[5].kind, .other)
    }

    func testParsesApprovalRequestAndResponse() {
        let body = """
        data: {"event":"approval.request","run_id":"r1","request_id":"req_1","command":"rm -rf /tmp/x","description":"删除临时目录","choices":["once","session","always","deny"],"timeout_s":60,"seq":1}

        data: {"event":"approval.responded","run_id":"r1","request_id":"req_1","choice":"deny","seq":2}

        """
        let frames = RunEventParser.parse(body)
        guard case let .approval(request) = frames[0].kind else { return XCTFail() }
        XCTAssertEqual(request.requestID, "req_1")
        XCTAssertEqual(request.command, "rm -rf /tmp/x")
        XCTAssertEqual(request.detail, "删除临时目录")
        XCTAssertEqual(request.choices, ["once", "session", "always", "deny"])
        XCTAssertEqual(request.timeoutSeconds, 60)
        XCTAssertEqual(frames[1].kind, .approvalResolved(requestID: "req_1", choice: "deny"))
    }

    func testApprovalDefaultsWhenFieldsMissing() {
        let body = """
        data: {"event":"approval.request","run_id":"r1","command":"ls","seq":1}

        """
        guard case let .approval(request) = RunEventParser.parse(body).first?.kind else {
            return XCTFail()
        }
        XCTAssertEqual(request.choices, ["once", "deny"])
        XCTAssertNil(request.requestID)
        XCTAssertNil(request.detail)
        XCTAssertNil(request.timeoutSeconds)
    }

    func testRunStatusDecodesApproval() throws {
        let json = """
        {"object":"hermes.run","run_id":"r1","status":"waiting_for_approval","approval":{"request_id":"req_1","command":"rm -rf /tmp/x","description":"删除临时目录","choices":["once","deny"],"timeout_s":30}}
        """.data(using: .utf8)!
        let status = try JSONDecoder().decode(RunStatus.self, from: json)
        XCTAssertEqual(status.status, "waiting_for_approval")
        XCTAssertEqual(status.approval?.command, "rm -rf /tmp/x")
        XCTAssertEqual(status.approval?.requestID, "req_1")
        XCTAssertEqual(status.approval?.choices, ["once", "deny"])
        XCTAssertFalse(status.terminal)
    }

    func testRunStatusWithoutApproval() throws {
        let json = """
        {"object":"hermes.run","run_id":"r1","status":"running"}
        """.data(using: .utf8)!
        let status = try JSONDecoder().decode(RunStatus.self, from: json)
        XCTAssertNil(status.approval)
    }

    func testParsesApprovalExecutionGeneration() {
        let body = """
        data: {"event":"approval.request","run_id":"r1","request_id":"req_1","execution_generation":4,"command":"ls","choices":["once","deny"],"seq":1}

        """
        guard case let .approval(request) = RunEventParser.parse(body).first?.kind else {
            return XCTFail()
        }
        XCTAssertEqual(request.executionGeneration, 4)
    }

    /// Session-authority gateways report pending prompts under `pending_controls` with
    /// `prompt_id` and a top-level `execution_generation`, not an `approval` object.
    func testRunStatusDecodesPendingControls() throws {
        let json = """
        {"object":"hermes.run","run_id":"run_4b8d","status":"waiting_for_approval","execution_generation":4,
         "pending_controls":[{"kind":"approval","prompt_id":"f5be","execution_generation":4,
         "command":"chmod -R 777 /tmp/x","description":"world/other-writable permissions",
         "choices":["once","deny","session","always"]}]}
        """.data(using: .utf8)!
        let status = try JSONDecoder().decode(RunStatus.self, from: json)
        XCTAssertEqual(status.status, "waiting_for_approval")
        XCTAssertEqual(status.executionGeneration, 4)
        XCTAssertEqual(status.approval?.requestID, "f5be")
        XCTAssertEqual(status.approval?.command, "chmod -R 777 /tmp/x")
        XCTAssertEqual(status.approval?.detail, "world/other-writable permissions")
        XCTAssertEqual(status.approval?.executionGeneration, 4)
        XCTAssertEqual(status.approval?.choices, ["once", "deny", "session", "always"])
    }
}

@MainActor
final class RunPayloadTests: XCTestCase {
    func testSplitsLastUserMessageIntoInput() {
        let history: [[String: Any]] = [
            ["role": "user", "content": "你好"],
            ["role": "assistant", "content": "你好，有什么可以帮你？"],
            ["role": "user", "content": "讲个笑话"],
        ]
        let split = AppStore.split(history: history)
        XCTAssertEqual(split.input, "讲个笑话")
        XCTAssertEqual(split.history.count, 2)
        XCTAssertEqual(split.history.last?["role"], "assistant")
    }

    func testImageTurnsAreNotPlainText() {
        let plain: [[String: Any]] = [["role": "user", "content": "看图"]]
        let withImage: [[String: Any]] = [["role": "user", "content": [["type": "text", "text": "看图"]]]]
        XCTAssertTrue(AppStore.isPlainText(history: plain))
        XCTAssertFalse(AppStore.isPlainText(history: withImage))
    }

    func testActivityDurationTextHidesUnmeasuredZero() {
        let unmeasured = TurnActivity(id: "1", tool: "terminal", duration: 0)
        XCTAssertNil(unmeasured.durationText)
        let missing = TurnActivity(id: "2", tool: "terminal", duration: nil)
        XCTAssertNil(missing.durationText)
        let measured = TurnActivity(id: "3", tool: "terminal", duration: 1.5)
        XCTAssertEqual(measured.durationText, "1.5s")
        let quick = TurnActivity(id: "4", tool: "terminal", duration: 0.042)
        XCTAssertEqual(quick.durationText, "42ms")
    }
}


final class ConversationSearchTests: XCTestCase {
    private func makeChat(title: String,
                          messages: [String] = [],
                          archived: Bool = false,
                          updatedAt: Date = Date()) -> Conversation {
        var chat = Conversation(title: title, createdAt: updatedAt, updatedAt: updatedAt, archived: archived)
        chat.messages = messages.map { ChatMessage(role: .user, text: $0) }
        return chat
    }

    func testEmptyQueryReturnsAllActiveSortedNewestFirst() {
        let older = makeChat(title: "旧对话", updatedAt: Date(timeIntervalSince1970: 100))
        let newer = makeChat(title: "新对话", updatedAt: Date(timeIntervalSince1970: 200))
        let archived = makeChat(title: "已归档", archived: true, updatedAt: Date(timeIntervalSince1970: 300))

        let hits = ConversationSearch.filter([older, archived, newer], query: "   ")
        XCTAssertEqual(hits.map { $0.conversation.title }, ["新对话", "旧对话"])
        XCTAssertTrue(hits.allSatisfy { $0.snippet == nil })
    }

    func testMatchesTitleAndBodyCaseInsensitivelyAndExcludesArchived() {
        let titleHit = makeChat(title: "SwiftUI 布局讨论", messages: ["无关正文"])
        let bodyHit = makeChat(title: "日常笔记", messages: ["昨天排查了 deepseek-v4 的超时问题"])
        let archivedHit = makeChat(title: "SwiftUI 归档", messages: ["swiftui"], archived: true)

        let swiftHits = ConversationSearch.filter([titleHit, bodyHit, archivedHit], query: "swiftui")
        XCTAssertEqual(swiftHits.map { $0.conversation.title }, ["SwiftUI 布局讨论"])
        XCTAssertNil(swiftHits.first?.snippet)

        let bodyHits = ConversationSearch.filter([titleHit, bodyHit, archivedHit], query: "DEEPSEEK")
        XCTAssertEqual(bodyHits.map { $0.conversation.title }, ["日常笔记"])
        XCTAssertTrue(bodyHits.first?.snippet?.contains("deepseek-v4") == true)
    }

    func testNoMatchReturnsEmpty() {
        let chat = makeChat(title: "测试", messages: ["hello world"])
        XCTAssertTrue(ConversationSearch.filter([chat], query: "不存在的关键词").isEmpty)
    }
}

final class ConversationExportTests: XCTestCase {
    func testConversationMarkdownIncludesTitleRolesTimestampsAndAttachments() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        var chat = Conversation(title: "部署排查")
        chat.messages = [
            ChatMessage(role: .user,
                        text: "帮我看看日志",
                        date: date,
                        attachments: [ChatAttachment(name: "error.log", kind: .file, data: nil, textBody: "boom")]),
            ChatMessage(role: .assistant,
                        text: "定位到端口冲突。",
                        date: date,
                        servedModel: "deepseek-v4-1-pro"),
        ]

        let md = ConversationExport.markdown(for: chat)
        XCTAssertTrue(md.contains("# 部署排查"))
        XCTAssertTrue(md.contains("### 我 · "))
        XCTAssertTrue(md.contains("[文件 error.log]"))
        XCTAssertTrue(md.contains("帮我看看日志"))
        XCTAssertTrue(md.contains("### Hermes · "))
        XCTAssertTrue(md.contains("DeepSeek V4.1 Pro"))
        XCTAssertTrue(md.contains("定位到端口冲突。"))
    }

    func testSingleMessageExportHonorsTextOverride() {
        let message = ChatMessage(role: .assistant, text: "前半段")
        let md = ConversationExport.markdown(for: message, textOverride: "前半段+后半段")
        XCTAssertTrue(md.contains("### Hermes · "))
        XCTAssertTrue(md.contains("前半段+后半段"))
    }
}


@MainActor
final class PayloadBudgetAndRetryTests: XCTestCase {
    private func imageAttachment(_ name: String) -> ChatAttachment {
        ChatAttachment(name: name, kind: .image, data: Data([0xFF, 0xD8, 0xFF, 0x00]))
    }

    func testKeepsOnlyNewestNImageTurnsAndReplacesOlderWithPlaceholder() {
        var messages: [ChatMessage] = []
        for i in 1...6 {
            messages.append(ChatMessage(role: .user, text: "第 \(i) 张图", attachments: [imageAttachment("p\(i).jpg")]))
            messages.append(ChatMessage(role: .assistant, text: "收到 \(i)"))
        }

        let result = AppStore.buildPayloadMessages(messages, imageTurnBudget: 4)
        XCTAssertEqual(result.omittedImages, 2)

        let imagePayloadCount = result.payload.filter { ($0["content"] as? [[String: Any]]) != nil }.count
        XCTAssertEqual(imagePayloadCount, 4)

        let firstContent = result.payload.first?["content"] as? String ?? ""
        XCTAssertTrue(firstContent.contains("[早期图片已省略：p1.jpg]"))
    }

    func testContinuationStripsAllAttachments() {
        let messages = [
            ChatMessage(role: .user,
                        text: "看图并读文件",
                        attachments: [
                            imageAttachment("a.jpg"),
                            ChatAttachment(name: "note.txt", kind: .file, data: nil, textBody: "secret body")
                        ]),
            ChatMessage(role: .assistant, text: "写了一半"),
            ChatMessage(role: .user, text: "请接着上一条回复继续写，不要重复已经输出的内容。")
        ]

        let result = AppStore.buildPayloadMessages(messages, imageTurnBudget: 4, includeAttachments: false)
        XCTAssertEqual(result.omittedImages, 0)
        XCTAssertTrue(AppStore.isPlainText(history: result.payload))
        let firstText = result.payload.first?["content"] as? String ?? ""
        XCTAssertTrue(firstText.contains("续写不重发"))
        XCTAssertFalse(firstText.contains("secret body"))
    }
}

final class PersistenceRecoveryTests: XCTestCase {
    func testCorruptFileIsBackedUpWithCorruptSuffix() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hermes-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let stateFile = dir.appendingPathComponent("state.json")
        try Data("{corrupt json".utf8).write(to: stateFile)

        XCTAssertNil(Persistence.decode(try Data(contentsOf: stateFile)))
        let backup = Persistence.backupUnreadable(file: stateFile, directory: dir)
        XCTAssertNotNil(backup)
        XCTAssertTrue(backup?.lastPathComponent.contains(".corrupt-") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stateFile.path))
        if let backup {
            XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        }
    }

    func testLegacyV1StateMigratesCleanly() throws {
        let legacyJSON = """
        {"conversations":[],"models":[],"serverURL":"https://api.example.com:8443"}
        """
        let state = try XCTUnwrap(Persistence.decode(Data(legacyJSON.utf8)))
        XCTAssertEqual(state.schemaVersion, 1)
        XCTAssertEqual(state.serverURL, "https://api.example.com:8443")
        XCTAssertNil(state.imageTurnBudget)
    }
}

final class RoutineValidationAndBackendHealthTests: XCTestCase {
    func testRepeatValidation() {
        XCTAssertNil(CronJob.parseRepeatTimes("").value)
        XCTAssertNil(CronJob.parseRepeatTimes("").error)
        XCTAssertEqual(CronJob.parseRepeatTimes("5").value, 5)
        XCTAssertNil(CronJob.parseRepeatTimes("5").error)
        XCTAssertNotNil(CronJob.parseRepeatTimes("0").error)
        XCTAssertNotNil(CronJob.parseRepeatTimes("-2").error)
        XCTAssertNotNil(CronJob.parseRepeatTimes("abc").error)
    }

    func testBackendHealthStatusText() {
        XCTAssertEqual(BackendHealth(state: .unknown).statusText, "未知")
        XCTAssertEqual(BackendHealth(state: .checking).statusText, "检测中…")
        XCTAssertEqual(BackendHealth(state: .online, latencyMs: 42).statusText, "在线 · 42ms")
        XCTAssertEqual(BackendHealth(state: .offline).statusText, "离线")
    }
}

final class JobRunsAndCapabilitiesTests: XCTestCase {
    func testCronJobValidRunHistoryID() {
        let valid = CronJob(id: "a1b2c3d4e5f6", name: "ok", prompt: "hi", schedule: "0 9 * * *")
        let upper = CronJob(id: "A1B2C3D4E5F6", name: "upper", prompt: "hi", schedule: "0 9 * * *")
        let short = CronJob(id: "abc123", name: "short", prompt: "hi", schedule: "0 9 * * *")
        XCTAssertTrue(valid.isValidRunHistoryID)
        XCTAssertFalse(upper.isValidRunHistoryID)
        XCTAssertFalse(short.isValidRunHistoryID)
    }

    func testCronRunDecodingAndDurationFormatting() throws {
        let json = """
        {
          "runs": [
            {"id": "r1", "status": "completed", "duration_ms": 450, "claimed_at": "2026-04-20T01:00:00Z"},
            {"id": "r2", "status": "failed", "duration_ms": 2350, "error": "timeout"},
            {"id": "r3", "status": "running", "duration_ms": 125000},
            {"id": "r4", "status": "claimed", "duration_ms": 3720000},
            {"id": "r5", "status": "cancelled"},
            {"id": "r6", "status": "missed"},
            {"id": "r7", "status": "weird"}
          ],
          "has_more": true,
          "next_before": "2026-04-19T00:00:00Z"
        }
        """
        let page = try JSONDecoder().decode(JobRunsPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.runs.count, 7)
        XCTAssertEqual(page.hasMore, true)
        XCTAssertEqual(page.nextBefore, "2026-04-19T00:00:00Z")

        XCTAssertEqual(page.runs[0].statusTitle, "成功")
        XCTAssertEqual(page.runs[0].durationText, "不到 1 秒")
        XCTAssertEqual(page.runs[1].statusTitle, "失败")
        XCTAssertEqual(page.runs[1].durationText, "2.4 秒")
        XCTAssertTrue(page.runs[1].isFailure)
        XCTAssertEqual(page.runs[2].statusTitle, "运行中")
        XCTAssertTrue(page.runs[2].isRunning)
        XCTAssertEqual(page.runs[2].durationText, "2 分 05 秒")
        XCTAssertEqual(page.runs[3].statusTitle, "排队中")
        XCTAssertEqual(page.runs[3].durationText, "1 小时 02 分")
        XCTAssertEqual(page.runs[4].statusTitle, "已取消")
        XCTAssertEqual(page.runs[5].statusTitle, "已错过")
        XCTAssertEqual(page.runs[6].statusTitle, "未知")
    }

    func testSkillSourceAndPathSegmentEscape() {
        let skill = SkillInfo(name: "owner:my/skill 中文", description: "desc",
                              enabled: true, essential: false,
                              source: "create_dir", enabledSource: "platform")
        XCTAssertEqual(skill.sourceTitle, "自建目录")
        XCTAssertEqual(skill.enabledSourceTitle, "平台配置")

        let escaped = HermesClient.pathSegmentEscape(skill.name)
        XCTAssertFalse(escaped.contains(":"))
        XCTAssertFalse(escaped.contains("/"))
        XCTAssertFalse(escaped.contains(" "))
    }
}

final class MultiServerNotificationAndAttachmentTests: XCTestCase {
    func testBackgroundJobMetaRoundTripAndLegacyFallback() {
        let meta = BackgroundJobMeta(backendID: "office",
                                     backendName: "公司服务器",
                                     conversationID: "c1",
                                     messageID: "m1",
                                     model: "deepseek",
                                     runID: "run-99",
                                     kind: "run")
        let encoded = meta.encodeTaskDescription()
        XCTAssertNotNil(encoded)
        let decoded = BackgroundJobMeta.decodeTaskDescription(encoded)
        XCTAssertEqual(decoded, meta)

        let legacyRun = BackgroundJobMeta.decodeTaskDescription("c2|m2|gpt-4|run-77")
        XCTAssertEqual(legacyRun?.conversationID, "c2")
        XCTAssertEqual(legacyRun?.messageID, "m2")
        XCTAssertEqual(legacyRun?.model, "gpt-4")
        XCTAssertEqual(legacyRun?.runID, "run-77")
        XCTAssertNil(legacyRun?.backendID)

        let legacyUpload = BackgroundJobMeta.decodeTaskDescription("c3|m3|claude")
        XCTAssertEqual(legacyUpload?.conversationID, "c3")
        XCTAssertNil(legacyUpload?.runID)
    }

    func testNotificationTitleFormatting() {
        XCTAssertEqual(LocalNotifications.title(serverName: "家里的 VPS", approval: false), "Hermes · 家里的 VPS")
        XCTAssertEqual(LocalNotifications.title(serverName: "家里的 VPS", approval: true), "Hermes · 家里的 VPS · 需要授权")
        let longName = String(repeating: "测", count: 24)
        XCTAssertEqual(LocalNotifications.truncatedServerName(longName).count, 16)
    }

    func testAttachmentClassificationAndPayloadPlaceholders() {
        let emptyResult = AttachmentPrep.classifyFile(name: "empty.txt", data: Data())
        let empty = emptyResult.attachment
        XCTAssertEqual(empty.placeholderNote, "空文件")
        XCTAssertNil(empty.textBody)
        XCTAssertNotNil(emptyResult.warning)

        let binaryResult = AttachmentPrep.classifyFile(name: "app.bin", data: Data([0xFF, 0xFE, 0x00, 0x01]))
        let binary = binaryResult.attachment
        XCTAssertEqual(binary.placeholderNote, "不支持预览，仅保留文件名")
        XCTAssertNil(binary.textBody)
        XCTAssertNotNil(binaryResult.warning)

        let longText = String(repeating: "a", count: 25_000)
        let truncatedResult = AttachmentPrep.classifyFile(name: "big.log", data: Data(longText.utf8))
        let truncated = truncatedResult.attachment
        XCTAssertEqual(truncated.isTruncated, true)
        XCTAssertEqual(truncated.textBody?.count, 20_000)
        XCTAssertNotNil(truncatedResult.warning)

        let msg = ChatMessage(role: .user, text: "看附件", attachments: [empty, binary, truncated])
        let built = AppStore.buildPayloadMessages([msg])
        let content = built.payload.first?["content"] as? String ?? ""
        XCTAssertTrue(content.contains("[文件 empty.txt（空文件）]"))
        XCTAssertTrue(content.contains("[文件 app.bin（不支持预览，仅保留文件名）]"))
        XCTAssertTrue(content.contains("[文件 big.log（已截断）]"))
    }

    func testServerMessageImageURLDecoding() throws {
        let json = """
        {
          "role": "user",
          "content": [
            {"type": "text", "text": "看看这张图"},
            {"type": "image_url", "image_url": {"url": "https://example.com/pic.png"}}
          ]
        }
        """
        let serverMsg = try JSONDecoder().decode(ServerMessage.self, from: Data(json.utf8))
        XCTAssertEqual(serverMsg.content, "看看这张图")
        XCTAssertEqual(serverMsg.imageURLs, ["https://example.com/pic.png"])

        let chatMsgs = ServerTranscript.messages(from: [serverMsg])
        XCTAssertEqual(chatMsgs.count, 1)
        XCTAssertEqual(chatMsgs[0].attachments.count, 1)
        XCTAssertEqual(chatMsgs[0].attachments[0].kind, .image)
        XCTAssertEqual(chatMsgs[0].attachments[0].remoteURL, "https://example.com/pic.png")
    }
}
