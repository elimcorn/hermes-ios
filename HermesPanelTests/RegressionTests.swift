import XCTest
@testable import HermesPanel

/// Regressions for the 1.4 changes that are easy to break silently:
/// state-file migration, error copy, and header safety.
final class StateMigrationTests: XCTestCase {
    // 1.3 and earlier wrote dates with the default strategy (seconds since 2001).
    private let legacy = """
    {
      "conversations": [
        {
          "id": "c1",
          "title": "旧对话",
          "createdAt": 700000000,
          "updatedAt": 700000001,
          "archived": false,
          "messages": [],
          "promptTokens": 10,
          "completionTokens": 2
        }
      ],
      "models": [],
      "serverURL": "https://api.example.com:8443"
    }
    """.data(using: .utf8)!

    private let current = """
    {
      "schemaVersion": 2,
      "conversations": [
        {
          "id": "c1",
          "title": "新对话",
          "createdAt": "2026-12-12T00:00:00Z",
          "updatedAt": "2026-12-12T00:00:00Z",
          "archived": false,
          "messages": [],
          "promptTokens": 0,
          "completionTokens": 0
        }
      ],
      "models": [],
      "serverURL": "https://api.example.com:8443",
      "modelOrder": []
    }
    """.data(using: .utf8)!

    func testLegacyFileStillLoads() {
        let state = Persistence.decode(legacy)
        XCTAssertEqual(state?.schemaVersion, 1)
        XCTAssertEqual(state?.conversations.count, 1)
        XCTAssertEqual(state?.conversations.first?.title, "旧对话")
    }

    func testCurrentFileLoads() {
        let state = Persistence.decode(current)
        XCTAssertEqual(state?.schemaVersion, 2)
        XCTAssertEqual(state?.conversations.count, 1)
    }

    func testGarbageIsRejected() {
        XCTAssertNil(Persistence.decode(Data("not json".utf8)))
    }
}

@MainActor
final class ErrorCopyTests: XCTestCase {
    func testUnauthorizedIsActionable() {
        let text = AppStore.friendly(HermesError.server(status: 401, message: "denied"))
        XCTAssertTrue(text.contains("密钥"), text)
        XCTAssertFalse(text.contains("denied"), text)
    }

    func testRateLimitIsActionable() {
        let text = AppStore.friendly(HermesError.server(status: 429, message: ""))
        XCTAssertTrue(text.contains("受限") || text.contains("稍后"), text)
    }

    func testServerErrorKeepsStatus() {
        let text = AppStore.friendly(HermesError.server(status: 502, message: "bad gateway"))
        XCTAssertTrue(text.contains("502"), text)
    }
}

final class SessionKeySafetyTests: XCTestCase {
    func testTagIsASCIIEvenForChineseModelIDs() {
        let tag = Conversation.sessionTag("模型-中文-v2")
        XCTAssertTrue(tag.allSatisfy { $0.isASCII }, tag)
        XCTAssertFalse(tag.isEmpty)
    }

    func testDifferentModelsDifferentTags() {
        XCTAssertNotEqual(Conversation.sessionTag("alpha|m1"),
                          Conversation.sessionTag("alpha|m2"))
    }

    func testTagLengthIsBounded() {
        XCTAssertLessThanOrEqual(Conversation.sessionTag(String(repeating: "a", count: 90)).count,
                                 16 + 1 + 8 + 1)
    }
}
