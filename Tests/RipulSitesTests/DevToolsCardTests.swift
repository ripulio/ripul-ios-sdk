import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulDevTools

/// The card a dev build puts at the foot of the Settings page (RipulDevTools/DevToolsCard.swift).
final class DevToolsCardTests: XCTestCase {
    private func site(_ settings: String) throws -> CmsSiteSnapshot {
        try XCTUnwrap(CmsSiteSnapshot.decode(from: Data("""
        {"cms":{"pages":[
          {"id":"p1","slug":"home","title":"Home","bodyType":"blocks","blocks":{"layout":"list","items":[]}},
          {"id":"p2","slug":"settings","title":"Settings","bodyType":"blocks","blocks":\(settings)}]}}
        """.utf8)))
    }

    private func blocks(_ site: CmsSiteSnapshot, page: Int = 1) -> [CmsBlock] { site.pages[page].blocks?.allBlocks() ?? [] }

    func testItIsTheLastThingOnThePageInThePagesOwnLook() throws {
        let live = try site("""
        {"layout":"list","items":[
          {"id":"you","type":"cards","props":{"cardStyle":"navigationRow","display":"stack","items":[]},"frame":{"padding":"0 16px"}},
          {"id":"how","type":"deviceSetting","props":{}}]}
        """)
        let drawn = DevToolsCard.added(to: live, page: "settings")
        XCTAssertEqual(blocks(drawn).map(\.id), ["you", "how", DevToolsCard.blockId])
        let card = try XCTUnwrap(blocks(drawn).last)
        XCTAssertEqual(card.props.string("cardStyle"), "navigationRow")
        XCTAssertEqual(card.frame, blocks(live).first?.frame)
        XCTAssertNotEqual(drawn.digest, live.digest, "or the page would not be drawn again")
        XCTAssertEqual(drawn.pages[0], live.pages[0], "no other page has it")
    }

    func testItsTapIsAnActionTheToolsAnswer() throws {
        let drawn = DevToolsCard.added(to: try site(#"{"layout":"list","items":[]}"#), page: "settings")
        let card = try XCTUnwrap(blocks(drawn).last?.props["items"]?.arrayValue?.first?.objectValue?.object("card"))
        XCTAssertEqual(CmsCardAction(card["tap"]), .openHost(DevToolsCard.action))
        XCTAssertEqual(card.string("title"), "Developer tools")
    }

    func testAPageWithRegionsHasItInTheMainOne() throws {
        let drawn = DevToolsCard.added(to: try site("""
        {"layout":"sidebar","variant":"left","slots":{
          "left":{"layout":"list","items":[{"id":"menu","type":"text","props":{}}]},
          "main":{"layout":"list","items":[{"id":"words","type":"text","props":{}}]}}}
        """), page: "settings")
        guard case .sidebar(_, let slots, _)? = drawn.pages[1].blocks, case .list(let main, _)? = slots["main"], case .list(let left, _)? = slots["left"] else { return XCTFail("the page kept its regions") }
        XCTAssertEqual(main.map(\.id), ["words", DevToolsCard.blockId])
        XCTAssertEqual(left.map(\.id), ["menu"])
    }

    func testASiteWithoutThePageIsLeftAsItIs() throws {
        let live = try site(#"{"layout":"list","items":[]}"#)
        let drawn = DevToolsCard.added(to: live, page: "account")
        XCTAssertEqual(drawn.digest, live.digest)
        XCTAssertEqual(drawn.pages, live.pages)
    }
}
