import XCTest
@testable import RipulAgentCore
import RipulCmsEngine
@testable import RipulCmsUI
@testable import RipulRepoNavigator

final class ProjectBugsTests: XCTestCase {
    func testDecodesBugListPageAndCounts() throws {
        let json = """
        {
          "bugs": [
            {
              "id": "bug_1",
              "projectId": "prj_1",
              "projectName": "Wac 3.1",
              "number": 12,
              "title": "Totals mismatch on overtime shift",
              "description": "Repro steps",
              "status": "fixed",
              "severity": "high",
              "areaId": "area_1",
              "areaName": "Pay",
              "files": ["server/pay.ts:42"],
              "labels": ["pay", "ios"],
              "reportedById": "user_2",
              "reportedByName": "George",
              "reportedByKind": "person",
              "fixedIn": "rc4b",
              "fixedByName": "Pay Fixer",
              "reopenCount": 1,
              "commentCount": 3,
              "role": "member",
              "canEdit": false,
              "canTriage": false,
              "canVerify": true,
              "createdAt": 1700000000000,
              "updatedAt": 1700000100000
            }
          ],
          "counts": { "open": 4, "inProgress": 2, "fixed": 1, "verified": 9, "total": 16 },
          "projects": [{ "id": "prj_1", "name": "Wac 3.1", "role": "member" }]
        }
        """.data(using: .utf8)!

        let page = PendingQuestionStore.decodeBugListPage(json)
        XCTAssertNotNil(page)
        XCTAssertEqual(page?.bugs.count, 1)
        let bug = try XCTUnwrap(page?.bugs.first)
        XCTAssertEqual(bug.keyLabel, "B12")
        XCTAssertEqual(bug.status, .fixed)
        XCTAssertEqual(bug.severity, .high)
        XCTAssertTrue(bug.isMember)
        XCTAssertTrue(bug.canVerify)
        XCTAssertFalse(bug.canTriage)
        XCTAssertEqual(bug.reopenCount, 1)
        XCTAssertEqual(page?.counts.total, 16)
    }

    func testDecodesLookAlikeConflictAndComments() throws {
        let conflictJson = """
        {
          "error": {
            "type": "error",
            "message": "Active bugs look like the same issue.",
            "code": "LOOK_ALIKE",
            "lookAlike": [
              {
                "id": "bug_9",
                "number": 9,
                "title": "Keyboard covers Send button",
                "description": "",
                "status": "open",
                "severity": "medium",
                "reportedById": "u1",
                "reportedByName": "Peter",
                "reportedByKind": "person",
                "reopenCount": 0,
                "commentCount": 0,
                "role": "owner",
                "canEdit": true,
                "canTriage": true,
                "canVerify": true,
                "createdAt": 1700000000000,
                "updatedAt": 1700000000000
              }
            ]
          }
        }
        """.data(using: .utf8)!

        let conflict = PendingQuestionStore.decodeLookAlikeReply(conflictJson)
        XCTAssertEqual(conflict?.error?.lookAlike?.first?.number, 9)

        let detailJson = """
        {
          "bug": {
            "id": "bug_9",
            "number": 9,
            "title": "Keyboard covers Send button",
            "description": "",
            "status": "verified",
            "severity": "medium",
            "reportedById": "u1",
            "reportedByName": "Peter",
            "reportedByKind": "person",
            "reopenCount": 0,
            "commentCount": 1,
            "role": "owner",
            "canEdit": true,
            "canTriage": true,
            "canVerify": true,
            "createdAt": 1700000000000,
            "updatedAt": 1700000000000
          },
          "comments": [
            {
              "id": "bgc_1",
              "bugId": "bug_9",
              "authorId": "u1",
              "authorName": "Agent",
              "authorKind": "agent",
              "kind": "status_change",
              "body": "Status: Fixed → Verified",
              "createdAt": 1700000050000,
              "updatedAt": 1700000050000
            }
          ]
        }
        """.data(using: .utf8)!

        let detail = PendingQuestionStore.decodeBugDetailReply(detailJson)
        XCTAssertEqual(detail?.comments.first?.isStatusChange, true)
        XCTAssertEqual(detail?.comments.first?.isAgent, true)
        XCTAssertNil(detail?.attachments)
        XCTAssertEqual(detail?.bug.attachmentsTotal, 0)
        XCTAssertEqual(BugStatus.verified.isClosed, true)
        XCTAssertEqual(BugStatus.fixed.isActive, true)
    }

