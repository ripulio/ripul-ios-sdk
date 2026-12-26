import XCTest
#if os(iOS)
import UIKit
#endif
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// The tab bar's feature button against the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsTabBarFeature.cases.json`
/// (the web runs the same file in cmsTabBarFeature.test.ts).
final class CmsTabBarFeatureTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsTabBarFeature.cases.json", from: #filePath)
    }

    private func json(_ any: Any?) -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(CmsJSON.self, from: data)
    }

    private func cases(_ key: String) throws -> [[String: Any]] {
        let list = try Self.table.get()[key] as? [[String: Any]] ?? []
        XCTAssertFalse(list.isEmpty, "the table has \(key) cases")
        return list
    }

    func testResolve() throws {
        for c in try cases("resolve") {
            let name = c["name"] as! String
            let button = CmsTabBarFeature(json(c["button"]))!
            let data = c["data"] as? [String: Any] ?? [:]
            let row = json(data["row"])?.objectValue
            let counts = data["rowCounts"] as? [String: Int] ?? [:]
            let failed = data["failed"] as? String
            let previous: String?? = data.keys.contains("previous") ? .some(data["previous"] as? String) : nil
            let got = button.resolve(row: row, rows: { counts[$0].map { Array(repeating: [:], count: $0) } }, failed: failed, previous: previous)
            let expect = c["expect"] as! [String: Any]
            if let status = expect["status"] as? String { XCTAssertEqual(got.status.rawValue, status, name) }
            if expect.keys.contains("variant") { XCTAssertEqual(got.variant, expect["variant"] as? String, name) }
            if expect.keys.contains("kind") { XCTAssertEqual(got.act?.kind, expect["kind"] as? String, name) }
            if let act = expect["act"] as? [String: Any] {
                if let run = act["run"] as? String {
                    guard case .card(.run(let slug, let inputs, _))? = got.act else { return XCTFail("\(name): not a run") }
                    XCTAssertEqual(slug, run, name)
                    if let i = act["inputs"] { XCTAssertEqual(inputs, json(i)?.objectValue, name) }
                }
            }
            if expect.keys.contains("hold") {
                if let hold = expect["hold"] as? [String: Any] {
                    guard let got = got.hold else { XCTFail("\(name): no hold"); continue }
                    if let v = hold["seconds"] as? Double { XCTAssertEqual(got.seconds, v, name) }
                    if let v = hold["ring"] as? String { XCTAssertEqual(got.ring.rawValue, v, name) }
                    if let v = hold["label"] as? String { XCTAssertEqual(got.label, v, name) }
                    if let v = hold["kind"] as? String { XCTAssertEqual(got.kind, v, name) }
                    if let act = hold["act"] as? [String: Any], let run = act["run"] as? String {
                        guard case .run(let slug, let inputs, _) = got.act else { XCTFail("\(name): hold not a run"); continue }
                        XCTAssertEqual(slug, run, name)
                        if let i = act["inputs"] { XCTAssertEqual(inputs, json(i)?.objectValue, name) }
                    }
                } else {
                    XCTAssertNil(got.hold, name)
                }
            }
            if let look = expect["look"] as? [String: Any] {
                if let v = look["label"] as? String { XCTAssertEqual(got.label, v, name) }
                if let v = look["showLabel"] as? Bool { XCTAssertEqual(got.showLabel, v, name) }
                if let v = look["icon"] as? String { XCTAssertEqual(got.icon, v, name) }
                if let v = look["image"] as? String { XCTAssertEqual(got.image, v, name) }
                if let v = look["fill"] as? String { XCTAssertEqual(got.fill?.rawValue ?? "gradient", v, name) }
                if let v = look["size"] as? Double { XCTAssertEqual(got.size, v, name) }
                if let v = look["lift"] as? Double { XCTAssertEqual(got.lift, v, name) }
            }
        }
    }

    func testSlots() throws {
        for c in try cases("slots") {
            let slot = (c["slot"] as? Double).flatMap { $0 == $0.rounded() ? Int($0) : nil }
            let button = CmsTabBarFeature(.object(["label": .string("X"), "slot": c["slot"].flatMap(json) ?? .null]))!
            XCTAssertEqual(button.slot, slot, c["name"] as! String)
            XCTAssertEqual(CmsTabBarFeature.slotIndex(button.slot, tabCount: c["tabs"] as! Int), c["expect"] as! Int, c["name"] as! String)
        }
    }

    func testInputs() throws {
        for c in try cases("inputs") {
            let got = CmsCards.inputs(json(c["inputs"])?.objectValue ?? [:], row: json(c["row"])?.objectValue)
            let expect = json(c["expect"])?.objectValue ?? [:]
            for (k, v) in expect {
                // The cards' inputs come typed, `{ value, type }`: a lone slot keeps its
                // column's value, text around slots is text.
                let value = got[k]?.objectValue?["value"] ?? got[k]
                XCTAssertEqual(CmsCards.text(value), CmsCards.text(v), "\(c["name"] as! String): \(k)")
            }
        }
    }

    private func bar(_ props: String) throws -> CmsTabBarConfig {
        let block = try JSONDecoder().decode(CmsBlock.self, from: Data(#"{"id":"b","slug":"tabs","type":"tabBar","props":\#(props)}"#.utf8))
        return CmsTabBarConfig(block: block)
    }

    func testSelectableSlotRequiresAVisibleNativeTarget() throws {
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("tabBar.featureTab@1"))
        for raw in ["{}", #"{"targetPageSlug":null}"#, #"{"targetPageSlug":false}"#, #"{"targetPageSlug":"  \n "}"#] {
            let config = try bar(#"{"featureButton":\#(raw)}"#)
            XCTAssertNil(config.featureButton?.targetPageSlug)
        }
        let config = try bar(#"{"featureButton":{"targetPageSlug":"  gallery\n","open":{"page":"legacy"},"hold":{"run":"checkout"}}}"#)
        let feature = try XCTUnwrap(config.featureButton)
        XCTAssertEqual(feature.targetPageSlug, "gallery")
        let look = feature.resolve(row: nil, rows: { _ in nil })
        XCTAssertEqual(look.act?.kind, "open")
        XCTAssertEqual(look.hold?.seconds, 0.7)
        let denied = CmsAppTabRoots(bar: config, openableSlugs: ["legacy"], membership: nil, canDesign: false)
        XCTAssertTrue(denied.isEmpty)
        XCTAssertEqual(denied.selectableIDs([CmsAppTabID.feature]), [])
        let only = CmsAppTabRoots(bar: config, openableSlugs: ["gallery"], membership: nil, canDesign: false)
        XCTAssertFalse(only.isEmpty)
        XCTAssertEqual(only.pages.map(\.rootSlug), ["gallery"])
        let web = try bar(#"{"featureButton":{"targetPageSlug":"gallery","platforms":["web"]}}"#)
        XCTAssertNil(CmsAppTabRoots(bar: web, openableSlugs: ["gallery"], membership: nil, canDesign: false).featureSlug)
    }

    private let museum = #"{"items":[{"label":"Visit","targetPageSlug":"visit"},{"label":"Collection","targetPageSlug":"collection"}],"featureButton":{"targetPageSlug":"gallery","open":{"page":"gallery"}}}"#
    private let pages: Set<String> = ["visit", "collection", "gallery", "detail"]
    private let slots = ["page:visit", CmsAppTabID.feature, "page:collection", "host:account"]

    func testFeatureLinksSelectAndPopOnlyTheirOwnStack() throws {
        let roots = CmsAppTabRoots(bar: try bar(museum), openableSlugs: pages, membership: nil, canDesign: false)
        var nav = CmsAppNavigationState(siteTabs: roots.pages, tabIDs: roots.selectableIDs(slots), selected: "page:collection")
        let feature = CmsAppTabID.feature
        XCTAssertEqual(nav.rootSlugs[feature], "gallery")
        XCTAssertEqual(nav.open(pageSlug: "detail", openableSlugs: pages), .pushed(tab: "page:collection"))
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: pages, sectionShell: "visit"), .selectedTab(feature))
        XCTAssertEqual(nav.topSlug(of: "page:collection"), "detail")
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: pages), .unchanged)
        XCTAssertEqual(nav.open(pageSlug: "detail", openableSlugs: pages), .pushed(tab: feature))
        nav.selected = "host:account"
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: pages), .selectedTab(feature))
        XCTAssertEqual(nav.paths[feature], [])
        XCTAssertEqual(nav.topSlug(of: "page:collection"), "detail")
    }

    func testRestorePermissionChangesAndLegacyFallback() throws {
        let config = try bar(museum)
        let roots = CmsAppTabRoots(bar: config, openableSlugs: pages, membership: nil, canDesign: false)
        let feature = CmsAppTabID.feature
        var nav = CmsAppNavigationState(siteTabs: roots.pages, tabIDs: roots.selectableIDs(slots), selected: feature)
        XCTAssertEqual(nav.selected, feature)
        nav.open(pageSlug: "detail", openableSlugs: pages)
        let restricted = pages.subtracting(["gallery"])
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: restricted), .ignored)
        let reduced = CmsAppTabRoots(bar: config, openableSlugs: restricted, membership: nil, canDesign: false)
        nav = nav.following(siteTabs: reduced.pages, tabIDs: reduced.selectableIDs(slots), openableSlugs: restricted)
        XCTAssertEqual(nav.selected, "page:visit")
        XCTAssertNil(nav.paths[feature])
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: restricted), .ignored)

        let old = try bar(#"{"items":[{"targetPageSlug":"visit"},{"targetPageSlug":"collection"}],"featureButton":{"open":{"page":"gallery"}}}"#)
        let legacy = CmsAppTabRoots(bar: old, openableSlugs: pages, membership: nil, canDesign: false)
        nav = CmsAppNavigationState(siteTabs: legacy.pages, tabIDs: legacy.selectableIDs(slots), selected: feature)
        XCTAssertEqual(nav.selected, "page:visit")
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: pages), .pushed(tab: "page:visit"))
        nav = nav.following(siteTabs: roots.pages, tabIDs: roots.selectableIDs(slots), openableSlugs: pages)
        XCTAssertEqual(nav.topSlug(of: "page:visit"), "visit")
        XCTAssertEqual(nav.open(pageSlug: "gallery", openableSlugs: pages), .selectedTab(feature))
    }

    func testAFeaturePageOwnsOneRootAndCannotInheritAnotherDestinationsStack() throws {
        let config = try bar(museum.replacingOccurrences(of: "gallery", with: "collection"))
        let roots = CmsAppTabRoots(bar: config, openableSlugs: pages, membership: nil, canDesign: false)
        let feature = CmsAppTabID.feature
        XCTAssertEqual(roots.ordinary.map(\.pageSlug), ["visit"])
        XCTAssertEqual(roots.remembered("host:collection", shownHostTabIDs: []), feature)
        XCTAssertEqual(roots.remembered("page:collection", shownHostTabIDs: []), feature)
        let ids = ["page:visit", feature]
        var nav = CmsAppNavigationState(siteTabs: roots.pages, tabIDs: ids, selected: feature)
        nav.open(pageSlug: "detail", openableSlugs: pages)
        let updated = CmsAppTabRoots(bar: try bar(museum), openableSlugs: pages, membership: nil, canDesign: false)
        nav = nav.following(siteTabs: updated.pages, tabIDs: updated.selectableIDs(slots), openableSlugs: pages)
        XCTAssertEqual(nav.topSlug(of: feature), "gallery")
    }

    #if os(iOS)
    private final class OriginalDelegate: NSObject, UITabBarControllerDelegate {}

    @MainActor
    func testRealTabNeverReplacesDelegateAndModeChangeRestoresIt() {
        let tracker = CmsTabBarFeatureSlotTracker()
        let controller = UITabBarController()
        let original = OriginalDelegate()
        controller.delegate = original
        tracker.allowsSelection = true
        tracker.guardSelection(of: controller)
        XCTAssertTrue(controller.delegate === original)
        tracker.allowsSelection = false
        tracker.guardSelection(of: controller)
        XCTAssertTrue(controller.delegate is CmsFeatureTabGuard)
        tracker.allowsSelection = true
        XCTAssertTrue(controller.delegate === original)
        tracker.stop()
        XCTAssertTrue(controller.delegate === original)
    }

    @MainActor
    func testActionGuardSurvivesHiddenBarAndRestoresDelegateOnlyOnTeardown() throws {
        let tracker = CmsTabBarFeatureSlotTracker()
        let controller = UITabBarController()
        let original = OriginalDelegate()
        controller.delegate = original
        tracker.guardSelection(of: controller)
        let proxy = try XCTUnwrap(controller.delegate as? CmsFeatureTabGuard)
        XCTAssertTrue(proxy.original === original)
        for _ in 0..<2 {
            tracker.setBarHidden(true)
            XCTAssertTrue(controller.delegate === proxy)
            tracker.setBarHidden(false)
            tracker.guardSelection(of: controller)
            XCTAssertTrue(controller.delegate === proxy)
        }
        tracker.stop()
        tracker.stop()
        XCTAssertTrue(controller.delegate === original)
    }

    @MainActor
    func testMovingGuardReleasesOldControllerAndRespectsNewDelegate() {
        let tracker = CmsTabBarFeatureSlotTracker()
        let first = UITabBarController()
        let second = UITabBarController()
        let original = OriginalDelegate()
        let replacement = OriginalDelegate()
        first.delegate = original
        second.delegate = original
        tracker.guardSelection(of: first)
        tracker.guardSelection(of: second)
        XCTAssertTrue(first.delegate === original)
        XCTAssertTrue(second.delegate is CmsFeatureTabGuard)
        second.delegate = replacement
        tracker.stop()
        XCTAssertTrue(second.delegate === replacement)
    }

    @MainActor
    func testOverlappingTrackersDoNotLeaveAChainOfWeakProxies() {
        let controller = UITabBarController()
        let original = OriginalDelegate()
        controller.delegate = original
        let previous = CmsTabBarFeatureSlotTracker()
        let next = CmsTabBarFeatureSlotTracker()
        previous.guardSelection(of: controller)
        next.guardSelection(of: controller)
        previous.stop()
        XCTAssertTrue((controller.delegate as? CmsFeatureTabGuard)?.original === original)
        next.stop()
        XCTAssertTrue(controller.delegate === original)
    }

    @MainActor
    func testNativeGuardPassesRealTabsAndInterceptsOnlyTheActionSlot() {
        let tracker = CmsTabBarFeatureSlotTracker()
        tracker.buttonCount = 3
        tracker.slotIndex = 1
        var actions = 0
        tracker.onSelect = { actions += 1 }
        let proxy = CmsFeatureTabGuard(original: nil, tracker: tracker)
        let controller = UITabBarController()
        let screens = (0..<3).map { _ in UIViewController() }
        controller.viewControllers = screens
        XCTAssertTrue(proxy.tabBarController(controller, shouldSelect: screens[0]))
        XCTAssertFalse(proxy.tabBarController(controller, shouldSelect: screens[1]))
        tracker.allowsSelection = true
        XCTAssertTrue(proxy.tabBarController(controller, shouldSelect: screens[1]))
        XCTAssertEqual(actions, 1)

        if #available(iOS 18, *) {
            let modern = UITabBarController()
            let items = (0..<3).map { index in
                UITab(title: "Item \(index)", image: nil, identifier: "item\(index)") { _ in UIViewController() }
            }
            modern.tabs = items
            XCTAssertTrue(proxy.tabBarController(modern, shouldSelectTab: items[1]))
            tracker.allowsSelection = false
            XCTAssertFalse(proxy.tabBarController(modern, shouldSelectTab: items[1]))
            XCTAssertTrue(proxy.tabBarController(modern, shouldSelectTab: items[2]))
            XCTAssertEqual(actions, 2)
        }
    }
    #endif

    func testDecodingAndPlatforms() throws {
        let wac = try bar(#"{"items":[],"featureButton":{"label":"WAC in","run":"wac_in","query":"current_shift","variants":[{"name":"out","when":{"rows":"current_shift","empty":false}}]}}"#)
        XCTAssertEqual(wac.featureButton?.queries, ["current_shift"])
        let web = try bar(#"{"featureButton":{"label":"X","run":"a","platforms":["web"]}}"#)
        XCTAssertNil(web.featureButton, "left off the iPhone with platforms: web")
        XCTAssertNil(try bar(#"{"items":[]}"#).featureButton)
        XCTAssertEqual(CmsTabBarFeature.lift(12, hasAccessory: true), 0)
    }
}

/// What a card, the tab bar's hold and its tap send: typed values as text, as
/// the worker binds only a string or null (`coerceQueryParam`).
final class CmsCardsTypedParamTests: XCTestCase {
    func testTypedValuesAreText() {
        XCTAssertEqual(CmsCards.typed(.number(42)), .object(["value": .string("42"), "type": .string("integer")]))
        XCTAssertEqual(CmsCards.typed(.number(2.5)), .object(["value": .string("2.5"), "type": .string("float")]))
        XCTAssertEqual(CmsCards.typed(.bool(true)), .object(["value": .string("true"), "type": .string("boolean")]))
        XCTAssertEqual(CmsCards.typed(.null), .object(["value": .null, "type": .string("string")]))
        let filled = CmsCards.inputs(["id": .string("{id}")], row: ["id": .number(7)])
        XCTAssertEqual(filled["id"], .object(["value": .string("7"), "type": .string("integer")]))
    }
}
