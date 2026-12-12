import XCTest
@testable import HermesPanel

final class ContextLimitsTests: XCTestCase {
    func testUsageTextMatchesSpecFormat() {
        XCTAssertEqual(ContextLimits.usageText(used: 12400, limit: 1048576),
                       "上下文 12,400 / 1,048,576 · 1.2%")
    }

    func testZeroUsage() {
        XCTAssertEqual(ContextLimits.usageText(used: 0, limit: 1048576),
                       "上下文 0 / 1,048,576 · 0.0%")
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
