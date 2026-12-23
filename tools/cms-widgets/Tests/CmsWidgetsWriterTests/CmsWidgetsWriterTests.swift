@testable import CmsWidgetsWriter
import RipulAgent
import XCTest

final class CmsWidgetsWriterTests: XCTestCase {
    /// The widget the web and the phone are both held to.
    private func widget() throws -> [String: CmsJSON] {
        let repo = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let cases = repo.appendingPathComponent("chrome-extension/packages/shared-types/src/cmsWidgets.cases.json")
        return try XCTUnwrap(JSONDecoder().decode(CmsJSON.self, from: Data(contentsOf: cases)).objectValue?.object("widget"))
    }

    private func write(_ widgets: [[String: CmsJSON]], group: CmsWidgetsWriter.AppGroup = .id("group.com.example")) throws -> String {
        let site = CmsJSON.object(["cmsDefinitionId": .string("cms_1"), "cms": .object([
            "widgets": .array(widgets.map(CmsJSON.object)),
            "theme": .object(["palette": .object(["primary": .string("#6F2D80")])]),
        ])])
        return try CmsWidgetsWriter(site: JSONEncoder().encode(site), style: "Light").swift(appGroup: group)
    }

    private func changed(_ widget: [String: CmsJSON], _ change: [String: CmsJSON]) -> [String: CmsJSON] {
        widget.merging(change) { _, new in new }
    }

    func testItWritesWhatAppleReadsFromTheBuild() throws {
        let rota = try widget()
        let plain = changed(rota, ["slug": .string("next-shift"), "kind": .null, "options": .null, "layouts": .object(["large": .object(["kind": .string("spacer")])]),
                                   "name": .string(#"The "next" one"#)])
        let swift = try write([rota, plain])
        for line in [
            "        CmsEditableWidget<RotaWidget, JobSettings>()\n        CmsWidget<NextShiftWidget>()\n",
            #"private let sharedGroup = "group.com.example""#,
            #"    static let kind = "RotaMedium", slug = "rota""#,
            #"    static let name: LocalizedStringResource = "Rota""#,
            #"    static let about: LocalizedStringResource = "Your next shifts""#,
            "    static let families: [WidgetFamily] = [.systemSmall, .systemMedium]",
            #"    static let kind = "next-shift", slug = "next-shift""#,
            #"    static let name: LocalizedStringResource = "The \"next\" one""#,
            "    static let families: [WidgetFamily] = [.systemLarge]",
            ##"  "look": \#(look)"##,
            "struct JobSettings: CmsWidgetSettings, CustomIntentMigratedAppIntent {",
            #"    static let intentClassName = "OldIntent""#,
            #"    @Parameter(title: "Job") var jobs: JobChoice?"#,
            #"        ["job": jobs?.id].compactMapValues { $0 }"#,
            #"        return (RotaWidget.choices("job"))"#,
        ] { XCTAssertTrue(swift.contains(line), "not written: \(line)") }
        XCTAssertFalse(swift.contains(#""dark""#), "an app that is only light has one palette")
        XCTAssertTrue(try write([rota], group: .infoKey("APP_GROUP")).contains(#"Bundle.main.object(forInfoDictionaryKey: "APP_GROUP") as? String ?? """#))
    }

    func testWidgetsWithTheSameSettingShareIt() throws {
        let rota = try widget(), second = changed(rota, ["slug": .string("pay"), "name": .string("Pay"), "kind": .string("Pay")])
        let shared = try write([rota, second])
        XCTAssertTrue(shared.contains("/// Edit Widget on Rota and Pay.\nstruct JobSettings"))
        XCTAssertTrue(shared.contains(#"(RotaWidget.choices("job") + PayWidget.choices("job"))"#))
        let own = changed(second, ["options": .array([.object(["id": .string("job"), "label": .string("Which job"), "rows": .string("week"), "value": .string("job_id")])])])
        let apart = try write([rota, own])
        XCTAssertTrue(apart.contains("CmsEditableWidget<PayWidget, PayJobSettings>()"))
        XCTAssertTrue(apart.contains("struct PayJobSettings: CmsWidgetSettings {\n    static let title"), "it replaces nothing")
        XCTAssertTrue(apart.contains(#"    @Parameter(title: "Which job") var job: PayJobChoice?"#))
    }

    func testOnlyWhatAppleReadsNeedsANewBuild() throws {
        let rota = try widget(), before = CmsWidgetsWriter.fixed(try write([rota]))
        let live = changed(rota, ["layouts": .object(["small": .object(["kind": .string("spacer")]), "medium": .object(["kind": .string("spacer")])]), "colors": .null])
        XCTAssertEqual(CmsWidgetsWriter.fixed(try write([live])), before)
        XCTAssertNotEqual(CmsWidgetsWriter.fixed(try write([changed(rota, ["name": .string("Shifts")])])), before)
        XCTAssertNotEqual(CmsWidgetsWriter.fixed(try write([changed(rota, ["layouts": .object(["small": .object(["kind": .string("spacer")])])])])), before)
    }

    func testItSaysWhyItCannot() {
        for (site, why) in [(#"{"valid": true}"#, "has no id"), (#"{"id": "cms_1", "widgets": []}"#, "has no widgets"),
                            (#"{"id": "cms_1", "widgets": [{"slug": "a"}]}"#, "no layout for a size"),
                            (#"{"id": "cms_1", "widgets": [{"slug": "a_b"}, {"slug": "a-b"}]}"#, "would both be ABWidget")] {
            XCTAssertThrowsError(try CmsWidgetsWriter(site: Data(site.utf8)).swift(appGroup: .id("g"))) { error in
                XCTAssertTrue(error.localizedDescription.contains(why), error.localizedDescription)
            }
        }
    }
}
