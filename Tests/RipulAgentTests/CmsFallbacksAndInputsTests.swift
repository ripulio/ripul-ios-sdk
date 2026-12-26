import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

final class CmsFallbacksAndInputsTests: XCTestCase {
    func testMarkdownAndTagsControlsAndNormalization() {
        let md = CmsActionInputDef(name: "description", label: "Description", type: "markdown")
        let tags = CmsActionInputDef(name: "labels", label: "Labels", type: "tags", required: true)

        XCTAssertEqual(CmsActionForm.control(for: md), .markdown)
        XCTAssertEqual(CmsActionForm.control(for: tags), .tags)

        let draft = CmsActionForm.draft(
            [md, tags],
            values: [
                "description": .string("## Steps\n- Tap save"),
                "labels": .array([.string("ios"), .string(" Crash "), .string("IOS")]),
            ]
        )
        XCTAssertEqual(draft["description"], .text("## Steps\n- Tap save"))
        XCTAssertEqual(draft["labels"], .tags(["ios", "Crash"]))

        let validated = CmsActionForm.validate([md, tags], draft: draft)
        XCTAssertTrue(validated.ready)
        XCTAssertEqual(validated.values["description"], .string("## Steps\n- Tap save"))
        XCTAssertEqual(validated.values["labels"], .array([.string("ios"), .string("Crash")]))
    }

    func testTagsValueParsesJsonStringAndCommaList() {
        XCTAssertEqual(CmsActionForm.tagsValue(.string("[\"bug\",\"ux\",\"BUG\"]")), ["bug", "ux"])
        XCTAssertEqual(CmsActionForm.tagsValue(.string("ios, catalyst , , web")), ["ios", "catalyst", "web"])
    }

    func testUnknownInputTypeDegradesOrPreservesExistingValue() {
        var degraded = CmsActionInputDef(name: "notes", label: "Notes", type: "rich_v99")
        degraded.fallbackType = "multiline"
        let locked = CmsActionInputDef(name: "biometric", label: "Biometric", type: "biometric_v2")

        XCTAssertEqual(CmsActionForm.control(for: degraded), .multiline)
        XCTAssertEqual(CmsActionForm.control(for: locked), .unsupported)

        let draft = CmsActionForm.draft(
            [degraded, locked],
            values: [
                "notes": .string("Existing note"),
                "biometric": .string("opaque_token_123"),
            ]
        )
        XCTAssertEqual(draft["notes"], .text("Existing note"))
        XCTAssertEqual(draft["biometric"], .preserved(.string("opaque_token_123")))

        let validated = CmsActionForm.validate([degraded, locked], draft: draft)
        XCTAssertTrue(validated.ready)
        XCTAssertEqual(validated.values["notes"], .string("Existing note"))
        XCTAssertEqual(validated.values["biometric"], .string("opaque_token_123"))
    }

