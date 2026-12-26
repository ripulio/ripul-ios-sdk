import XCTest
import SwiftUI
import MarkdownUI
#if canImport(UIKit)
import UIKit
#endif
@testable import RipulAgentCore
@testable import RipulCmsUI

@MainActor
final class CmsArtefactTests: XCTestCase {
    func testDecodesCmsArtefactDefinitionAndCollectsQuestions() throws {
        let json = """
        {
          "runtime": "cms/v1",
          "title": "wac 3.1 triage",
          "description": "Live release board",
          "projectId": "proj_wac31",
          "defaultAgentId": "cli_coord_31",
          "submitMode": "batch",
          "widget": {
            "headline": "wac 3.1",
            "subtitle": "2 items",
            "openLabel": "Open",
            "highlights": [{ "label": "Open", "value": "2", "tone": "warning" }]
          },
          "blocks": [
            { "id": "bug-1", "type": "ripulBug", "props": { "bugId": "B60" } },
            {
              "id": "sec-1",
              "type": "section",
              "props": { "title": "Decisions" },
              "children": [
                {
                  "id": "q-1",
                  "type": "ripulQuestion",
                  "props": {
                    "itemKey": "b60-rounding",
                    "title": "B60 rounding",
                    "prompt": "Combined or per-segment?",
                    "level": "release",
                    "options": [
                      { "label": "Combined", "recommended": true },
                      { "label": "Per segment" }
                    ]
                  }
                }
              ]
            },
            {
              "id": "embed-1",
              "type": "htmlEmbed",
              "props": { "html": "<div>Mock</div>", "height": 220 }
            }
          ]
        }
        """
        let def = try JSONDecoder().decode(CmsArtefactDefinitionData.self, from: Data(json.utf8))
        XCTAssertEqual(def.runtime, "cms/v1")
        XCTAssertEqual(def.projectId, "proj_wac31")
        XCTAssertFalse(def.isInstantSubmit)
        XCTAssertEqual(def.blocks.count, 3)

        let questions = collectCmsArtefactQuestionBlocks(from: def.blocks)
        XCTAssertEqual(questions.count, 1)
        XCTAssertEqual(questions.first?.props.string("itemKey"), "b60-rounding")
    }

    func testRegistersAllElevenNativeRipulPlatformBlocksInCmsBlockRegistry() {
        for type in [
            "ripulBug",
            "ripulBugList",
            "ripulQuestion",
            "ripulDecision",
            "ripulThread",
            "ripulChecklist",
            "ripulComparison",
            "ripulObservation",
            "ripulObservationList",
            "ripulBuild",
            "htmlEmbed",
        ] {
            XCTAssertTrue(CmsBlockRegistry.supports(type), "Expected \(type) in CmsBlockRegistry")
        }
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.ripulBug@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.ripulChecklist@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.ripulComparison@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.ripulObservation@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.ripulBuild@1"))
        XCTAssertTrue(CmsBlockRegistry.capabilities.contains("block.htmlEmbed@1"))
    }

    func testFeatureSwitchDefaultsOnAndToggles() {
        UserDefaults.standard.removeObject(forKey: CmsArtefactFeature.defaultsKey)
        XCTAssertTrue(CmsArtefactFeature.isEnabled)
        CmsArtefactFeature.setEnabled(false)
        XCTAssertFalse(CmsArtefactFeature.isEnabled)
        CmsArtefactFeature.setEnabled(true)
        XCTAssertTrue(CmsArtefactFeature.isEnabled)
        UserDefaults.standard.removeObject(forKey: CmsArtefactFeature.defaultsKey)
    }

    func testDecodesBugDetailWithImageAndVideoAttachments() throws {
        let json = """
        {
          "bug": {
            "id": "bug_60",
            "number": 60,
            "title": "Split shift rounding mismatch",
            "status": "in_progress",
            "severity": "high",
            "priority": "urgent",
            "targetRelease": "3.1",
            "attachmentCount": 2
          },
          "comments": [],
          "attachments": [
            {
              "id": "att_1",
              "kind": "image",
              "mediaType": "image/png",
              "filename": "payslip.png",
              "url": "https://cdn.ripul.io/payslip.png",
              "caption": "Before fix"
            },
            {
              "id": "att_2",
              "kind": "video",
              "mediaType": "video/mp4",
              "filename": "repro.mp4",
              "url": "https://cdn.ripul.io/repro.mp4"
            }
          ]
        }
        """
        let env = try JSONDecoder().decode(CmsArtefactBugDetailEnvelope.self, from: Data(json.utf8))
        XCTAssertEqual(env.bug.priority, "urgent")
        XCTAssertEqual(env.bug.attachmentCount, 2)
        XCTAssertEqual(env.attachments?.count, 2)
        XCTAssertEqual(env.attachments?[0].isVideo, false)
        XCTAssertEqual(env.attachments?[0].caption, "Before fix")
        XCTAssertEqual(env.attachments?[1].isVideo, true)
        XCTAssertEqual(env.attachments?[1].filename, "repro.mp4")
    }

