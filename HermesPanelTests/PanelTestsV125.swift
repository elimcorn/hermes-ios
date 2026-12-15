import XCTest
@testable import HermesPanel

final class PanelTestsV125: XCTestCase {
    func testRunEventParserExtractsReasoningAndToolDetails() {
        let sse = """
        data: {"event":"reasoning.available","seq":1,"text":"Step 1: check files"}
        data: {"event":"tool.started","seq":2,"tool":"delegate_task","tool_call_id":"call_1","preview":"Inspecting repository","arguments":{"target":"HermesPanel"}}
        data: {"event":"tool.completed","seq":3,"tool":"delegate_task","tool_call_id":"call_1","preview":"Done","output":"Found 14 SwiftUI views","duration":1.25}
        """

        let frames = RunEventParser.parse(sse)
        XCTAssertEqual(frames.count, 3)

        if case let .reasoning(text) = frames[0].kind {
            XCTAssertEqual(text, "Step 1: check files")
        } else {
            XCTFail("Expected reasoning frame")
        }

        if case let .toolStarted(event) = frames[1].kind {
            XCTAssertEqual(event.tool, "delegate_task")
            XCTAssertEqual(event.callID, "call_1")
            XCTAssertTrue(event.arguments?.contains("HermesPanel") == true)
        } else {
            XCTFail("Expected toolStarted frame")
        }

        if case let .toolCompleted(event) = frames[2].kind {
            XCTAssertEqual(event.tool, "delegate_task")
            XCTAssertEqual(event.output, "Found 14 SwiftUI views")
            XCTAssertEqual(event.duration ?? 0, 1.25, accuracy: 0.001)
            XCTAssertFalse(event.failed)
        } else {
            XCTFail("Expected toolCompleted frame")
        }
    }

    func testTurnActivitySubagentDetectionAndExpandableDetail() {
        let subagent = TurnActivity(
            id: "sub-1",
            tool: "delegate_task",
            preview: "Short preview",
            state: .done,
            duration: 2.0,
            arguments: "{\"task\":\"audit\"}",
            output: "Full detailed output from delegated worker"
        )
        XCTAssertTrue(subagent.isSubagent)
        XCTAssertTrue(subagent.hasExpandableDetail)
        XCTAssertEqual(subagent.detailText, "Full detailed output from delegated worker")

        let regular = TurnActivity(
            id: "tool-1",
            tool: "read_file",
            preview: "short",
            state: .done
        )
        XCTAssertFalse(regular.isSubagent)
        XCTAssertFalse(regular.hasExpandableDetail)
        XCTAssertNil(regular.detailText)

        let longPreview = String(repeating: "a", count: 140)
        let longTool = TurnActivity(
            id: "tool-2",
            tool: "terminal",
            preview: longPreview,
            state: .done
        )
        XCTAssertTrue(longTool.hasExpandableDetail)
        XCTAssertEqual(longTool.detailText, longPreview)
    }

    func testChatMessageReasoningCodableBackwardCompatibility() throws {
        // Legacy archive JSON without `reasoning`, `arguments`, or `output` keys must still decode cleanly.
        let legacyJSON = """
        {
          "id": "m1",
          "role": "assistant",
          "text": "Hello",
          "date": 0,
          "attachments": [],
          "failed": false,
          "activity": [
            {
              "id": "a1",
              "tool": "web_search",
              "preview": "swiftui",
              "state": "done"
            }
          ]
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(ChatMessage.self, from: legacyJSON)
        XCTAssertNil(decoded.reasoning)
        XCTAssertEqual(decoded.steps.count, 1)
        XCTAssertNil(decoded.steps[0].arguments)
        XCTAssertNil(decoded.steps[0].output)

        // Round-trip with reasoning populated
        var modern = decoded
        modern.reasoning = "Thinking through options..."
        let data = try JSONEncoder().encode(modern)
        let roundTripped = try JSONDecoder().decode(ChatMessage.self, from: data)
        XCTAssertEqual(roundTripped.reasoning, "Thinking through options...")
    }
}