    func testBlockFallbackDecodingAndCapabilitiesAdvertisement() throws {
        let json = """
        {
          "id": "blk_future",
          "type": "futureWidgetV9",
          "name": "Future Widget",
          "props": {
            "fallback": {
              "id": "blk_fallback",
              "type": "text",
              "props": { "text": "Fallback content" }
            }
          }
        }
        """
        let block = try JSONDecoder().decode(CmsBlock.self, from: Data(json.utf8))
        XCTAssertEqual(block.fallbackBlock?.id, "blk_fallback")
        XCTAssertEqual(block.fallbackBlock?.type, "text")

        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("input.markdown"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("input.tags"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("input.fallback@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.fallback@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.comments"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.filterBar"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("mutation.conflict@1"))
    }

    func testMutationConflictParses409PayloadAndFormatsSummary() {
        let body = """
        {
          "error": "Possible duplicate bug",
          "conflict": {
            "code": "possible_duplicate",
            "retryParam": "force",
            "confirmLabel": "File anyway",
            "items": [
              { "number": 42, "title": "Crash on save" },
              { "number": 43, "title": "Save button stuck" }
            ]
          }
        }
        """
        let parsed = CmsMutationConflict.parse(status: 409, body: body)
        XCTAssertEqual(parsed.message, "Possible duplicate bug")
        XCTAssertEqual(parsed.conflict?.retryParam, "force")
        XCTAssertEqual(parsed.conflict?.confirmLabel, "File anyway")
        XCTAssertEqual(parsed.conflict?.code, "possible_duplicate")
        XCTAssertEqual(parsed.conflict?.items.count, 2)
        XCTAssertEqual(parsed.conflict?.summaryText(), "B42 · Crash on save\nB43 · Save button stuck")

        let nonConflict = CmsMutationConflict.parse(status: 400, body: body)
        XCTAssertNil(nonConflict.conflict)
    }

    func testCardsFormStyleSegmentedChoiceAndRichInputMetadataDecodeAndRoundTrip() throws {
        let json = """
        {
          "enabled": true,
          "operation": "update",
          "inputs": [
            {
              "name": "kind",
              "label": "Kind",
              "type": "string",
              "choiceStyle": "segmented",
              "options": {
                "strict": true,
                "choices": [
                  { "value": "bug", "label": "Bug", "icon": "ladybug", "color": "color.error" },
                  { "value": "feature", "label": "Feature", "icon": "sparkles", "color": "color.primary" }
                ]
              }
            },
            {
              "name": "title",
              "label": "Title",
              "type": "string",
              "look": "headline",
              "placeholder": "Short summary",
              "required": true,
              "validation": { "maxLength": 200 }
            },
            {
              "name": "description",
              "label": "Description",
              "type": "markdown",
              "placeholder": "Steps to reproduce",
              "showTemplates": true
            },
            {
              "name": "platform",
              "label": "Platform",
              "type": "string",
              "icon": "desktopcomputer",
              "suggestions": ["iOS", "Mac", "Web"],
              "suggestionsQuery": { "querySlug": "list_bug_platforms", "valueColumn": "platform" }
            },
            {
              "name": "repoKey",
              "label": "Repository",
              "type": "string",
              "icon": "code",
              "monospace": true
            }
          ],
          "form": {
            "style": "cards",
            "title": "Edit Bug",
            "submitLabel": "Save",
            "sections": [
              { "items": ["kind", "title", "description"] },
              { "heading": "Developer", "collapsible": true, "collapsedHint": "Repo, files", "items": ["repoKey"] }
            ]
          }
        }
        """
        let config = try JSONDecoder().decode(CmsActionConfigDef.self, from: Data(json.utf8))
        XCTAssertEqual(config.form?.style, "cards")
        XCTAssertEqual(config.form?.submitLabel, "Save")
        XCTAssertEqual(config.form?.sections.count, 2)
        XCTAssertNil(config.form?.sections[0].heading)
        XCTAssertEqual(config.form?.sections[1].collapsedHint, "Repo, files")
        XCTAssertTrue(config.form?.sections[1].collapsible == true)

        let kind = try XCTUnwrap(config.inputs?.first { $0.name == "kind" })
        XCTAssertEqual(CmsActionForm.choiceStyle(kind, themeInputs: nil), "segmented")
        XCTAssertEqual(kind.options?.choices.first?.icon, "ladybug")
        XCTAssertEqual(kind.options?.choices.first?.color, "color.error")

        let title = try XCTUnwrap(config.inputs?.first { $0.name == "title" })
        XCTAssertEqual(title.look, "headline")
        XCTAssertEqual(title.placeholder, "Short summary")

        let desc = try XCTUnwrap(config.inputs?.first { $0.name == "description" })
        XCTAssertEqual(desc.showTemplates, true)

        let platform = try XCTUnwrap(config.inputs?.first { $0.name == "platform" })
        XCTAssertEqual(CmsActionForm.control(for: platform), .text)
        XCTAssertEqual(platform.suggestions, ["iOS", "Mac", "Web"])
        XCTAssertEqual(platform.suggestionsQuery?.querySlug, "list_bug_platforms")

        let repo = try XCTUnwrap(config.inputs?.first { $0.name == "repoKey" })
        XCTAssertEqual(repo.monospace, true)
        XCTAssertEqual(repo.icon, "code")

        let encoded = try JSONEncoder().encode(config.form!)
        let decodedForm = try JSONDecoder().decode(CmsFormDef.self, from: encoded)
        XCTAssertEqual(decodedForm.style, "cards")
        XCTAssertEqual(decodedForm.sections[1].collapsedHint, "Repo, files")
    }

    @MainActor
    func testPrimitivesBadgeAndFilteredRepeatAndToolbarLevers() throws {
        let treeJSON: CmsJSON = .object([
            "kind": .string("stack"),
            "children": .array([
                .object([
                    "kind": .string("badge"),
                    "text": .string("B{number}"),
                    "look": .string("neutral"),
                    "fontFamily": .string("code"),
                    "sf": .string("ladybug"),
                ]),
                .object([
                    "kind": .string("repeat"),
                    "rows": .string("events"),
                    "filter": .object(["column": .string("kind"), "equals": .string("status_change")]),
                    "child": .object(["kind": .string("text"), "text": .string("{body}"), "italic": .bool(true)]),
                ]),
            ]),
        ])
        let resolved = CmsPrimitives.resolve(
            treeJSON,
            row: ["number": .number(42)],
            rows: { _ in
                .ready([
                    ["kind": .string("comment"), "body": .string("ignore")],
                    ["kind": .string("status_change"), "body": .string("Verified")],
                ])
            }
        )
        let children = try XCTUnwrap(resolved.root?.children)
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(children[0].text, "B42")
        XCTAssertEqual(children[0].look, "neutral")
        XCTAssertEqual(children[0].color, .role(.mutedText))
        XCTAssertEqual(children[0].fontFamily, "code")
        XCTAssertEqual(children[0].sf, "ladybug")
        XCTAssertEqual(children[1].text, "Verified")
        XCTAssertTrue(children[1].italic)

        let toolbarBlock = CmsBlock(id: "b1", slug: "edit", type: "actionButton", props: ["placement": .string("toolbar")])
        let pinnedTabsBlock = CmsBlock(id: "b2", slug: "tabs", type: "pageTabs", props: ["pinned": .bool(true)])
        let container = CmsPageBlocks.list(items: [toolbarBlock, pinnedTabsBlock], frame: nil)
        XCTAssertEqual(CmsLevers.toolbarButtons(container).map(\.id), ["b1"])
        XCTAssertEqual(CmsLevers.pinnedTabs(container)?.id, "b2")
        XCTAssertTrue(CmsLevers.outOfFlow(toolbarBlock))
        XCTAssertTrue(CmsLevers.outOfFlow(pinnedTabsBlock))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.recordForm"))
    }
}
