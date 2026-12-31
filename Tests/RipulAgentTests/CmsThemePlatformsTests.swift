import SwiftUI
import XCTest
import RipulTestSupport
import RipulCmsCore
@testable import RipulCmsUI

/// What a site's theme is on each platform, against what the web gives, from
/// `chrome-extension/packages/shared-types/src/cmsThemePlatforms.cases.json`; and the fonts it names that no device has, from
/// the first time one is asked for.
final class CmsThemePlatformsTests: XCTestCase {
    private func json(_ any: Any) throws -> CmsJSON {
        try JSONDecoder().decode(CmsJSON.self, from: JSONSerialization.data(withJSONObject: any, options: .fragmentsAllowed))
    }

    private func config(_ text: String) throws -> CmsPortalThemeConfig {
        try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(text.utf8))
    }

    // MARK: Against the web

    func testEveryThemeIsOnEachPlatformWhatTheWebHasIt() throws {
        let cases = try XCTUnwrap(try RepositoryFixtures.sharedTable("cmsThemePlatforms.cases.json", from: #filePath)["cases"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 18)
        func pairs(_ any: Any?) -> [String]? { (any as? [[Any]])?.map { "\($0[0]) \(($0[1] as? NSNumber)?.doubleValue ?? 0)" } }
        func said(_ all: [CmsThemeFonts.Choice]?) -> [String]? { all?.map { "\($0.family) \($0.size)" } }
        for one in cases {
            let name = one["name"] as? String ?? "", theme = try json(try XCTUnwrap(one["theme"])), fonts = CmsThemeFonts(theme: theme)
            let config = try JSONDecoder().decode(CmsPortalThemeConfig.self, from: JSONEncoder().encode(theme))
            XCTAssertEqual(config.themeFonts, fonts, "\(name): the same whichever way it is read")
            XCTAssertEqual(fonts.home.rawValue, one["designedFor"] as? String, name)
            let names = try XCTUnwrap(one["names"] as? [[String: Any]])
            XCTAssertEqual(fonts.named.map { "\($0.name) \($0.isWritten) \($0.usual ?? "-") \($0.follows ?? "-") \($0.uses)" },
                           names.map { "\($0["name"] ?? "") \($0["isWritten"] as? Bool ?? false) \($0["usual"] ?? "-") \($0["follows"] ?? "-") \($0["uses"] as? [String] ?? [])" }, name)
            let plain = try XCTUnwrap(one["plain"] as? [String: Any]), lists = fonts.plainLists
            XCTAssertEqual([lists.body, lists.heading], [plain["fontFamily"] as? String, plain["headingFontFamily"] as? String], name)
            for (key, any) in try XCTUnwrap(one["on"] as? [String: [String: Any]]) {
                let platform = try XCTUnwrap(CmsThemePlatform(rawValue: key)), what = "\(name), \(key)"
                XCTAssertEqual(said(fonts.bodyChoices(on: platform)), pairs(any["body"]), "\(what): every word")
                XCTAssertEqual(said(fonts.headingChoices(on: platform)), pairs(any["heading"]), "\(what): headings")
                for (font, there) in try XCTUnwrap(any["named"] as? [String: Any]) { XCTAssertEqual(said(fonts.choices(named: font, on: platform)), pairs(there), "\(what): \(font)") }
                for (stack, there) in try XCTUnwrap(any["lists"] as? [String: Any]) { XCTAssertEqual(said(fonts.choices(stack, on: platform)), pairs(there), "\(what): \(stack)") }
                for (font, there) in try XCTUnwrap(any["found"] as? [String: [String: Any]]) {
                    let found = fonts.found(font, on: platform)
                    XCTAssertEqual("\(found.family ?? "-") \(found.size) \(found.by.rawValue) \(found.isForOthers)", "\(there["family"] ?? "-") \(there["size"] as? Double ?? 0) \(there["by"] ?? "") \(there["isForOthers"] as? Bool ?? false)", "\(what): \(font)")
                }
                for font in try XCTUnwrap(any["has"] as? [String]) { XCTAssertTrue(fonts.canHave(font, on: platform), "\(what): \(font)") }
                let worn = config.on(platform)
                XCTAssertEqual(worn.shape, try any["shape"].map { try JSONDecoder().decode(CmsPortalThemeConfig.Shape.self, from: JSONSerialization.data(withJSONObject: $0)) }, what)
                XCTAssertEqual(worn.buttons, try any["buttons"].map { try JSONDecoder().decode(CmsPortalThemeConfig.Buttons.self, from: JSONSerialization.data(withJSONObject: $0)) }, what)
                XCTAssertEqual(worn.inputs, try any["inputs"].map(json), what)
                XCTAssertEqual(worn.palette, config.palette, "\(what): colours are the same everywhere")
                XCTAssertEqual(worn.on(platform), worn, "\(what): once more is the same")
            }
            for (family, files) in one["files"] as? [String: Any] ?? [:] { XCTAssertEqual(fonts.files(of: family), files as? [String: String], "\(name): \(family)") }
        }
    }

    func testTheFreeFontsAreTheWebs() throws {
        let table = try RepositoryFixtures.sharedTable("cmsFonts.builtin.json", from: #filePath)
        let families = try XCTUnwrap(table["families"] as? [String: [String: Any]]), standIns = try XCTUnwrap(table["standIns"] as? [String: [String: Any]])
        XCTAssertEqual(Set(CmsFreeFonts.names), Set(families.keys), "run tools/cms-fonts.py")
        for (name, font) in families {
            XCTAssertEqual(CmsFreeFonts.files(of: name), font["files"] as? [String: String], name)
            XCTAssertEqual(CmsFreeFonts.kind(of: name).map { "\($0)" }, font["kind"] as? String, name)
        }
        XCTAssertEqual(Set(CmsFreeFonts.apples), Set(standIns.keys))
        for (name, to) in standIns {
            let ours = try XCTUnwrap(CmsFreeFonts.standIns[name.lowercased()], name)
            XCTAssertEqual(ours.family, to["family"] as? String)
            XCTAssertEqual(ours.size, to["size"] as? Double ?? 1)
        }
    }

    func testWhatANameIsOnAPlatformIsWrittenAsShortAsItCanBe() throws {
        XCTAssertEqual(CmsFontThere("Lato").json, .string("Lato"))
        XCTAssertEqual(CmsFontThere(names: ["Avenir Next", "Source Sans 3"], size: 0.98).json, try json(["family": "Avenir Next, \"Source Sans 3\"", "size": 0.98]))
        XCTAssertEqual(CmsFontThere(size: 1.04).json, try json(["size": 1.04]))
    }

    // MARK: Fetching one

    /// Real fonts by another name: nothing here goes to the network.
    private func file(_ name: String) throws -> Data {
        let url = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental/\(name).ttf")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("\(name) isn't on this machine") }
        return data
    }

    private var folder: URL!
    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("fonts-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ url: URL) { lock.lock(); all.append(url.lastPathComponent); lock.unlock() }
        var names: [String] { lock.lock(); defer { lock.unlock() }; return all.sorted() }
    }

    private let brand = ["400": "https://example.com/regular.ttf", "700": "https://example.com/bold.ttf"]

    func testAFontIsFetchedOnceAndKept() async throws {
        let regular = try file("Verdana"), bold = try file("Verdana Bold"), asked = Asked()
        let fetch: @Sendable (URL) async throws -> Data = { url in asked.add(url); return url.lastPathComponent == "bold.ttf" ? bold : regular }
        let font = try XCTUnwrap(CmsFontLibrary.Font("Brand Sans", files: brand, isSites: true))
        let library = CmsFontLibrary(folder: folder, fetch: fetch)
        let come = expectation(forNotification: CmsFontLibrary.didChange, object: library)
        XCTAssertFalse(library.has(font), "it is on its way")
        XCTAssertFalse(library.has(font), "and asked for once")
        await fulfillment(of: [come], timeout: 10)
        XCTAssertTrue(library.has(font))
        XCTAssertEqual(asked.names, ["bold.ttf", "regular.ttf"])
        XCTAssertEqual([400, 500, 600, 900, 100].map { library.face(font.id, $0) }, ["Verdana", "Verdana", "Verdana-Bold", "Verdana-Bold", "Verdana"], "the nearest weight there is")
        XCTAssertNil(library.face("Brand Sans", 400), "another site's by this name is another")

        // The next time the app is opened.
        let next = CmsFontLibrary(folder: folder, fetch: fetch), soon = expectation(forNotification: CmsFontLibrary.didChange, object: next) { CmsFontLibrary.arrival($0) == font.id }
        XCTAssertFalse(next.has(font), "a page that asks doesn't wait while files are read")
        await fulfillment(of: [soon], timeout: 10)
        XCTAssertTrue(next.has(font))
        XCTAssertEqual(asked.names.count, 2, "it was kept")
    }

    /// A name shown in its own letters needs one weight, and a page needs them all: with the one alone its bold words were light.
    func testAPageWaitsForEveryWeight() async throws {
        let regular = try file("Verdana"), bold = try file("Verdana Bold")
        let library = CmsFontLibrary(folder: folder) { url in
            if url.lastPathComponent == "bold.ttf" { try await Task.sleep(for: .milliseconds(400)) }
            return url.lastPathComponent == "bold.ttf" ? bold : regular
        }
        let sample = try XCTUnwrap(CmsFontLibrary.Font("Brand Sans", files: ["400": brand["400"]!], isSites: true)), whole = try XCTUnwrap(CmsFontLibrary.Font("Brand Sans", files: brand, isSites: true))
        let shown = expectation(forNotification: CmsFontLibrary.didChange, object: library)
        XCTAssertFalse(library.has(sample))
        await fulfillment(of: [shown], timeout: 10)
        XCTAssertTrue(library.has(sample))
        let come = expectation(forNotification: CmsFontLibrary.didChange, object: library)
        XCTAssertFalse(library.has(whole), "its regular is kept, and its bold isn't here")
        await fulfillment(of: [come], timeout: 10)
        XCTAssertTrue(library.has(whole))
        XCTAssertEqual(library.face(whole.id, 700), "Verdana-Bold")
    }

    /// Where a weight can't be had, the font is drawn in those that can, once that is known.
    func testAFontThatHasOnlySomeOfItsWeightsIsDrawnInThose() async throws {
        let regular = try file("Verdana")
        let library = CmsFontLibrary(folder: folder) { url in
            if url.lastPathComponent == "bold.ttf" { throw URLError(.badServerResponse) }
            return regular
        }
        let font = try XCTUnwrap(CmsFontLibrary.Font("Brand Sans", files: brand, isSites: true)), come = expectation(forNotification: CmsFontLibrary.didChange, object: library)
        XCTAssertFalse(library.has(font))
        await fulfillment(of: [come], timeout: 10)
        XCTAssertTrue(library.has(font))
        XCTAssertEqual(library.face(font.id, 700), "Verdana")
        XCTAssertFalse(library.hasBrought("Verdana"), "this machine has that one itself")
    }

    func testWhatIsNoFontIsNotTaken() async throws {
        let asked = Asked(), font = try XCTUnwrap(CmsFontLibrary.Font("Brand Sans", files: brand, isSites: true))
        let library = CmsFontLibrary(folder: folder) { url in asked.add(url); return Data("<html>Not found</html>".utf8) }
        XCTAssertFalse(library.has(font))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(library.has(font))
        XCTAssertEqual(asked.names.count, 2, "not asked for again at once")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.count ?? 0, 0)
        XCTAssertNil(CmsFontLibrary.Font("Nobody", files: nil, isSites: false))
        XCTAssertFalse(CmsFontLibrary.shared.has(font), "a test fetches nothing")
    }

    func testAPageHasTheNextFontUntilItsOwnComes() async throws {
        let regular = try file("Verdana"), theme = try config(##"{ "typography": { "fontFamily": "Brand Sans, Avenir Next, sans-serif" }, "fontFiles": { "Brand Sans": { "400": "https://example.com/r.ttf" } } }"##)
        let library = CmsFontLibrary(folder: folder) { _ in regular }
        let come = expectation(forNotification: CmsFontLibrary.didChange, object: library)
        XCTAssertEqual(CmsFontPicker(theme.themeFonts, on: .ios, library: library).face("Brand Sans, Avenir Next, sans-serif")?.family, "Avenir Next")
        await fulfillment(of: [come], timeout: 10)
        let face = try XCTUnwrap(CmsFontPicker(theme.themeFonts, on: .ios, library: library).face("Brand Sans, Avenir Next, sans-serif"))
        XCTAssertEqual(library.face(face.family, 400), "Verdana")
    }

    /// What Android draws by itself isn't on an iPhone either.
    func testAPageShownAsAndroidWaitsForItsOwnFont() async throws {
        let regular = try file("Verdana"), library = CmsFontLibrary(folder: folder) { _ in regular }, come = expectation(forNotification: CmsFontLibrary.didChange, object: library)
        let android = CmsFontPicker(CmsThemeFonts(), on: .android, library: library)
        XCTAssertNil(android.body)
        XCTAssertTrue(android.waits(for: "Roboto"))
        await fulfillment(of: [come], timeout: 10)
        XCTAssertEqual(CmsFontPicker(CmsThemeFonts(), on: .android, library: library).body, CmsFontFace(family: "Roboto"))
        let phone = CmsFontPicker(CmsThemeFonts(), on: .ios, library: library)
        XCTAssertNil(phone.body)
        XCTAssertFalse(phone.isWaiting)
    }

    /// The editor's list of fonts brings thirty, and the page behind it is in one.
    @MainActor
    func testAPageIsDrawnAgainForAFontItWaitsForAndForNoOther() throws {
        let runtime = CmsRuntime(cmsId: "x", client: CmsClient(config: CmsClientConfig(getToken: { nil }))), font = try XCTUnwrap(CmsFontLibrary.Font("Brand Sans", files: brand, isSites: true))
        runtime.useTheme(try config(##"{ "typography": { "fontFamily": "Brand Sans, Avenir Next" }, "fontFiles": { "Brand Sans": { "400": "https://example.com/regular.ttf", "700": "https://example.com/bold.ttf" } } }"##))
        let first = runtime.theme.version
        NotificationCenter.default.post(name: CmsFontLibrary.didChange, object: nil, userInfo: ["font": "Lora"])
        XCTAssertEqual(runtime.theme.version, first)
        NotificationCenter.default.post(name: CmsFontLibrary.didChange, object: nil, userInfo: ["font": font.id])
        XCTAssertNotEqual(runtime.theme.version, first)
    }

    // MARK: Drawn here

    func testAPhoneDrawsWhatItHas() throws {
        let theme = try config(##"{ "typography": { "fontFamily": "Avenir Next, sans-serif" }, "fonts": { "brand": { "ios": "Avenir Next", "android": "Avenir Next" }, "heading": { "ios": "Georgia", "android": { "family": "Verdana", "size": 0.9 } }, "figures": "Menlo" } }"##)
        let phone = CmsPortalTheme(config: theme), android = CmsPortalTheme(config: theme, platform: .android), web = CmsPortalTheme(config: theme, platform: .web)
        XCTAssertEqual([phone.bodyFace, phone.headingFace], [CmsFontFace(family: "Avenir Next"), CmsFontFace(family: "Georgia")])
        XCTAssertEqual(android.bodyFace, CmsFontFace(family: "Avenir Next"), "the author says that app has it")
        XCTAssertNil(android.headingFace.flatMap { $0.family == "Georgia" ? $0 : nil }, "Android hasn't got it")
        XCTAssertNil(web.bodyFace, "nor has every computer Avenir Next, and what stands in for it isn't here in a test")
        XCTAssertEqual(web.headingFace, CmsFontFace(family: "Georgia"), "but nearly all have this")
        // A text that lists a font by itself, or asks for one of the theme's by its name.
        XCTAssertEqual(phone.face("'Georgia', serif"), CmsFontFace(family: "Georgia"))
        XCTAssertEqual(phone.face("figures, Courier New"), CmsFontFace(family: "Menlo"))
        XCTAssertNil(phone.face(nil))
        // A page header's title is a heading where the theme names the font for those, and was in the site's own before it could.
        XCTAssertEqual(phone.titleFace, CmsFontFace(family: "Georgia"))
        XCTAssertEqual(CmsPortalTheme(config: try config(##"{ "typography": { "fontFamily": "Avenir Next", "headingFontFamily": "Georgia" } }"##)).titleFace, CmsFontFace(family: "Avenir Next"))
    }

    func testAFontIsDrawnAtItsSize() throws {
        let theme = try config(##"{ "designedFor": "web", "fonts": { "brand": { "web": "Baskerville", "ios": { "family": "Georgia", "size": 0.9 } } } }"##)
        XCTAssertEqual(CmsPortalTheme(config: theme).bodyFace, CmsFontFace(family: "Georgia", scale: 0.9))
        XCTAssertEqual(CmsPortalTheme(config: theme).headingFace, CmsFontFace(family: "Georgia", scale: 0.9), "headings follow it")
        XCTAssertEqual(CmsPortalTheme(config: theme).face("brand"), CmsFontFace(family: "Georgia", scale: 0.9))
    }

    func testAColoursNameSaysWhichFontItsWordsAreIn() throws {
        let theme = CmsPortalTheme(config: try config(##"{ "fonts": { "brand": "Avenir Next", "heading": "Georgia" }, "palette": { "text": "#111111" }, "semantic": { "rowTitle": { "light": "text", "size": 18, "font": "heading" }, "jobName": "rowTitle", "plain": "text" } }"##))
        XCTAssertEqual(theme.ownLettering["color.jobName"], CmsLettering(size: 18, font: "heading"))
        XCTAssertEqual(theme.face(of: theme.ownLettering["color.jobName"]), CmsFontFace(family: "Georgia"))
        XCTAssertNil(theme.face(of: theme.ownLettering["color.plain"]))
        XCTAssertNil(theme.face(of: CmsLettering(font: "nobody")), "in the site's own")
    }

    @MainActor
    func testARunningSiteIsShownAsAnotherPlatformAndBack() throws {
        let runtime = CmsRuntime(cmsId: "x", client: CmsClient(config: CmsClientConfig(getToken: { nil })))
        runtime.useTheme(try config(##"{ "designedFor": "android", "shape": { "borderRadius": 4, "cardRadius": 9 }, "platforms": { "ios": { "shape": { "borderRadius": 12 } } } }"##))
        XCTAssertEqual([runtime.theme.baseRadius, runtime.theme.cardRadius], [12, 9])
        runtime.show(as: .android)
        XCTAssertEqual(runtime.theme.baseRadius, 4)
        XCTAssertEqual(runtime.themeConfig?.shape?.borderRadius, 4)
        runtime.show(as: .ios)
        XCTAssertEqual(runtime.theme.baseRadius, 12)
    }
}
