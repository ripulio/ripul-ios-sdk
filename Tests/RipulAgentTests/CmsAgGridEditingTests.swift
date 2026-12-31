import XCTest
@testable import RipulCmsUI

final class CmsAgGridEditingTests: XCTestCase {

    // MARK: - Layout & fixed-height overflow prevention

    func testFixedFrameHeightDelegatesScrollSizingToContainer() {
        var frame = CmsBlockFrame()
        frame.size = "fixed"
        frame.fixedValue = "320px"
        XCTAssertEqual(CmsAgGridLayout.fixedFrameHeight(of: frame), 320)
        // Must return nil so inner ScrollView flexes inside the 320pt frame instead of forcing 400pt and overflowing.
        XCTAssertNil(CmsAgGridLayout.effectiveScrollHeight(frame: frame, props: [:]))
        XCTAssertNil(CmsAgGridLayout.effectiveScrollHeight(frame: frame, props: ["height": .string("500px")]))
    }

    func testUnfixedFrameUsesExplicitHeightOrDefault400() {
        XCTAssertNil(CmsAgGridLayout.fixedFrameHeight(of: nil))
        var hug = CmsBlockFrame()
        hug.size = "hug"
        XCTAssertNil(CmsAgGridLayout.fixedFrameHeight(of: hug))
        XCTAssertEqual(CmsAgGridLayout.effectiveScrollHeight(frame: nil, props: [:]), 400)
        XCTAssertEqual(CmsAgGridLayout.effectiveScrollHeight(frame: nil, props: ["height": .string("260px")]), 260)
    }

    func testAutoViewToggleEnablesForWideAutoGridsOnly() {
        // Explicit toggle always wins.
        XCTAssertTrue(CmsAgGridLayout.showsViewToggle(props: ["nativeViewToggle": .bool(true), "nativePresentation": .string("list")], visibleColumnCount: 2))
        // Wide auto grid (e.g. Rewards Try it with 8 columns) enables toggle automatically.
        XCTAssertTrue(CmsAgGridLayout.showsViewToggle(props: ["nativePresentation": .string("auto"), "nativeViewToggle": .bool(false)], visibleColumnCount: 8))
        // Narrow auto grid (<= 3 columns) stays clean without toggle.
        XCTAssertFalse(CmsAgGridLayout.showsViewToggle(props: ["nativePresentation": .string("auto")], visibleColumnCount: 3))
        // Explicitly curated list or nativeColumns stays untouched.
        XCTAssertFalse(CmsAgGridLayout.showsViewToggle(props: ["nativePresentation": .string("list")], visibleColumnCount: 8))
        XCTAssertFalse(CmsAgGridLayout.showsViewToggle(props: ["nativePresentation": .string("auto"), "nativeColumns": .string("label,points")], visibleColumnCount: 8))
    }

    // MARK: - SQL param extraction & site cache projection

    func testSqlParamExtractionDeduplicatesInOrder() {
        let sql = "UPDATE sandsend_reward_examples SET label = @label, first_night = substr(@first_night, 1, 10), nights = CAST(@nights AS INTEGER), amount = CAST(@amount AS REAL) WHERE id = @id AND label <> @label"
        XCTAssertEqual(CmsSqlParams.extract(from: sql), ["label", "first_night", "nights", "amount", "id"])
        XCTAssertEqual(CmsSqlParams.extract(from: "SELECT 1"), [])
    }

