import XCTest
@testable import HermesPanel

/// Server session plumbing (`/api/sessions`): list parsing, transcript mapping
/// and the run-status field used to bind a fresh conversation.
final class ServerSessionTests: XCTestCase {
    func testListPageDecodesSnakeCaseFields() throws {
        let json = """
        {
          "data": [
            {
              "id": "api_1",
              "source": "telegram",
              "model": "deepseek-v4",
              "title": "服务器会话",
              "preview": "预览",
              "last_active": 1_767_225_600,
              "started_at": "1767225000",
              "message_count": 7,
              "archived": false,
              "parent_session_id": "api_0"
            }
          ],
          "has_more": false
        }
        """.data(using: .utf8)!
        let page = try JSONDecoder().decode(ServerSessionsPage.self, from: json)
        XCTAssertEqual(page.data.count, 1)
        let session = page.data[0]
        XCTAssertEqual(session.id, "api_1")
        XCTAssertEqual(session.sourceLabel, "Telegram")
        XCTAssertEqual(session.displayTitle, "服务器会话")
        XCTAssertEqual(session.messageCount, 7)
        XCTAssertEqual(session.lastActive, 1_767_225_600)
        XCTAssertEqual(session.startedAt, 1_767_225_000)
        XCTAssertEqual(session.parentSessionID, "api_0")
        XCTAssertEqual(page.hasMore, false)
    }

    func testDisplayTitleFallsBackToPreview() {
        let untitled = ServerSession(id: "s1", preview: "这是一段没有标题的会话预览内容，超过二十四个字符会被截断")
        XCTAssertEqual(untitled.displayTitle, "这是一段没有标题的会话预览内容，超过二十四个字符")
        let empty = ServerSession(id: "s2")
        XCTAssertEqual(empty.displayTitle, "未命名会话")
    }

    func testTranscriptDropsToolAndEmptyRows() throws {
        let json = """
        [
          {"id": "m1", "role": "user", "content": "你好", "timestamp": 100},
          {"id": "m2", "role": "assistant", "content": "", "timestamp": 101},
          {"id": "m3", "role": "tool", "content": "工具输出", "timestamp": 102},
          {"id": "m4", "role": "assistant", "content": [{"type": "text", "text": "第一段"}, {"type": "text", "text": "第二段"}], "timestamp": 103}
        ]
        """.data(using: .utf8)!
        let rows = try JSONDecoder().decode([ServerMessage].self, from: json)
        let messages = ServerTranscript.messages(from: rows)
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0].role, .user)
        XCTAssertEqual(messages[0].text, "你好")
        XCTAssertEqual(messages[1].role, .assistant)
        XCTAssertEqual(messages[1].text, "第一段\n第二段")
        XCTAssertEqual(messages[1].date.timeIntervalSince1970, 103, accuracy: 0.001)
    }

    func testRunStatusExposesSessionID() throws {
        let json = """
        {"status": "completed", "output": "ok", "session_id": "api_9"}
        """.data(using: .utf8)!
        let status = try JSONDecoder().decode(RunStatus.self, from: json)
        XCTAssertEqual(status.sessionID, "api_9")
        XCTAssertTrue(status.terminal)
    }

    func testLegacyStateWithoutServerSessionIDStillDecodes() throws {
        let json = """
        {
          "id": "c1", "title": "旧对话",
          "createdAt": "2026-12-12T00:00:00Z",
          "updatedAt": "2026-12-12T00:00:00Z",
          "archived": false, "messages": [],
          "promptTokens": 0, "completionTokens": 0
        }
        """.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let conversation = try decoder.decode(Conversation.self, from: json)
        XCTAssertNil(conversation.serverSessionID)
    }
}
