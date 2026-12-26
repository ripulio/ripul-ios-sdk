import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

final class CmsInlineFormAndChipsTests: XCTestCase {
    func testFormDefRoundTripsNumberStartBadgeStyleAndSectionTitleDescription() throws {
        let json = """
        {
          "style": "numberedCards",
          "numberStart": 2,
          "badgeStyle": "progress",
          "submitLabel": "Save",
          "sections": [
            { "title": "Step two", "description": "{period_label}", "items": ["region"] },
            { "heading": "Step three", "items": ["code"] }
          ]
        }
        """
        let form = try JSONDecoder().decode(CmsFormDef.self, from: Data(json.utf8))
        XCTAssertEqual(form.style, "numberedCards")
        XCTAssertEqual(form.numberStart, 2)
        XCTAssertEqual(form.badgeStyle, "progress")
        XCTAssertEqual(form.sections.count, 2)
        XCTAssertEqual(form.sections[0].heading, "Step two")
        XCTAssertEqual(form.sections[0].description, "{period_label}")
        XCTAssertEqual(form.sections[1].heading, "Step three")
        XCTAssertNil(form.sections[1].description)

        let encoded = try JSONEncoder().encode(form)
        let roundTripped = try JSONDecoder().decode(CmsFormDef.self, from: encoded)
        XCTAssertEqual(roundTripped, form)
    }

    func testChipsChoiceStyleAndHelpActionDecode() throws {
        let json = """
        {
          "name": "region",
          "label": "Region",
          "type": "string",
          "required": true,
          "choiceStyle": "chips",
          "options": {
            "strict": true,
            "choices": [
              { "value": "north", "label": "North" },
              { "value": "south", "label": "South" }
            ]
          },
          "helpAction": {
            "title": "About regions",
            "body": "Choose where you are registered.",
            "url": "https://example.com/help",
            "linkLabel": "Read guide"
          }
        }
        """
        let input = try JSONDecoder().decode(CmsActionInputDef.self, from: Data(json.utf8))
        XCTAssertEqual(CmsActionForm.choiceStyle(input, themeInputs: nil), "chips")
        XCTAssertEqual(input.helpAction?.title, "About regions")
        XCTAssertEqual(input.helpAction?.url, "https://example.com/help")
        XCTAssertEqual(input.helpAction?.linkLabel, "Read guide")
    }

    func testMaxFromAndMinFromCrossFieldValidation() throws {
        let json = """
        [
          { "name": "gross", "label": "Gross", "type": "float", "required": true },
          {
            "name": "tax",
            "label": "Tax",
            "type": "float",
            "required": true,
            "maxFrom": { "input": "gross", "message": "Tax cannot exceed gross." }
          },
          {
            "name": "floor_check",
            "label": "Floor",
            "type": "float",
            "required": false,
            "minFrom": "tax"
          }
        ]
        """
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(json.utf8))

        let failing = CmsActionForm.validate(inputs, draft: [
            "gross": .text("100"),
            "tax": .text("150"),
            "floor_check": .text("50"),
        ])
        XCTAssertFalse(failing.ready)
        XCTAssertEqual(failing.errors.first(where: { $0.field == "tax" })?.message, "Tax cannot exceed gross.")
        XCTAssertEqual(failing.errors.first(where: { $0.field == "floor_check" })?.message, "Floor must be at least Tax.")

        let equalValid = CmsActionForm.validate(inputs, draft: [
            "gross": .text("100"),
            "tax": .text("100"),
            "floor_check": .text("100"),
        ])
        XCTAssertTrue(equalValid.ready)
        XCTAssertTrue(equalValid.errors.isEmpty)
    }

    func testStructuredInlineSavePreservesTypedParamsWithoutDoubleWrapping() throws {
        let json = """
        [
          { "name": "job_id", "label": "Job", "type": "integer", "required": true, "hidden": true },
          { "name": "country", "label": "Country", "type": "string", "required": true },
          { "name": "auto_tax", "label": "Auto", "type": "boolean", "required": false },
          { "name": "extra_id", "label": "Extra", "type": "integer", "required": false, "hidden": true }
        ]
        """
        let inputs = try JSONDecoder().decode([CmsActionInputDef].self, from: Data(json.utf8))
        let check = CmsActionForm.validate(inputs, draft: [
            "job_id": .text("21"),
            "country": .text("uk - england"),
            "auto_tax": .bool(true),
        ])
        XCTAssertTrue(check.ready)

        let sheetParams = CmsListSave.parentParams(inputs, values: check.values)
        let merged = CmsRecordFormBlockView.mergeStructuredParams(
            inputs: inputs,
            params: sheetParams,
            paramMap: [
                "job_id": .string("{job_id}"),
                "extra_id": .string("{extra_id}"),
            ],
            row: [
                "job_id": .number(21),
                "extra_id": .number(77),
            ]
        )

        XCTAssertEqual(merged["job_id"], .object(["value": .string("21"), "type": .string("integer")]))
        XCTAssertEqual(merged["country"], .object(["value": .string("uk - england"), "type": .string("string")]))
        XCTAssertEqual(merged["auto_tax"], .object(["value": .string("true"), "type": .string("boolean")]))
        XCTAssertEqual(merged["extra_id"], .object(["value": .string("77"), "type": .string("integer")]))
    }
}
