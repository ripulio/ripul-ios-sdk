import XCTest
import RipulAgent
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI

/// The SDK's modules reach each other through hooks (docs/modules.md). An empty one is not an error: a page draws
/// nothing, or plain words. So this says that an app with the whole SDK, and nothing to start, has every one filled.
@MainActor
final class RipulPartsTests: XCTestCase {
    func testTheChatHasWhatItShowsOfTheRenderer() {
        XCTAssertNotNil(RipulCmsHooks.page.value)
        XCTAssertNotNil(RipulCmsHooks.forgetSiteSignIns.value)
        XCTAssertNotNil(RipulCmsHooks.purgeMessageBlocks.value)
        XCTAssertNotNil(RipulCmsHooks.builds.value)
        XCTAssertNotNil(RipulSitesHooks.browser.value)
        #if os(iOS)
        XCTAssertNotNil(RipulCmsHooks.shell.value)
        XCTAssertNotNil(RipulCmsHooks.coldBootLayout.value)
        if #available(iOS 26.0, *) { XCTAssertNotNil(RipulCmsHooks.messageBlock.value) }
        #endif
    }

    func testAPageHasWhatItDrawsWithTheChat() {
        XCTAssertNotNil(CmsHostHooks.agentChat.value)
        guard #available(iOS 26.0, macOS 26.0, *) else { return }
        XCTAssertNotNil(CmsHostHooks.markdown.value)
        XCTAssertNotNil(CmsHostHooks.prose.value)
        XCTAssertNotNil(CmsHostHooks.code.value)
        XCTAssertNotNil(CmsHostHooks.diff.value)
    }

    func testASiteKeyIsCheckedWithWhatThisAppCanDraw() {
        XCTAssertEqual(RipulUIHooks.cmsCapabilities.value, CmsBlockRegistry.capabilities)
        XCTAssertFalse(CmsBlockRegistry.capabilities.isEmpty)
    }

    /// The blocks that are drawn above the renderer are in its registry, a site's agent and an HTML embed among them.
    func testTheRegistryHasTheBlocksDrawnAboveIt() {
        var types = ["agentChat", "htmlEmbed", "ripulBug", "ripulBugList", "ripulQuestion", "ripulDecision", "ripulThread", "ripulChecklist",
                     "ripulComparison", "ripulObservation", "ripulObservationList", "ripulBuild", "ripulMeters", "ripulRegister"]
        #if os(iOS)
        if #available(iOS 26.0, *) { types.append("bugForm") }
        #endif
        for type in types { XCTAssertTrue(CmsBlockRegistry.supports(type), type) }
    }

    /// A site's agent answers as the site's, and not as whoever is signed in to the app.
    func testASitesAgentIsAskedWithTheSitesKey() throws {
        let block = try JSONDecoder().decode(CmsBlock.self, from: Data(#"{"id":"a","slug":"a","type":"agentChat","props":{"siteKey":"pk_museum","initialPrompt":"Hello"}}"#.utf8))
        let runtime = CmsRuntime(cmsId: "cms_museum", client: CmsClient(config: CmsClientConfig(getToken: { "app" })))
        let configuration = CmsAgentChatBlockView.configuration(for: block, runtime: runtime)
        XCTAssertEqual(configuration.siteKey, "pk_museum")
        XCTAssertEqual(configuration.prompt, "Hello")
        XCTAssertEqual(CmsAgentChatBlockView.configuration(for: block, runtime: runtime, ask: "Opening times").prompt, "Opening times")
    }
}