    func testMutationDecodeExtractsSqlParamsWithoutExposingRawSqlInCache() throws {
        let raw: [String: Any] = [
            "cmsDefinitionId": "sandsend",
            "cms": [
                "pages": [["id": "p1", "slug": "rewards", "title": "Rewards", "bodyType": "blocks", "body": ""]],
                "mutations": [[
                    "slug": "sandsend_reward_examples_save",
                    "name": "Rewards: save an example",
                    "sql": "UPDATE sandsend_reward_examples SET label = @label, nights = @nights WHERE id = @id",
                    "requiredRoles": ["owner", "admin"],
                ]],
                "tables": [[
                    "slug": "sandsend_reward_examples",
                    "name": "Rewards examples",
                    "primaryKey": ["id"],
                    "editRoles": ["owner", "admin"],
                    "rlsPolicies": [["anyOf": []]],
                    "columns": [
                        ["name": "id", "type": "integer"],
                        ["name": "label", "type": "string", "label": "Example"],
                    ],
                ]],
            ],
        ]
        let data = try CmsSiteCache.project(raw, expected: "sandsend")
        let projected = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let cms = try XCTUnwrap(projected["cms"] as? [String: Any])
        let mut = try XCTUnwrap((cms["mutations"] as? [[String: Any]])?.first)
        XCTAssertNil(mut["sql"], "Raw SQL must never be persisted in the site cache")
        XCTAssertEqual(mut["sqlParams"] as? [String], ["label", "nights", "id"])
        XCTAssertEqual(mut["requiredRoles"] as? [String], ["owner", "admin"])

        let table = try XCTUnwrap((cms["tables"] as? [[String: Any]])?.first)
        XCTAssertNil(table["rlsPolicies"], "RLS policies are server-only")
        XCTAssertEqual(table["slug"] as? String, "sandsend_reward_examples")

        let snap = try XCTUnwrap(CmsSiteSnapshot.decode(from: data))
        XCTAssertEqual(snap.mutations.first?.sqlParams, ["label", "nights", "id"])
        XCTAssertEqual(snap.tables.first?.slug, "sandsend_reward_examples")
        XCTAssertEqual(snap.tables.first?.columns.count, 2)
    }

    // MARK: - Generic native form derivation for editable grids

    func testExamplesGridDerivesEditableFieldsExcludingPkAndComputedColumns() {
        let table = CmsTableDef(
            slug: "sandsend_reward_examples",
            name: "Rewards examples",
            primaryKey: ["id"],
            editRoles: ["owner", "admin"],
            columns: [
                CmsTableColumnDef(name: "id", type: "integer"),
                CmsTableColumnDef(name: "label", type: "string", description: "What the example is."),
                CmsTableColumnDef(name: "first_night", type: "date"),
                CmsTableColumnDef(name: "nights", type: "integer"),
                CmsTableColumnDef(name: "amount", type: "float"),
            ]
        )
        let mutation = CmsMutationDef(
            slug: "sandsend_reward_examples_save",
            name: "Rewards: save an example",
            sqlParams: ["label", "first_night", "nights", "amount", "id"]
        )
        let cols: [CmsAgGridEditing.ColumnSpec] = [
            .init(key: "label", valueFrom: "label", label: "Example", visible: true, format: nil),
            .init(key: "first_night", valueFrom: "first_night", label: "First night", visible: true, format: nil),
            .init(key: "nights", valueFrom: "nights", label: "Nights", visible: true, format: nil),
            .init(key: "amount", valueFrom: "amount", label: "Price (£)", visible: true, format: nil),
            .init(key: "points", valueFrom: "points", label: "Points", visible: true, format: "#,##0"),
            .init(key: "worth_normal", valueFrom: "worth_normal", label: "Worth, normal weeks", visible: true, format: nil),
            .init(key: "id", valueFrom: "id", label: "Id", visible: false, format: nil),
        ]
        let row: [String: CmsJSON] = [
            "id": .number(1),
            "label": .string("One night in February, Sag Harbour"),
            "first_night": .string("2027-02-08"),
            "nights": .number(1),
            "amount": .number(356),
            "points": .number(156),
        ]

        let inputs = CmsAgGridEditing.formInputs(mutation: mutation, table: table, columns: cols, row: row, isInsert: false)
        XCTAssertEqual(inputs.map(\.name), ["label", "first_night", "nights", "amount"])
        XCTAssertEqual(inputs.map(\.type), ["string", "date", "integer", "float"])
        XCTAssertEqual(inputs.map(\.label), ["Example", "First night", "Nights", "Price (£)"])

        let initial = CmsAgGridEditing.initialValues(for: inputs, row: row, table: table, isInsert: false)
        XCTAssertEqual(initial["first_night"], .string("2027-02-08"))
        XCTAssertEqual(initial["amount"], .number(356))

        let title = CmsAgGridEditing.sheetTitle(mutation: mutation, table: table, columns: cols, row: row, isInsert: false)
        XCTAssertEqual(title, "One night in February, Sag Harbour")

        // Saving must carry non-edited @id from the row so SQL WHERE id = @id binds cleanly.
        let submitted: [String: CmsJSON] = [
            "label": CmsParameterKinds.typedParam("Two nights in February", type: "string"),
            "first_night": CmsParameterKinds.typedParam("2027-02-08", type: "date"),
            "nights": CmsParameterKinds.typedParam("2", type: "integer"),
            "amount": CmsParameterKinds.typedParam("512", type: "float"),
        ]
        let payload = CmsAgGridEditing.buildSaveParams(mutation: mutation, inputs: inputs, submitted: submitted, row: row, isInsert: false)
        XCTAssertEqual(payload["id"]?.objectValue?["value"], .string("1"))
        XCTAssertEqual(payload["nights"]?.objectValue?["value"], .string("2"))
    }

