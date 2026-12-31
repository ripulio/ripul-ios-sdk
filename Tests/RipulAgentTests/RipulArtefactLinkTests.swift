import XCTest
@testable import RipulAgentCore

final class RipulArtefactLinkTests: XCTestCase {
    func testParsesCanonicalOpenArtefactLinks() {
        let canonical = RipulArtefactLink.parse(URL(string: "ripul://open-artefact?id=art_ddd3d5cc-4a52-4c25-9b78-771bb3921057")!)
        XCTAssertEqual(canonical, RipulArtefactLink(artefactId: "art_ddd3d5cc-4a52-4c25-9b78-771bb3921057"))

        let pathAlias = RipulArtefactLink.parse(URL(string: "ripul://artefact/art_123")!)
        XCTAssertEqual(pathAlias, RipulArtefactLink(artefactId: "art_123"))

        let pluralPath = RipulArtefactLink.parse(URL(string: "ripul://artefacts/art_456")!)
        XCTAssertEqual(pluralPath, RipulArtefactLink(artefactId: "art_456"))

        let pluralQuery = RipulArtefactLink.parse(URL(string: "ripul://artefacts?id=art_789")!)
        XCTAssertEqual(pluralQuery, RipulArtefactLink(artefactId: "art_789"))
    }

    func testParsesInternalWorkspacePopupArtefactURLs() {
        let direct = RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/popup#/artefacts/art_ddd3d5cc-4a52-4c25-9b78-771bb3921057")!)
        XCTAssertEqual(direct, RipulArtefactLink(artefactId: "art_ddd3d5cc-4a52-4c25-9b78-771bb3921057"))

        let withFragmentQuery = RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/popup#/artefacts/art_123?tab=decisions")!)
        XCTAssertEqual(withFragmentQuery, RipulArtefactLink(artefactId: "art_123"))

        let percentEncoded = RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/popup#/artefacts/art%5Fabc")!)
        XCTAssertEqual(percentEncoded, RipulArtefactLink(artefactId: "art_abc"))
    }

    func testRejectsPublicShareExternalAndNonArtefactLinks() {
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "ripul://open-artefact")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "ripul://open-artefact?id=")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "ripul://artefacts/")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "ripul://artefacts/a/b")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "ripul://open-chat?id=cli_123")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/a/public_token_123")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/shared/art_123")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/popup#/artefacts/")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "https://demo.ripul.io/popup#/artefacts/art_1/extra")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "https://example.com/popup#/artefacts/art_123")!))
        XCTAssertNil(RipulArtefactLink.parse(URL(string: "https://llm-proxy.ripul.io/secure/cms-credentials/int_123#tok")!))
    }

    func testRoundTripsCanonicalOpenArtefactURL() {
        let link = RipulArtefactLink(artefactId: "art_ddd3d5cc-4a52-4c25-9b78-771bb3921057")
        XCTAssertEqual(link.openArtefactURL.absoluteString, "ripul://open-artefact?id=art_ddd3d5cc-4a52-4c25-9b78-771bb3921057")
        XCTAssertEqual(RipulArtefactLink.parse(link.openArtefactURL), link)
    }

    func testExtractsArtefactIdFromReviewQuestionIdAndPendingQuestion() throws {
        XCTAssertEqual(
            RipulArtefactLink.artefactId(fromReviewQuestionId: "artefact_review:art_ddd3d5cc-4a52-4c25-9b78-771bb3921057:r1"),
            "art_ddd3d5cc-4a52-4c25-9b78-771bb3921057"
        )
        XCTAssertEqual(
            RipulArtefactLink.artefactId(fromReviewQuestionId: "artefact_review:art_123:r42"),
            "art_123"
        )
        XCTAssertEqual(
            RipulArtefactLink.artefactId(fromReviewQuestionId: "artefact_review:art_123"),
            "art_123"
        )
        XCTAssertNil(RipulArtefactLink.artefactId(fromReviewQuestionId: "cli_ask_user_1"))
        XCTAssertNil(RipulArtefactLink.artefactId(fromReviewQuestionId: "artefact_review:"))
        XCTAssertNil(RipulArtefactLink.artefactId(fromReviewQuestionId: "artefact_review::r1"))

        let withExplicitId = PendingAgentQuestion(
            chatId: "cli_1",
            questionId: "artefact_review:art_old:r1",
            title: "Plan",
            question: "2 decisions waiting",
            blocking: 0,
            createdAt: 1,
            expiresAt: nil,
            artefactId: "art_explicit"
        )
        XCTAssertEqual(RipulArtefactLink.artefactId(from: withExplicitId), "art_explicit")

        let fallbackFromQuestionId = PendingAgentQuestion(
            chatId: "artefact:art_123",
            questionId: "artefact_review:art_123:r3",
            title: "Plan",
            question: "2 decisions waiting",
            blocking: 0,
            createdAt: 1,
            expiresAt: nil
        )
        XCTAssertEqual(RipulArtefactLink.artefactId(from: fallbackFromQuestionId), "art_123")
    }

    #if os(iOS)
    @MainActor
    func testOpenListedClosedArtefactReviewPostsOpenArtefactURL() {
        var received: [URL] = []
        let token = NotificationCenter.default.addObserver(
            forName: .ripulOpenAppURL,
            object: nil,
            queue: nil
        ) { note in
            if let url = note.object as? URL {
                received.append(url)
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let closedReview = QuestionHistoryItem(
            chatId: "artefact:art_ddd3d5cc",
            questionId: "artefact_review:art_ddd3d5cc:r1",
            title: "Trainyard Generic Shipping Plan",
            question: "2 decisions waiting for review in this artefact:",
            state: "closed",
            askedAt: 1_765_900_000_000
        )
        WaitingOnYouCentre.shared.openListed(closedReview)
        XCTAssertEqual(received, [URL(string: "ripul://open-artefact?id=art_ddd3d5cc")!])
    }
    #endif
}