    func testPendingQuestionArtefactReviewFields() throws {
        let json = """
        {
          "chatId": "cli_coord_31",
          "questionId": "artefact_review:art_123:r2",
          "title": "wac 3.1 release decisions",
          "question": "3 decisions awaiting review in wac 3.1.",
          "blocking": 0,
          "createdAt": 1765900000000,
          "kind": "reply",
          "header": "Artefact review",
          "project": "wac 3.1",
          "artefactId": "art_123",
          "artefactOpenCount": 3
        }
        """
        let item = try JSONDecoder().decode(PendingAgentQuestion.self, from: Data(json.utf8))
        XCTAssertTrue(item.isArtefactReview)
        XCTAssertEqual(item.artefactId, "art_123")
        XCTAssertEqual(item.artefactOpenCount, 3)
        XCTAssertFalse(item.isAnswerableHere)
        XCTAssertFalse(item.canDiscuss)

        // Regular question linked to an artefact remains answerable (not grouped artefact_review:)
        let linkedJson = """
        {
          "chatId": "cli_coord_31",
          "questionId": "q_wait_60",
          "title": "3.1 coordinator",
          "question": "Round combined or per segment?",
          "blocking": 1,
          "createdAt": 1765900000000,
          "kind": "question",
          "threadId": "thr_1",
          "actionId": "act_1",
          "options": [{ "label": "Combined" }, { "label": "Per segment" }],
          "artefactId": "art_123"
        }
        """
        let linked = try JSONDecoder().decode(PendingAgentQuestion.self, from: Data(linkedJson.utf8))
        XCTAssertFalse(linked.isArtefactReview)
        XCTAssertEqual(linked.artefactId, "art_123")
        XCTAssertTrue(linked.isAnswerableHere)
    }

    func testDecodesV12LiveStateStancesChecklistsAndDualSignOff() throws {
        let stateJson = """
        {
          "artefactId": "art_v12",
          "latestRevision": 4,
          "version": 4,
          "updatedAt": "2026-12-17T12:00:00Z",
          "project": { "id": "proj_wac31", "name": "wac 3.1" },
          "summary": {
            "totalQuestions": 3,
            "decidedQuestions": 1,
            "openQuestions": 2,
            "checklistTotal": 4,
            "checklistDone": 2,
            "openBugs": 5,
            "discussedItems": 1
          },
          "stances": {
            "ship-call": [
              {
                "itemKey": "ship-call",
                "userId": "peter",
                "userName": "Peter",
                "choice": "Ship tonight",
                "note": "Green on iPhone",
                "updatedAt": "2026-12-17T12:00:00Z"
              },
              {
                "itemKey": "ship-call",
                "userId": "george",
                "userName": "George",
                "choice": "Hold until morning",
                "updatedAt": "2026-12-17T12:01:00Z"
              }
            ]
          },
          "checklists": {
            "release-chk": {
              "tax": {
                "blockId": "release-chk",
                "itemId": "tax",
                "checked": true,
                "checkedByName": "George",
                "checkedByKind": "person",
                "updatedAt": "2026-12-17T12:02:00Z"
              }
            }
          },
          "threadCounts": { "ship-call": 2 }
        }
        """
        let state = try JSONDecoder().decode(CmsArtefactStateEnvelope.self, from: Data(stateJson.utf8))
        XCTAssertEqual(state.latestRevision, 4)
        XCTAssertEqual(state.summary.checklistTotal, 4)
        XCTAssertEqual(state.summary.checklistDone, 2)
        XCTAssertEqual(state.stances["ship-call"]?.count, 2)
        XCTAssertEqual(state.checklists["release-chk"]?["tax"]?.checked, true)
        XCTAssertEqual(state.checklists["release-chk"]?["tax"]?.checkedByName, "George")

        let commitJson = """
        {
          "committed": [
            {
              "itemKey": "ship-call",
              "awaitingSignOff": true,
              "agreedCount": 1,
              "requiredCount": 2,
              "conflicting": true,
              "signers": ["Peter", "George"]
            }
          ],
          "notified": false,
          "remainingDraft": {
            "artefactId": "art_v12",
            "revision": 4,
            "answers": {},
            "updatedAt": "2026-12-17T12:03:00Z"
          }
        }
        """
        let committed = try JSONDecoder().decode(CmsArtefactCommitResultData.self, from: Data(commitJson.utf8))
        XCTAssertEqual(committed.committed.first?.awaitingSignOff, true)
        XCTAssertEqual(committed.committed.first?.conflicting, true)
        XCTAssertEqual(committed.committed.first?.signers, ["Peter", "George"])

        let detailCardJson = """
        {
          "artefact": { "id": "art_v12", "title": "Wac 3.1 Triage", "latestRevision": 3 },
          "access": { "read": true, "run": true },
          "project": { "id": "proj_wac31", "name": "wac 3.1" },
          "revision": {
            "revision": 2,
            "definition": {
              "runtime": "cms/v1",
              "title": "Wac 3.1 Triage",
              "description": "Live board",
              "blocks": [{ "id": "b1", "type": "markdown", "props": { "content": "Hi" } }]
            }
          }
        }
        """
        let detailCard = try JSONDecoder().decode(CmsArtefactDetailCardEnvelope.self, from: Data(detailCardJson.utf8))
        XCTAssertEqual(detailCard.artefact.latestRevision, 3)
        XCTAssertEqual(detailCard.access.run, true)
        XCTAssertEqual(detailCard.project?.name, "wac 3.1")
        XCTAssertEqual(detailCard.revision.revision, 2)
        XCTAssertEqual(detailCard.revision.definition.runtime, "cms/v1")
    }