    func testSettingsRowSurfacesRowHelpAndTitleForSingleEditableField() {
        let mutation = CmsMutationDef(slug: "sandsend_reward_settings_save", name: "Save setting", sqlParams: ["value", "id"])
        let cols: [CmsAgGridEditing.ColumnSpec] = [
            .init(key: "label", valueFrom: "label", label: "Setting", visible: true, format: nil),
            .init(key: "value", valueFrom: "value", label: "Value", visible: true, format: nil),
            .init(key: "help", valueFrom: "help", label: "How it is used", visible: true, format: nil),
            .init(key: "id", valueFrom: "id", label: "Id", visible: false, format: nil),
        ]
        let row: [String: CmsJSON] = [
            "id": .string("fee_per_stay"),
            "label": .string("Cleaning fee per stay (£)"),
            "value": .string("200"),
            "help": .string("Taken off the stay total before points are worked out."),
        ]

        let inputs = CmsAgGridEditing.formInputs(mutation: mutation, table: nil, columns: cols, row: row, isInsert: false)
        XCTAssertEqual(inputs.map(\.name), ["value"])
        XCTAssertEqual(inputs.first?.description, "Taken off the stay total before points are worked out.")
        XCTAssertEqual(CmsAgGridEditing.sheetTitle(mutation: mutation, table: nil, columns: cols, row: row, isInsert: false), "Cleaning fee per stay (£)")
    }

    func testInsertSkipsParamSourcesAndAppliesDefaultsAndBindsOptionalNulls() {
        let mutation = CmsMutationDef(
            slug: "sandsend_reward_points_adjust",
            name: "Give or take points",
            paramSources: ["email": CmsQueryParamSource(sourceQuerySlug: "sandsend_reward_balances", column: "email")],
            sqlParams: ["email", "points", "note"]
        )
        let table = CmsTableDef(
            slug: "sandsend_reward_points",
            primaryKey: ["id"],
            columns: [
                CmsTableColumnDef(name: "id", type: "string"),
                CmsTableColumnDef(name: "email", type: "string"),
                CmsTableColumnDef(name: "points", type: "integer"),
                CmsTableColumnDef(name: "note", type: "string", nullable: true),
            ]
        )
        let inputs = CmsAgGridEditing.formInputs(mutation: mutation, table: table, columns: [], row: [:], isInsert: true)
        XCTAssertEqual(inputs.map(\.name), ["points", "note"])
        XCTAssertEqual(inputs.map(\.type), ["integer", "string"])

        // Absent optional @note still binds as explicit null; @email stays unbound for runtime paramSources.
        let payload = CmsAgGridEditing.buildSaveParams(
            mutation: mutation,
            inputs: inputs,
            submitted: ["points": CmsParameterKinds.typedParam("50", type: "integer")],
            row: [:],
            isInsert: true
        )
        XCTAssertNil(payload["email"])
        XCTAssertEqual(payload["points"]?.objectValue?["value"], .string("50"))
        XCTAssertEqual(payload["note"]?.objectValue?["value"], .null)
    }

