import XCTest
@testable import HermesPanel

final class MarkdownBlocksTests: XCTestCase {
    func testParsesProseAndFencedCodeWithLanguage() {
        let blocks = MarkdownBlocks.parse("Hello\n```swift\nlet value = 1\n```\n\nDone")
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0].text, "Hello")
        XCTAssertEqual(blocks[1].kind, .code("swift"))
        XCTAssertEqual(blocks[1].text, "let value = 1")
        XCTAssertEqual(blocks[2].text, "Done")
    }

    func testCodeExtractionAndQuotePreserveNewlines() {
        let source = "Answer\n```\na\nb\n```"
        XCTAssertEqual(MarkdownBlocks.code(in: source), "a\nb")
        XCTAssertEqual(MarkdownBlocks.quote("a\nb"), "> a\n> b\n\n")
    }
}