    func testDecodesBugDetailWithImageAndVideoAttachments() throws {
        let json = """
        {
          "bug": {
            "id": "bug_10",
            "number": 10,
            "title": "Spinner stalls after retry",
            "description": "See video",
            "status": "open",
            "severity": "high",
            "reportedById": "u1",
            "reportedByName": "Peter",
            "reportedByKind": "person",
            "reopenCount": 0,
            "commentCount": 1,
            "attachmentCount": 2,
            "role": "owner",
            "canEdit": true,
            "canTriage": true,
            "canVerify": true,
            "createdAt": 1700000000000,
            "updatedAt": 1700000100000
          },
          "comments": [
            {
              "id": "bgc_10",
              "bugId": "bug_10",
              "authorId": "u2",
              "authorName": "Peter",
              "authorKind": "person",
              "kind": "comment",
              "body": "Captured screen recording",
              "createdAt": 1700000050000,
              "updatedAt": 1700000050000
            }
          ],
          "attachments": [
            {
              "id": "bga_img",
              "bugId": "bug_10",
              "commentId": null,
              "kind": "image",
              "mediaType": "image/png",
              "filename": "stalled.png",
              "size": 20480,
              "url": "/v1/files/artifacts/bugs/bug_10/stalled.png",
              "width": 1170,
              "height": 2532,
              "uploadedById": "u1",
              "uploadedByName": "Peter",
              "uploadedByKind": "person",
              "canDelete": true,
              "createdAt": 1700000010000
            },
            {
              "id": "bga_vid",
              "bugId": "bug_10",
              "commentId": "bgc_10",
              "kind": "video",
              "mediaType": "video/mp4",
              "filename": "repro.mp4",
              "size": 2621440,
              "url": "/v1/files/artifacts/bugs/bug_10/repro.mp4",
              "durationMs": 12400,
              "uploadedById": "u2",
              "uploadedByName": "Peter",
              "uploadedByKind": "person",
              "canDelete": true,
              "createdAt": 1700000060000
            }
          ]
        }
        """.data(using: .utf8)!

        let detail = try XCTUnwrap(PendingQuestionStore.decodeBugDetailReply(json))
        XCTAssertEqual(detail.bug.attachmentsTotal, 2)
        let attachments = try XCTUnwrap(detail.attachments)
        XCTAssertEqual(attachments.count, 2)

        XCTAssertTrue(attachments[0].isImage)
        XCTAssertFalse(attachments[0].isVideo)
        XCTAssertEqual(attachments[0].sizeLabel, "20 KB")
        XCTAssertNil(attachments[0].durationLabel)

        XCTAssertTrue(attachments[1].isVideo)
        XCTAssertEqual(attachments[1].commentId, "bgc_10")
        XCTAssertEqual(attachments[1].sizeLabel, "2.5 MB")
        XCTAssertEqual(attachments[1].durationLabel, "0:12")
    }

    func testProjectSummaryBackwardCompatibleWithoutOpenBugs() throws {
        let json = """
        {
          "projects": [
            {
              "id": "prj_old",
              "name": "Legacy",
              "createdAt": 1700000000000,
              "decisions": 3,
              "chats": 2
            }
          ]
        }
        """.data(using: .utf8)!
        let reply = PendingQuestionStore.decodeProjectsReply(json)
        XCTAssertEqual(reply?.projects.first?.openBugs, nil)
    }

    func testCommentBarBottomClearanceForDuoPortraitAndKeyboard() {
        let duoBar = CGRect(x: 135.5, y: 873, width: 398, height: 62)

        // Open Duo portrait: detail reaches the bottom safe-area inset (951 - 34 = 917),
        // so the composer lifts 52pt (44pt bar overlap + 8pt gap) above the bar.
        XCTAssertEqual(
            BugDetailLayout.commentBarBottomClearance(detailMaxY: 917, bottomBarFrame: duoBar),
            52
        )

        // When the host already inset the detail to the bar's top edge (873), keep an 8pt gap.
        XCTAssertEqual(
            BugDetailLayout.commentBarBottomClearance(detailMaxY: 873, bottomBarFrame: duoBar),
            8
        )

        // When the keyboard lifts the view well above the floating bar, clearance drops to 0.
        XCTAssertEqual(
            BugDetailLayout.commentBarBottomClearance(detailMaxY: 580, bottomBarFrame: duoBar),
            0
        )

        // Side rail / Catalyst (nil bottom bar) and unmeasured frames need no extra clearance.
        XCTAssertEqual(
            BugDetailLayout.commentBarBottomClearance(detailMaxY: 917, bottomBarFrame: nil),
            0
        )
        XCTAssertEqual(
            BugDetailLayout.commentBarBottomClearance(detailMaxY: 0, bottomBarFrame: duoBar),
            0
        )
    }

