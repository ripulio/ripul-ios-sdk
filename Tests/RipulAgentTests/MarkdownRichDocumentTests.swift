import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulUI

final class MarkdownRichDocumentTests: XCTestCase {
    func testRoundTripsHeadingsAndInlineFormatting() {
        let source = """
        # Main Title

        ## Steps to Reproduce

        Open **Settings** and tap *Profile* with ~~legacy~~ `flag=true` or ***both***.

        See [the docs](https://ripul.io/docs) for details.
        """

        let blocks = MarkdownRichDocument.parse(source)
        XCTAssertEqual(blocks.count, 4)
        XCTAssertEqual(blocks[0].kind, .heading(level: 1))
        XCTAssertEqual(blocks[0].plainText, "Main Title")
        XCTAssertEqual(blocks[1].kind, .heading(level: 2))
        XCTAssertEqual(blocks[1].plainText, "Steps to Reproduce")

        let serialized = MarkdownRichDocument.serialize(blocks)
        XCTAssertTrue(serialized.contains("# Main Title"))
        XCTAssertTrue(serialized.contains("## Steps to Reproduce"))
        XCTAssertTrue(serialized.contains("**Settings**"))
        XCTAssertTrue(serialized.contains("*Profile*"))
        XCTAssertTrue(serialized.contains("~~legacy~~"))
        XCTAssertTrue(serialized.contains("`flag=true`"))
        XCTAssertTrue(serialized.contains("***both***"))
        XCTAssertTrue(serialized.contains("[the docs](https://ripul.io/docs)"))

        // Second round-trip is identical (idempotent)
        let reparsed = MarkdownRichDocument.parse(serialized)
        XCTAssertEqual(MarkdownRichDocument.serialize(reparsed), serialized)
    }

    func testRoundTripsBulletOrderedAndTaskLists() {
        let source = """
        - First bullet
        - Second bullet
          - Nested bullet

        1. Step one
        2. Step two

        - [ ] Unchecked task
        - [x] Completed task
        """

        let blocks = MarkdownRichDocument.parse(source)
        XCTAssertEqual(blocks.map(\.kind), [
            .bulletItem(depth: 0),
            .bulletItem(depth: 0),
            .bulletItem(depth: 1),
            .orderedItem(number: 1, depth: 0),
            .orderedItem(number: 2, depth: 0),
            .taskItem(checked: false, depth: 0),
            .taskItem(checked: true, depth: 0),
        ])

        let serialized = MarkdownRichDocument.serialize(blocks)
        XCTAssertTrue(serialized.contains("- First bullet\n- Second bullet\n  - Nested bullet"))
        XCTAssertTrue(serialized.contains("1. Step one\n2. Step two"))
        XCTAssertTrue(serialized.contains("- [ ] Unchecked task\n- [x] Completed task"))
    }

    func testRoundTripsCodeBlockBlockquoteDividerAndPreservesTableRaw() {
        let source = """
        > Expected 200 OK
        > Received 500 error

        ```swift
        let count = 42
        print(count)
        ```

        ---

        | Col A | Col B |
        | --- | --- |
        | 1 | 2 |
        """

        let blocks = MarkdownRichDocument.parse(source)
        XCTAssertTrue(blocks.contains(where: { $0.kind == .blockquote }))
        XCTAssertTrue(blocks.contains(where: { $0.kind == .codeBlock(language: "swift") }))
        XCTAssertTrue(blocks.contains(where: { $0.kind == .thematicBreak }))
        XCTAssertTrue(blocks.contains(where: { $0.kind == .rawBlock }))

        let serialized = MarkdownRichDocument.serialize(blocks)
        XCTAssertTrue(serialized.contains("> Expected 200 OK"))
        XCTAssertTrue(serialized.contains("```swift\nlet count = 42\nprint(count)\n```"))
        XCTAssertTrue(serialized.contains("---"))
        XCTAssertTrue(serialized.contains("| Col A | Col B |"))
        XCTAssertTrue(serialized.contains("| 1 | 2 |"))
    }

    func testPushesBoundaryWhitespaceOutsideEmphasisDelimiters() {
        let runs = [
            MarkdownRichRun(text: "Tap", traits: []),
            MarkdownRichRun(text: " Save ", traits: [.bold]),
            MarkdownRichRun(text: "now", traits: []),
        ]
        XCTAssertEqual(MarkdownRichDocument.serializeRuns(runs), "Tap **Save** now")
    }

    func testEscapesInlineCodeContainingBackticks() {
        let runs = [
            MarkdownRichRun(text: "Use ", traits: []),
            MarkdownRichRun(text: "`foo`", traits: [.code]),
        ]
        XCTAssertEqual(MarkdownRichDocument.serializeRuns(runs), "Use `` `foo` ``")
    }

    func testMarkdownSourceFormattingWrapAndToggle() {
        let bold = MarkdownSourceFormatting.apply(.bold, to: "Hello world", selection: NSRange(location: 6, length: 5))
        XCTAssertEqual(bold.text, "Hello **world**")
        XCTAssertEqual(bold.selection, NSRange(location: 8, length: 5))

        let unbold = MarkdownSourceFormatting.apply(.bold, to: bold.text, selection: bold.selection)
        XCTAssertEqual(unbold.text, "Hello world")
        XCTAssertEqual(unbold.selection, NSRange(location: 6, length: 5))

        let h2 = MarkdownSourceFormatting.apply(.heading(2), to: "Repro steps", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(h2.text, "## Repro steps")

        let task = MarkdownSourceFormatting.apply(.taskList, to: "- item one", selection: NSRange(location: 2, length: 0))
        XCTAssertEqual(task.text, "- [ ] item one")

        let link = MarkdownSourceFormatting.apply(.link(title: "Ripul", url: "https://ripul.io"), to: "Visit ", selection: NSRange(location: 6, length: 0))
        XCTAssertEqual(link.text, "Visit [Ripul](https://ripul.io)")
    }
}