    func testShortLeadInHeadingDetection() {
        XCTAssertTrue(CmsArtefactMarkdown.isShortLeadInHeading("### Today"))
        XCTAssertTrue(CmsArtefactMarkdown.isShortLeadInHeading("### Now: the bug\nThe red rings mark the square top corners."))
        XCTAssertFalse(CmsArtefactMarkdown.isShortLeadInHeading("## Plan\n- First item\n- Second item"))
        XCTAssertFalse(CmsArtefactMarkdown.isShortLeadInHeading("### Side by side\n\n| A | B |\n|---|---|\n| 1 | 2 |"))
        XCTAssertFalse(CmsArtefactMarkdown.isShortLeadInHeading("### D · Opens inside\n" + String(repeating: "word ", count: 35)))
        XCTAssertFalse(CmsArtefactMarkdown.isShortLeadInHeading("Plain paragraph without a heading."))
    }

    #if canImport(UIKit)
    func testCmsArtefactMarkdownViewStaysCompactAndAlignedInsideSwiftUIList() {
        let sample = """
        ## iPhone 3.1.1 final build is ready for you: **202612210243**

        **Install it:** https://wac-ota.osintsupport.workers.dev/install.html (Beta and normal app).

        ### Tested overnight
        - **All 350 automated test suites pass.**
        - **Detailed pay checks: 71 of 71 unchanged.**
        - **Multi add Saved:**
          - a saved entry fills exactly the same in single add and Multi add (Early, Late, Night);
          - a filled row pays the same as the same times typed (£90.00 for 7h30).
        - **Full run-through on a fresh test account: 11 checks passed, none failed, no crashes.** Covered: sign-up, add job, single add (typed and saved), Multi add (typed, saved and mixed), clock in and out, Records and charts, the tax switch, pending approval, the Jobs list, Shift timing, and unnamed-control check.
        """

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 1400))
        window.overrideUserInterfaceStyle = .dark
        let def = CmsArtefactDefinitionData(
            runtime: "cms/v1",
            title: "iPhone 3.1.1: where it is, and 3 calls for George",
            description: "Plain-English status of the iPhone 3.1.1 update, with before/after screenshots of the wording change and the calls George needs to make.",
            projectId: "prj_wac31",
            defaultAgentId: nil,
            submitMode: "batch",
            surfaceInWaitingOnYou: nil,
            widget: nil,
            blocks: [
                CmsArtefactBlockData(
                    id: "status",
                    type: "markdown",
                    props: ["content": .string(sample)],
                    children: nil,
                    tabKey: nil
                ),
                CmsArtefactBlockData(
                    id: "q-b285",
                    type: "ripulQuestion",
                    props: [
                        "itemKey": .string("b285-correct-approved"),
                        "title": .string("Prepare a correction for past entries built at the wrong rate?"),
                        "prompt": .string("The server fix stops new ones either way."),
                        "level": .string("release"),
                        "options": .array([
                            .object(["label": .string("Yes, prepare it and show me first")]),
                            .object(["label": .string("No, leave past entries")]),
                        ]),
                    ],
                    children: nil,
                    tabKey: nil
                ),
            ]
        )
        let host = UIHostingController(
            rootView: CmsArtefactView(
                artefactId: "art_test_311",
                revision: 13,
                definition: def,
                project: CmsArtefactProjectRefData(id: "prj_wac31", name: "Wac 3.1", coordinatorChatId: nil),
                canRun: true,
                baseURL: URL(string: "https://example.com")!,
                getToken: { nil }
            )
            .preferredColorScheme(.dark)
        )
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.view.layoutIfNeeded()

        func findCollectionView(_ view: UIView) -> UICollectionView? {
            if let cv = view as? UICollectionView { return cv }
            for sub in view.subviews {
                if let cv = findCollectionView(sub) { return cv }
            }
            return nil
        }

        guard let cv = findCollectionView(host.view) else {
            XCTFail("Expected UICollectionView backing SwiftUI List")
            return
        }
        cv.layoutIfNeeded()
        let contentHeight = cv.collectionViewLayout.collectionViewContentSize.height
        window.isHidden = true

        // With the broken BulletedListLayout List probe, this page explodes past 1450pt.
        // With CmsArtefactMarkdownView's list-safe markers + compact single-question header, it stays well under 1150pt.
        XCTAssertGreaterThan(contentHeight, 500)
        XCTAssertLessThan(contentHeight, 1150, "CmsArtefactView inside SwiftUI.List should stay compact (got \(contentHeight)pt)")
    }
    #endif
}