    func testBugDetailTabsAndFollowUpDecoding() throws {
        XCTAssertEqual(
            BugDetailTab.allCases.map(\.label),
            ["Details", "Evidence", "Comments", "Resolution", "Follow up"]
        )

        let json = """
        {
          "bug": {
            "id": "bug_11",
            "number": 11,
            "title": "Export truncates notes",
            "description": "Repro",
            "status": "fixed",
            "severity": "medium",
            "reportedById": "u1",
            "reportedByName": "Peter",
            "reportedByKind": "person",
            "fixedIn": "fe0fe37b3",
            "resolution": "Removed length cap",
            "followUp": "Verify on iPad after TestFlight",
            "reopenCount": 0,
            "commentCount": 0,
            "role": "owner",
            "canEdit": true,
            "canTriage": true,
            "canVerify": true,
            "createdAt": 1700000000000,
            "updatedAt": 1700000100000
          },
          "comments": []
        }
        """.data(using: .utf8)!
        let detail = try XCTUnwrap(PendingQuestionStore.decodeBugDetailReply(json))
        XCTAssertEqual(detail.bug.followUp, "Verify on iPad after TestFlight")
        XCTAssertEqual(detail.bug.fixedIn, "fe0fe37b3")
        XCTAssertEqual(detail.bug.resolution, "Removed length cap")
        XCTAssertEqual(detail.bug.resolvedKind, .bug)
    }

    func testDecodesAndEncodesExtendedBugMetadataAndProjectMove() throws {
        let json = """
        {
          "bugs": [
            {
              "id": "bug_20",
              "projectId": "prj_2",
              "projectName": "Wac 3.2",
              "number": 5,
              "title": "Split shifts across midnight",
              "description": "Allow overnight split",
              "kind": "feature",
              "status": "open",
              "severity": "medium",
              "priority": "urgent",
              "targetRelease": "3.2",
              "platform": "iOS",
              "component": "Payroll",
              "reportedBy": "George",
              "repoKey": "github.com/peter/wac",
              "reportedById": "u1",
              "reportedByName": "Bug filer 3.1",
              "reportedByKind": "agent",
              "reopenCount": 0,
              "commentCount": 0,
              "role": "owner",
              "canEdit": true,
              "canTriage": true,
              "canVerify": true,
              "createdAt": 1700000000000,
              "updatedAt": 1700000200000
            }
          ],
          "counts": { "open": 1, "inProgress": 0, "fixed": 0, "verified": 0, "total": 1 },
          "projects": [{ "id": "prj_2", "name": "Wac 3.2", "role": "owner" }],
          "releases": ["3.2", "3.1"],
          "platforms": ["iOS", "Web"],
          "components": ["Payroll"],
          "reporters": ["George", "Peter"],
          "labels": ["ios", "payroll"]
        }
        """.data(using: .utf8)!

        let page = try XCTUnwrap(PendingQuestionStore.decodeBugListPage(json))
        let bug = try XCTUnwrap(page.bugs.first)
        XCTAssertEqual(bug.kind, .feature)
        XCTAssertEqual(bug.resolvedKind, .feature)
        XCTAssertEqual(bug.priority, .urgent)
        XCTAssertEqual(bug.targetRelease, "3.2")
        XCTAssertEqual(bug.platform, "iOS")
        XCTAssertEqual(bug.component, "Payroll")
        XCTAssertEqual(bug.reportedBy, "George")
        XCTAssertEqual(bug.reportedByName, "Bug filer 3.1")
        XCTAssertEqual(bug.repoKey, "github.com/peter/wac")
        XCTAssertEqual(page.releases, ["3.2", "3.1"])
        XCTAssertEqual(page.platforms, ["iOS", "Web"])
        XCTAssertEqual(page.components, ["Payroll"])
        XCTAssertEqual(page.reporters, ["George", "Peter"])
        XCTAssertEqual(page.labels, ["ios", "payroll"])

        let mergedPlatforms = BugPlatformPresets.merged(with: ["ios", "Catalyst"])
        XCTAssertEqual(mergedPlatforms, ["iOS", "Android", "Web", "Mac", "Backend", "Catalyst"])

        let patch = BugPatch(
            projectId: "prj_2",
            kind: .improvement,
            priority: "",
            targetRelease: "3.3",
            platform: "Android",
            component: "Calendar",
            reportedBy: "Eden",
            repoKey: "github.com/peter/wac",
            files: ["src/calendar.swift:12"]
        )
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(patch)) as? [String: Any]
        XCTAssertEqual(encoded?["projectId"] as? String, "prj_2")
        XCTAssertEqual(encoded?["kind"] as? String, "improvement")
        XCTAssertEqual(encoded?["priority"] as? String, "")
        XCTAssertEqual(encoded?["targetRelease"] as? String, "3.3")
        XCTAssertEqual(encoded?["platform"] as? String, "Android")
        XCTAssertEqual(encoded?["component"] as? String, "Calendar")
        XCTAssertEqual(encoded?["reportedBy"] as? String, "Eden")
        XCTAssertEqual(encoded?["repoKey"] as? String, "github.com/peter/wac")
        XCTAssertEqual(encoded?["files"] as? [String], ["src/calendar.swift:12"])
        XCTAssertEqual(BugStatus.allowedTransitions(for: bug), BugStatus.allCases)
    }
}
