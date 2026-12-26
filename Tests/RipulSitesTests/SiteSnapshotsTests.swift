import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulSites

/// The site being edited, as the preview's phones draw it (Sites/SiteSnapshots.swift).
final class SiteSnapshotsTests: XCTestCase {
    private func site(heading: String, page: String = #""slug":"home""#) throws -> SiteDocument {
        try SiteDocument(data: Data("""
        {"id":"cms_1","name":"Demo","updatedAt":"2026-12-22T10:00:00Z","landingPageId":"p1",
         "components":[{"id":"c1","slug":"banner","name":"Banner","properties":[{"key":"name","defaultValue":"you"}],
           "body":{"layout":"list","items":[{"id":"words","type":"heading","props":{"text":"\(heading)"}},
             {"id":"who","type":"text","props":{"text":"-"},"propBindings":{"text":"name"}}]}}],
         "pages":[
          {"id":"p1",\(page),"title":"Home","bodyType":"blocks","blocks":{"layout":"list","items":[
            {"id":"hello","type":"component","props":{"componentId":"c1","name":"Ada"}}]}},
          {"id":"p2","slug":"about","title":"About","bodyType":"blocks","blocks":{"layout":"list","items":[
            {"id":"plain","type":"text","props":{"text":"No banner"}}]}}]}
        """.utf8))
    }

    private func words(_ snapshot: CmsSiteSnapshot, page: String = "p1") -> [String] {
        snapshot.pages.first { $0.id == page }?.blocks?.allBlocks().compactMap { $0.props.string("text") } ?? []
    }

    func testAPageIsDrawnWithTheBlocksTheSiteDefinesOnce() async throws {
        let drawn = await SiteSnapshots().snapshot(of: try site(heading: "Hello"))
        XCTAssertEqual(words(drawn), ["Hello", "Ada"])
        XCTAssertEqual(words(drawn, page: "p2"), ["No banner"])
    }

    func testAChangeToASharedBlockReachesThePagesThatPlaceIt() async throws {
        let snapshots = SiteSnapshots()
        let first = await snapshots.snapshot(of: try site(heading: "Hello"))
        let second = await snapshots.snapshot(of: try site(heading: "Welcome"))
        XCTAssertEqual(words(first), ["Hello", "Ada"])
        XCTAssertEqual(words(second), ["Welcome", "Ada"])
    }
}
