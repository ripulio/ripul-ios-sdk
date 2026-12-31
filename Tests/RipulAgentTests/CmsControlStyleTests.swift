import SwiftUI
import XCTest
import RipulCmsCore
import RipulTestSupport
@testable import RipulCmsUI

/// How a site's buttons and fields are drawn (`theme.controlStyles`), as far as the iPhone reads it: held to the web's table, whose
/// built-in `ios` is what the iPhone draws by itself.
final class CmsControlStyleTests: XCTestCase {
    private struct Table: Decodable {
        struct Case: Decodable {
            struct Gives: Decodable { let settings: [String: CmsJSON]? }
            let name: String
            let theme: CmsPortalThemeConfig
            let block: String?
            let gives: Gives
        }
        let words: [String: [String]]
        let styles: [String: CmsJSON]
        let cases: [Case]
    }

    private func table() throws -> Table {
        try JSONDecoder().decode(Table.self, from: Data(contentsOf: RepositoryFixtures.sharedTypes("cmsControlStyles.builtin.json", from: #filePath)))
    }

    private func config(_ json: String) throws -> CmsPortalThemeConfig { try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(json.utf8)) }

    /// What a style says, by the web's paths, so that the two can be compared.
    private func said(_ style: CmsControlStyle) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        out["form.dateTile.surface"] = style.tile.surface.map { .string($0.rawValue) }
        out["form.dateTile.cornerRadius"] = style.tile.cornerRadius.map { .number(Double($0)) }
        out["form.dateTile.minHeight"] = style.tile.minHeight.map { .number(Double($0)) }
        out["form.dateTile.fill.color"] = style.tile.fill.map { .string($0) }
        out["form.dateTile.fill.opacity"] = style.tile.fillOpacity.map { .number($0) }
        out["form.dateTile.line"] = style.tile.line.map { .bool($0) }
        out["form.dateTile.value.size"] = style.tile.valueSize.map { .number(Double($0)) }
        out["field.capsule.surface"] = style.capsule.map { .string($0.rawValue) }
        out["cards.panels.surface"] = style.panel.map { .string($0.rawValue) }
        out["form.separatorWidth"] = style.lineWidth.map { .number(Double($0)) }
        let usual = CmsControlStyle()
        out["button.floating.size"] = style.floatingSize == usual.floatingSize ? nil : .number(Double(style.floatingSize))
        out["button.floating.inset"] = style.floatingInset == usual.floatingInset ? nil : .number(Double(style.floatingInset))
        out["button.floating.lift"] = style.floatingLift == usual.floatingLift ? nil : .number(Double(style.floatingLift))
        for (key, value) in [("height", style.save?.height), ("wideHeight", style.save?.wideHeight), ("minWidth", style.save?.minWidth), ("size", style.save?.size)] {
            out["save.\(key)"] = value.map { .number(Double($0)) }
        }
        return out
    }

    func testReadsWhatTheWebDoes() throws {
        let table = try table(), known = Set(["button.floating.size", "button.floating.inset", "button.floating.lift", "field.capsule.surface", "cards.panels.surface", "form.separatorWidth", "save.height", "save.wideHeight", "save.minWidth", "save.size"])
        XCTAssertGreaterThan(table.cases.count, 8)
        var read = 0
        for item in table.cases where item.block == nil {
            let settings = (item.gives.settings ?? [:]).filter { known.contains($0.key) || $0.key.hasPrefix("form.dateTile.") }
            XCTAssertEqual(said(CmsControlStyle(item.theme)), settings, item.name)
            read += settings.count
        }
        XCTAssertGreaterThan(read, 6, "a case names every one of them")
    }

    /// A site that says nothing is drawn as every iPhone draws it, which is what the table calls `ios`.
    func testSayingNothingIsTheTablesOwn() throws {
        let table = try table(), ios = try XCTUnwrap(table.styles["ios"]?.objectValue)
        func at(_ path: String) -> String? { path.split(separator: ".").reduce(.object(ios)) { ($0 as CmsJSON?)?.objectValue?[String($1)] }?.stringValue }
        XCTAssertEqual([at("form.dateTile.surface"), at("field.capsule.surface"), at("cards.panels.surface")], ["fill", "glass", "fill"])
        for path in ["form.dateTile.surface", "field.capsule.surface", "cards.panels.surface"] {
            XCTAssertEqual(table.words[path], CmsControlStyle.Surface.allCases.map(\.rawValue), path)
        }
        XCTAssertEqual(CmsControlStyle(try config(#"{"defaultControlStyle":"ios","controlStyles":{"ios":{"form":{"dateTile":{"surface":"glass"}}}}}"#)), .init(), "a built-in isn't redefined")
        XCTAssertEqual(CmsControlStyle(nil), .init())
        let round = ios["button"]?.objectValue?["floating"]?.objectValue
        XCTAssertEqual([round?["size"]?.doubleValue, round?["inset"]?.doubleValue, round?["lift"]?.doubleValue],
                       [Double(CmsControlStyle().floatingSize), Double(CmsControlStyle().floatingInset), Double(CmsControlStyle().floatingLift)])
    }

    func testAThemeHasItAndAnotherPlatformMaySayItsOwn() throws {
        let glass = #""controlStyles":{"ours":{"basedOn":"ios","form":{"dateTile":{"surface":"glass","cornerRadius":16,"minHeight":68,"value":{"weight":600}}}}}"#
        let theme = CmsPortalTheme(config: try config("{\"defaultControlStyle\":\"ours\",\(glass)}"))
        XCTAssertEqual(theme.controls.tile.surface, .glass)
        XCTAssertEqual([theme.controls.tile.cornerRadius, theme.controls.tile.minHeight], [16, 68])
        XCTAssertEqual(theme.controls.tile.valueWeight, .semibold)
        // Said for the website alone, the apps are as they were.
        XCTAssertEqual(CmsPortalTheme(config: try config("{\"platforms\":{\"web\":{\"defaultControlStyle\":\"ours\"}},\(glass)}")).controls, .init())
        // A site designed on the web can have it on the iPhone alone.
        XCTAssertEqual(CmsPortalTheme(config: try config("{\"designedFor\":\"web\",\"platforms\":{\"ios\":{\"defaultControlStyle\":\"ours\"}},\(glass)}")).controls.tile.surface, .glass)
        // On Ripul's own screens a site's blocks are Ripul's.
        XCTAssertEqual(CmsPortalTheme(config: try config("{\"defaultControlStyle\":\"ours\",\(glass)}"), source: .host).controls, .init())
    }

    /// A site that says anything of Save has it drawn so, and one that says nothing has the system's button.
    func testSaveIsTheSitesOwnWhereItSaysSo() throws {
        let theme = CmsPortalTheme(config: try config(#"{"defaultControlStyle":"ours","controlStyles":{"ours":{"save":{"height":60,"minWidth":134,"weight":600},"form":{"separatorWidth":1}}}}"#))
        XCTAssertEqual(theme.controls.save, .init(height: 60, minWidth: 134, weight: .semibold))
        XCTAssertEqual(theme.controls.lineWidth, 1)
        XCTAssertNil(CmsPortalTheme(config: try config(#"{"defaultControlStyle":"ours","controlStyles":{"ours":{"save":{}}}}"#)).controls.save)
    }

    /// A colour the theme hasn't got is left out, as everywhere.
    func testAnUnknownColourIsLeftOut() throws {
        let one = try config(##"{"defaultControlStyle":"ours","semantic":{"quiet":"mutedText"},"controlStyles":{"ours":{"form":{"dateTile":{"fill":{"color":"color.quiet","opacity":0.1}}}}}}"##)
        XCTAssertEqual(CmsControlStyle(one).tile.fill, "color.quiet")
        XCTAssertEqual(CmsControlStyle(one).tile.fillOpacity, 0.1)
        let other = try config(##"{"defaultControlStyle":"ours","controlStyles":{"ours":{"form":{"dateTile":{"fill":{"color":"color.nowhere","opacity":9}}}}}}"##)
        XCTAssertNil(CmsControlStyle(other).tile.fill)
        XCTAssertNil(CmsControlStyle(other).tile.fillOpacity)
    }
}
