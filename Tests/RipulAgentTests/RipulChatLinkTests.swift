import XCTest
import MarkdownUI
@testable import RipulAgentCore

final class RipulChatLinkTests: XCTestCase {
    func testParsesCanonicalOpenChatLinks() {
        let local = RipulChatLink.parse(URL(string: "ripul://open-chat?id=cli_3f9a2c1b-1111-4222-8333-444444444444")!)
        XCTAssertEqual(local, RipulChatLink(sessionId: "cli_3f9a2c1b-1111-4222-8333-444444444444", machineId: nil))

        let qualified = RipulChatLink.parse(URL(string: "ripul://open-chat?id=machine-macbook/cli_3f9a2c1b-1111-4222-8333-444444444444")!)
        XCTAssertEqual(qualified, RipulChatLink(sessionId: "cli_3f9a2c1b-1111-4222-8333-444444444444", machineId: "machine-macbook"))

        let explicitMachine = RipulChatLink.parse(URL(string: "ripul://open-chat?id=claude-cli:3f9a2c1b&machine=machine-studio")!)
        XCTAssertEqual(explicitMachine, RipulChatLink(sessionId: "claude-cli:3f9a2c1b", machineId: "machine-studio"))
    }

    func testParsesChatPathAliasLinks() {
        let local = RipulChatLink.parse(URL(string: "ripul://chat/cli_abc")!)
        XCTAssertEqual(local, RipulChatLink(sessionId: "cli_abc", machineId: nil))

        let qualified = RipulChatLink.parse(URL(string: "ripul://chat/machine-macbook/claude-cli:abc")!)
        XCTAssertEqual(qualified, RipulChatLink(sessionId: "claude-cli:abc", machineId: "machine-macbook"))
    }

    func testRejectsNonChatAndEmptyLinks() {
        XCTAssertNil(RipulChatLink.parse(URL(string: "ripul://settings")!))
        XCTAssertNil(RipulChatLink.parse(URL(string: "ripul://open-chat")!))
        XCTAssertNil(RipulChatLink.parse(URL(string: "ripul://open-chat?id=")!))
        XCTAssertNil(RipulChatLink.parse(URL(string: "ripul://chat/")!))
        XCTAssertNil(RipulChatLink.parse(URL(string: "https://demo.ripul.io/open-chat?id=cli_1")!))
    }

    func testRoundTripsCanonicalOpenChatURL() {
        let link = RipulChatLink(sessionId: "cli_abc", machineId: "machine-macbook")
        XCTAssertEqual(RipulChatLink.parse(link.openChatURL), link)
    }

    func testCanonicalMatchKeyAlignsSessionIdVariants() {
        let uuid = "3f9a2c1b-1111-4222-8333-444444444444"
        XCTAssertEqual(RipulChatLink.canonicalMatchKey("cli_\(uuid)"), uuid)
        XCTAssertEqual(RipulChatLink.canonicalMatchKey("claude-cli:\(uuid)"), uuid)
        XCTAssertEqual(RipulChatLink.canonicalMatchKey("codex-shared-cli:\(uuid)"), uuid)
        XCTAssertEqual(RipulChatLink.canonicalMatchKey("antigravity-cli:\(uuid)"), uuid)
        XCTAssertEqual(RipulChatLink.canonicalMatchKey(uuid.uppercased()), uuid)
    }

    func testDirectOpenSessionIdNormalizesCliShapedIds() {
        let uuid = "3f9a2c1b-1111-4222-8333-444444444444"
        XCTAssertEqual(RipulChatLink.directOpenSessionId("cli_\(uuid)"), "cli_\(uuid)")
        XCTAssertEqual(RipulChatLink.directOpenSessionId("claude-cli:\(uuid)"), "claude-cli:\(uuid)")
        XCTAssertEqual(RipulChatLink.directOpenSessionId(uuid.uppercased()), "cli_\(uuid)")
        XCTAssertNil(RipulChatLink.directOpenSessionId("not-a-uuid"))
    }

    func testNativeMarkdownRendersAgentChatHyperlinkInNarrative() {
        let source = "I handed the build to [MacBook Builder](ripul://open-chat?id=machine-macbook/cli_3f9a2c1b-1111-4222-8333-444444444444) to verify."
        let document = NativeChatMarkdownDocument.parse(source)
        XCTAssertEqual(document.renderPlainText(), "I handed the build to MacBook Builder to verify.")
        XCTAssertTrue(document.renderHTML().contains("href=\"ripul://open-chat?id=machine-macbook/cli_3f9a2c1b-1111-4222-8333-444444444444\""))
    }
}