    func testSeasonsDateColumnsInferredAsDateAndInsertDefaultsApplied() {
        let mutation = CmsMutationDef(
            slug: "sandsend_reward_seasons_add",
            name: "Add a season",
            sqlParams: ["band", "name", "first_night", "last_night", "note"]
        )
        let table = CmsTableDef(
            slug: "sandsend_reward_seasons",
            primaryKey: ["id"],
            columns: [
                CmsTableColumnDef(name: "id", type: "integer"),
                CmsTableColumnDef(name: "band", type: "string", defaultValue: .string("'quiet'")),
                CmsTableColumnDef(name: "name", type: "string"),
                CmsTableColumnDef(name: "note", type: "string", nullable: true),
            ]
        )
        let cols: [CmsAgGridEditing.ColumnSpec] = [
            .init(key: "name", valueFrom: "name", label: "Season", visible: true, format: nil),
            .init(key: "band", valueFrom: "band", label: "Kind", visible: true, format: nil),
            .init(key: "first_night", valueFrom: "first_night", label: "First night", visible: true, format: nil),
            .init(key: "last_night", valueFrom: "last_night", label: "Last night", visible: true, format: nil),
            .init(key: "note", valueFrom: "note", label: "Note", visible: true, format: nil),
        ]
        let inputs = CmsAgGridEditing.formInputs(mutation: mutation, table: table, columns: cols, row: [:], isInsert: true)
        XCTAssertEqual(inputs.map(\.name), ["name", "band", "first_night", "last_night", "note"])
        XCTAssertEqual(inputs.first(where: { $0.name == "first_night" })?.type, "date")
        XCTAssertEqual(inputs.first(where: { $0.name == "last_night" })?.type, "date")

        let initial = CmsAgGridEditing.initialValues(for: inputs, row: [:], table: table, isInsert: true)
        XCTAssertEqual(initial["band"], .string("quiet"))
    }

    func testRoleGateAndDeleteResolution() {
        let table = CmsTableDef(slug: "sandsend_reward_examples", primaryKey: ["id"], editRoles: ["owner", "admin"])
        let mut = CmsMutationDef(slug: "sandsend_reward_examples_save")
        let owner = CmsPortalMembership(isMember: true, role: "owner")
        let manager = CmsPortalMembership(isMember: true, role: "manager")
        let guest = CmsPortalMembership(isMember: false)

        XCTAssertTrue(CmsAgGridEditing.canEdit(table: table, mutation: mut, membership: owner, isSiteScoped: true, readOnlyReason: nil))
        XCTAssertFalse(CmsAgGridEditing.canEdit(table: table, mutation: mut, membership: manager, isSiteScoped: true, readOnlyReason: nil))
        XCTAssertFalse(CmsAgGridEditing.canEdit(table: table, mutation: mut, membership: guest, isSiteScoped: true, readOnlyReason: nil))
        XCTAssertFalse(CmsAgGridEditing.canEdit(table: table, mutation: mut, membership: owner, isSiteScoped: true, readOnlyReason: "Read only"))

        let delMut = CmsMutationDef(slug: "sandsend_reward_examples_delete", sqlParams: ["id"])
        let resolved = CmsAgGridEditing.resolveDeleteMutationSlug(
            props: ["enableRowDelete": .bool(true), "tableSlug": .string("sandsend_reward_examples")],
            mutations: [delMut.slug: delMut]
        )
        XCTAssertEqual(resolved, "sandsend_reward_examples_delete")
        let delParams = CmsAgGridEditing.buildDeleteParams(mutation: delMut, row: ["id": .number(42), "label": .string("Test")])
        XCTAssertEqual(delParams.keys.sorted(), ["id"])
        XCTAssertEqual(delParams["id"]?.objectValue?["value"], .string("42"))
    }
}
