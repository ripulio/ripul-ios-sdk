import XCTest
@testable import RipulAgentCore

final class QuestionCardMarkdownTests: XCTestCase {
    func testInlineAttributedRendersFormattingAndStripsUnsafeLinks() {
        let input = "Use **fast** `ship-ios` ([docs](https://example.com/docs), [chat](ripul://open-chat?id=cli_1), [bad](ripul://perf?send=1))"
        let attributed = QuestionCardMarkdown.inlineAttributed(input)
        let renderedText = String(attributed.characters)

        XCTAssertTrue(renderedText.contains("fast"))
        XCTAssertTrue(renderedText.contains("ship-ios"))
        XCTAssertFalse(renderedText.contains("**"))
        XCTAssertFalse(renderedText.contains("`"))

        var foundLinks: [String: URL?] = [:]
        for run in attributed.runs {
            let slice = String(attributed[run.range].characters)
            if slice == "docs" || slice == "chat" || slice == "bad" {
                foundLinks[slice] = run.link
            }
        }
        XCTAssertEqual(foundLinks["docs"]??.absoluteString, "https://example.com/docs")
        XCTAssertEqual(foundLinks["chat"]??.absoluteString, "ripul://open-chat?id=cli_1")
        XCTAssertNil(foundLinks["bad"] ?? nil, "Mutating ripul:// deep links must be stripped")
    }

    func testPreviewAttributedStripsBlockMarkersAndPreservesFormatSpecifiers() {
        let input = "## Deploy **3.2** (%@)?\n\n- Run `ship-ios`\n- Ship Web"
        let attributed = QuestionCardMarkdown.previewAttributed(input)
        let plain = String(attributed.characters)

        XCTAssertFalse(plain.contains("##"))
        XCTAssertFalse(plain.contains("**"))
        XCTAssertFalse(plain.contains("`"))
        XCTAssertTrue(plain.contains("Deploy 3.2 (%@)?"))
        XCTAssertTrue(plain.contains("Run ship-ios"))
        XCTAssertTrue(plain.contains("Ship Web"))
    }

    func testPlainTitleExtractsCleanFirstLine() {
        let markdown = "## Ship **v3.2** with [release notes](https://example.com/notes)?\n\nMore details below."
        XCTAssertEqual(
            QuestionCardMarkdown.plainTitle(markdown),
            "Ship v3.2 with release notes?"
        )

        let snakeCase = "> Check `ask_user_question` behaviour"
        XCTAssertEqual(
            QuestionCardMarkdown.plainTitle(snakeCase),
            "Check ask_user_question behaviour"
        )
    }

    func testAllowedLinkPolicyMatchesReadOnlyTrustBoundary() {
        XCTAssertTrue(QuestionCardMarkdown.isAllowedLink(URL(string: "https://example.com")!))
        XCTAssertTrue(QuestionCardMarkdown.isAllowedLink(URL(string: "mailto:test@example.com")!))
        XCTAssertTrue(QuestionCardMarkdown.isAllowedLink(URL(string: "ripul://open-chat?id=cli_1")!))
        XCTAssertTrue(QuestionCardMarkdown.isAllowedLink(URL(string: "ripul://chat/cli_1")!))
        XCTAssertTrue(QuestionCardMarkdown.isAllowedLink(URL(string: "ripul://chat-reference?ref=1")!))

        XCTAssertFalse(QuestionCardMarkdown.isAllowedLink(URL(string: "ripul://perf?send=1")!))
        XCTAssertFalse(QuestionCardMarkdown.isAllowedLink(URL(string: "ripul://siri-command?text=hi")!))
        XCTAssertFalse(QuestionCardMarkdown.isAllowedLink(URL(string: "javascript:alert(1)")!))
        XCTAssertFalse(QuestionCardMarkdown.isAllowedLink(URL(string: "file:///etc/passwd")!))
    }
}
