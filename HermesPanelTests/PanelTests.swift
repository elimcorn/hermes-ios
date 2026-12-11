import XCTest
@testable import HermesPanel

final class ContextLimitsTests: XCTestCase {
    func testUsageTextUsesThousands() {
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

    func testBadgeUsesTwoCharacters() {
        XCTAssertEqual(Conversation(title: "新对话").badge, "新对")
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
