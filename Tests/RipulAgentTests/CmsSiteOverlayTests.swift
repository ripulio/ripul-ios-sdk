import XCTest
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI

/// What a dev build draws over the site its app is running (CmsSiteOverlay.swift).
@MainActor
final class CmsSiteOverlayTests: XCTestCase {
    private let cmsId = "cms_1", key = "pk_live_1"
    private lazy var store = CmsSiteSnapshotStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("overlay-\(UUID().uuidString)"))

    private func site(_ words: String, page slug: String = "settings") throws -> Data {
        Data("""
        {"cms":{"pages":[
          {"id":"p1","slug":"home","title":"Home","bodyType":"blocks","requiresAuth":false,"blocks":{"layout":"list","items":[]}},
          {"id":"p2","slug":"\(slug)","title":"Settings","bodyType":"blocks","requiresAuth":false,"blocks":{"layout":"list","items":[
            {"id":"b1","type":"text","props":{"content":"\(words)"}}]}}]}}
        """.utf8)
    }

    private func loader(_ words: String) throws -> CmsPageLoader {
        CmsPageLoader(cmsId: cmsId, clientConfig: CmsClientConfig(getToken: { nil }), visitorSiteKey: key, initialPageSlug: "settings",
                      bundledSnapshot: try site(words), enableOfflineSnapshotCache: true, snapshotStore: store)
    }

    private func words(_ loader: CmsPageLoader) -> String? { loader.loadedPage?.blocks?.allBlocks().first?.props.string("content") }

    private func goesLive(_ words: String) throws {
        store.recordMemorySnapshot(try XCTUnwrap(CmsSiteSnapshot.decode(from: site(words))), cmsId: cmsId, visitorSiteKey: key, liveRefreshedAt: Date())
    }

    private func draft(_ words: String) throws -> CmsSiteSnapshot { try XCTUnwrap(CmsSiteSnapshot.decode(from: site(words))) }

    func testADraftStandsInForTheLiveSiteUntilItIsTakenAway() throws {
        let loader = try loader("Live"), overlay = CmsSiteOverlay()
        loader.follow(overlay)
        XCTAssertEqual(words(loader), "Live", "nothing over it: the site as it came")

        let first = try draft("Draft one"), second = try draft("Draft two")
        overlay.redraw = { _ in first }
        XCTAssertEqual(words(loader), "Draft one")
        overlay.redraw = { _ in second }
        XCTAssertEqual(words(loader), "Draft two")

        try goesLive("Live again")
        XCTAssertEqual(words(loader), "Draft two", "the live site moving on takes nothing from under somebody editing")

        overlay.redraw = nil
        XCTAssertEqual(words(loader), "Live again", "and it is there, as it now is, when they stop")
    }

    func testTheLiveSiteComesBackWhenItDidNotChange() throws {
        let loader = try loader("Live"), overlay = CmsSiteOverlay(), edited = try draft("Draft")
        loader.follow(overlay)
        overlay.redraw = { _ in edited }
        try goesLive("Live")
        XCTAssertEqual(words(loader), "Draft")
        overlay.redraw = nil
        XCTAssertEqual(words(loader), "Live")
    }

    func testWhatIsAddedIsAddedToEachNewCopyOfTheSite() throws {
        let loader = try loader("Live"), overlay = CmsSiteOverlay()
        overlay.redraw = { site in
            var site = site
            site.pages[1].title = "Marked"
            site.digest += "+mark"
            return site
        }
        loader.follow(overlay)
        XCTAssertEqual(loader.loadedPage?.title, "Marked")
        try goesLive("Newer")
        XCTAssertEqual(words(loader), "Newer")
        XCTAssertEqual(loader.loadedPage?.title, "Marked")
    }

    func testAThemeTriedOnIsWornThroughADraftAndTakenOffAgain() throws {
        let loader = try loader("Live"), overlay = CmsSiteOverlay()
        loader.follow(overlay)
        func theme(_ css: String) throws -> CmsPortalThemeConfig { try JSONDecoder().decode(CmsPortalThemeConfig.self, from: Data(#"{"palette":{"primary":"\#(css)"}}"#.utf8)) }
        var edited = try draft("Draft")
        edited.theme = try theme("#224466")
        overlay.theme = try theme("#CC0000")
        overlay.redraw = { _ in edited }
        XCTAssertEqual(loader.runtime.themeConfig?.palette?.primary, "#CC0000", "a draft drawn meanwhile leaves it on")
        overlay.theme = nil
        XCTAssertEqual(loader.runtime.themeConfig?.palette?.primary, "#224466")
    }

    func testThePageOnScreenStaysThroughADraft() throws {
        let loader = try loader("Live"), overlay = CmsSiteOverlay()
        loader.follow(overlay)
        loader.show(pageSlug: "home")
        let edited = try draft("Draft")
        overlay.redraw = { _ in edited }
        XCTAssertEqual(loader.loadedPage?.slug, "home")
    }
}
