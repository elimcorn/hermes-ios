import XCTest
@testable import HermesPanel

/// Skills / toolsets browsing (`/v1/skills`, `/v1/toolsets`).
final class CapabilitiesTests: XCTestCase {
    func testSkillsListDecodesFromGatewayEnvelope() throws {
        let json = """
        {"object":"list","data":[
          {"name":"arxiv","description":"Search arXiv papers.","category":"research"},
          {"name":"plain","description":"No category here."}
        ]}
        """.data(using: .utf8)!
        struct Page: Decodable { var data: [SkillInfo] }
        let skills = try JSONDecoder().decode(Page.self, from: json).data
        XCTAssertEqual(skills.count, 2)
        XCTAssertEqual(skills[0].name, "arxiv")
        XCTAssertEqual(skills[0].category, "research")
        XCTAssertNil(skills[1].category)
        XCTAssertEqual(skills[0].id, "arxiv")
    }

    func testSkillSummaryCollapsesNewlinesAndTruncates() {
        let long = String(repeating: "技能说明", count: 60)
        let skill = SkillInfo(name: "long", description: "第一行\n第二行 " + long, category: nil)
        XCTAssertFalse(skill.summary.contains("\n"))
        XCTAssertTrue(skill.summary.hasSuffix("…"))
        XCTAssertLessThanOrEqual(skill.summary.count, 121)

        let empty = SkillInfo(name: "empty", description: "   \n ", category: nil)
        XCTAssertEqual(empty.summary, "（无说明）")
    }

    func testToolsetsListDecodesAndDefaultsMissingFlags() throws {
        let json = """
        {"object":"list","platform":"api_server","data":[
          {"name":"web","label":"🔍 Web","description":"search","enabled":true,"configured":true,"tools":["web_search","web_extract"]},
          {"name":"browser","label":"🌐 Browser","enabled":false,"configured":false,"tools":["browser_exec"]},
          {"name":"bare"}
        ]}
        """.data(using: .utf8)!
        struct Page: Decodable { var data: [ToolsetInfo] }
        let toolsets = try JSONDecoder().decode(Page.self, from: json).data
        XCTAssertEqual(toolsets.count, 3)
        XCTAssertEqual(toolsets[0].title, "🔍 Web")
        XCTAssertTrue(toolsets[0].isEnabled)
        XCTAssertTrue(toolsets[0].isConfigured)
        XCTAssertEqual(toolsets[0].toolList, ["web_search", "web_extract"])
        XCTAssertFalse(toolsets[1].isEnabled)
        XCTAssertEqual(toolsets[1].toolList, ["browser_exec"])
        // Missing flags default to disabled/unconfigured rather than crashing or
        // pretending the toolset is live.
        XCTAssertEqual(toolsets[2].title, "bare")
        XCTAssertFalse(toolsets[2].isEnabled)
        XCTAssertFalse(toolsets[2].isConfigured)
        XCTAssertEqual(toolsets[2].toolList, [])
    }
}
