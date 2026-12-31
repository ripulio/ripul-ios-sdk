import XCTest
import SwiftUI
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulRepoNavigator

@MainActor
final class NativeTrainyardNoticeTests: XCTestCase {
    func testDecodesStructuredTrainNoticeSurvivesBackfillAndNeverSplits() throws {
        let store = NativeChatMessageStore()
        let row: [String: Any] = [
            "messageId": "user_msg_trainyard_ripul_train_12606_a",
            "role": "user",
            "method": "user-message",
            "content": "Trainyard: the mac-host train you asked for (train_12606) has arrived. Commit 3ddc230f3 shipped.",
            "senderLabel": "Trainyard",
            "senderNotice": "trainyard",
            "isGroupChat": true,
            "isOwnMessage": false,
            "trainyardNotice": [
                "kind": "train",
                "noticeId": "train_12606",
                "title": "mac-host train",
                "badge": "Shipped",
                "tone": "success",
                "symbol": "shipped",
                "chips": [
                    ["label": "train_12606", "code": true],
                    ["label": "mac-host", "icon": "tag"],
                    ["label": "3ddc230f3", "code": true, "icon": "commit"],
                ],
                "summary": "Shipped — arrival step \"bash scripts/restart-mac.sh\" ran.",
                "callout": "Built and published on Macbook: it had more room.",
                "details": [
                    ["label": "Commit", "value": "3ddc230f3", "code": true, "copyValue": "3ddc230f3"],
                ],
                "openTarget": [
                    "kind": "train",
                    "machineId": "machine-STUDIO",
                    "projectId": "ripul-1a53cb5d",
                    "trainId": "train_12606",
                    "label": "Open Train",
                ],
                "machineId": "machine-STUDIO",
            ],
        ]

        store.applyBackfill([row], chatId: "cli_test")
        let message = try XCTUnwrap(store.messages.first)
        let notice = try XCTUnwrap(message.trainyardNotice)

        XCTAssertEqual(message.senderNotice, .trainyard)
        XCTAssertEqual(notice.kind, .train)
        XCTAssertEqual(notice.noticeId, "train_12606")
        XCTAssertEqual(notice.title, "mac-host train")
        XCTAssertEqual(notice.badge, "Shipped")
        XCTAssertEqual(notice.tone, .success)
        XCTAssertEqual(notice.chips.count, 3)
        XCTAssertEqual(notice.openTarget?.label, "Open Train")
        XCTAssertEqual(notice.openTarget?.notificationUserInfo, [
            "machineId": "machine-STUDIO",
            "projectId": "ripul-1a53cb5d",
            "trainId": "train_12606",
        ])
        XCTAssertFalse(NativeChatMessageParts.splittable(message), "Structured Trainyard notices must stay whole")
        XCTAssertEqual(store.rows, [.user(message)])
    }

    func testDecodesAllNoticeKindsAndRejectsInvalidPayloads() throws {
        let batch = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "batch",
            "noticeId": "batch_19",
            "title": "Parity shards",
            "badge": "2 failed",
            "tone": "danger",
            "symbol": "failed",
            "itemsHeading": "Failed items",
            "items": [
                ["title": "shard-3", "value": "exit 1", "code": "/Users/dev/.ripul/trains/jobs/s3.log", "copyValue": "/Users/dev/.ripul/trains/jobs/s3.log"],
            ],
            "itemsDefaultExpanded": true,
            "openTarget": ["kind": "batch", "batchId": "batch_19", "label": "Open Batch"],
            "machineId": "machine-STUDIO",
        ]))
        XCTAssertEqual(batch.items.count, 1)
        XCTAssertTrue(batch.itemsDefaultExpanded)
        XCTAssertEqual(batch.openTarget?.notificationUserInfo, ["machineId": "machine-STUDIO", "batchId": "batch_19"])

        let reaper = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "process",
            "noticeId": "reap_7",
            "title": "Process reaper",
            "badge": "Killed",
            "tone": "danger",
            "symbol": "process",
            "openTarget": ["kind": "job", "jobId": "job_88", "label": "Open Job"],
            "machineId": "machine-STUDIO",
        ]))
        XCTAssertEqual(reaper.sfSymbol, "exclamationmark.triangle.fill")
        XCTAssertEqual(reaper.openTarget?.notificationUserInfo, ["machineId": "machine-STUDIO", "jobId": "job_88"])

        let watchdog = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "watchdog",
            "noticeId": "stall_5",
            "title": "Stall watchdog · turn recovered",
            "badge": "Turn recovered",
            "tone": "warning",
            "symbol": "watchdog",
        ]))
        XCTAssertEqual(watchdog.sfSymbol, "shield.checkered")

        let lease = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "lease",
            "noticeId": "lease_42",
            "title": "iPhone 17 Pro",
            "badge": "Booting",
            "tone": "info",
            "symbol": "waiting",
        ]))
        XCTAssertEqual(lease.tone, .info)

        let storage = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "storage",
            "noticeId": "storage-disk",
            "title": "Internal disk usage",
            "badge": "24 GB free",
            "tone": "warning",
            "symbol": "storage",
        ]))
        XCTAssertEqual(storage.sfSymbol, "internaldrive.fill")

        let request = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "request",
            "noticeId": "req_42",
            "title": "ios request",
            "badge": "Dropped",
            "tone": "danger",
            "symbol": "failed",
        ]))
        XCTAssertEqual(request.kind, .request)

        XCTAssertNil(NativeTrainyardNotice(dict: ["kind": "job", "noticeId": "job_1", "title": "x", "badge": "Succeeded", "tone": "success", "symbol": "shipped"]))
        XCTAssertNil(NativeTrainyardNotice(dict: ["kind": "train", "noticeId": "", "title": "x", "badge": "Shipped", "tone": "success", "symbol": "shipped"]))

        XCTAssertEqual(batch.helpSection, .batchFinished)
        XCTAssertEqual(reaper.helpSection, .processReaper)
        XCTAssertEqual(watchdog.helpSection, .stallTurnRecovered)
        XCTAssertEqual(lease.helpSection, .poolLeaseGranted)
        XCTAssertEqual(storage.helpSection, .internalDiskUsage)
        XCTAssertEqual(request.helpSection, .requestDropped)

        let autoParked = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "storage",
            "noticeId": "seat-park:paused/2026-fix",
            "title": "Warm slot auto-parked",
            "badge": "Auto-parked",
            "tone": "warning",
            "symbol": "archive",
            "chips": [["label": "ripul", "icon": "folder"]],
        ]))
        XCTAssertEqual(autoParked.sfSymbol, "archivebox.fill")
        XCTAssertEqual(autoParked.chips.first?.icon, .folder)
        XCTAssertEqual(autoParked.helpSection, .warmSlotAutoParked)

        let tidy = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "storage",
            "noticeId": "repo-tidy:ripul",
            "title": "Weekly repo tidy · ripul",
            "badge": "Weekly tidy",
            "tone": "info",
            "symbol": "branch",
            "chips": [["label": "2 paused", "icon": "archive"]],
        ]))
        XCTAssertEqual(tidy.sfSymbol, "arrow.triangle.branch")
        XCTAssertEqual(tidy.chips.first?.icon, .archive)
        XCTAssertEqual(tidy.helpSection, .weeklyRepoTidy)

        let hostUpd = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "process",
            "noticeId": "host-update:1",
            "title": "Mac mini host update",
            "badge": "Interrupted",
            "tone": "warning",
            "symbol": "stopped",
        ]))
        XCTAssertEqual(hostUpd.helpSection, .hostUpdateInterrupted)

        let hungChild = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "watchdog",
            "noticeId": "stall-child",
            "title": "Stall watchdog · hung child stopped",
            "badge": "Child stopped",
            "tone": "warning",
            "symbol": "watchdog",
        ]))
        XCTAssertEqual(hungChild.helpSection, .stallHungChild)

        let digest = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "batch",
            "noticeId": "jobs-digest:job_1-job_2-2",
            "title": "2 jobs finished",
            "subtitle": "Completed while this chat was mid-turn",
            "badge": "2/2 passed",
            "tone": "success",
            "symbol": "shipped",
        ]))
        XCTAssertEqual(digest.helpSection, .jobsDigest)

        let reclaimed = try XCTUnwrap(NativeTrainyardNotice(dict: [
            "kind": "storage",
            "noticeId": "seat-reclaimed:ripul:2:1",
            "title": "Warm slot reassigned",
            "badge": "Reassigned",
            "tone": "warning",
            "symbol": "storage",
        ]))
        XCTAssertEqual(reclaimed.helpSection, .warmSlotReassigned)
    }

    #if os(macOS)
    func testCompactTrainCardAndExpandedBatchFailureCardSizeAtPhoneWidth() {
        let train = NativeTrainyardNotice(
            kind: .train,
            noticeId: "train_12606",
            title: "mac-host train",
            badge: "Shipped",
            tone: .success,
            symbol: .shipped,
            chips: [
                .init(label: "train_12606", code: true),
                .init(label: "3ddc230f3", code: true, icon: .commit),
            ],
            summary: "Shipped — arrival step \"bash scripts/restart-mac.sh\" ran.",
            details: [.init(label: "Commit", value: "3ddc230f3", code: true, copyValue: "3ddc230f3")],
            openTarget: .init(kind: .train, machineId: "machine-STUDIO", projectId: "ripul-1a53cb5d", trainId: "train_12606", label: "Open Train")
        )
        let batchFailed = NativeTrainyardNotice(
            kind: .batch,
            noticeId: "batch_19",
            title: "Parity shards",
            subtitle: "Trainyard batch",
            badge: "2 failed",
            tone: .danger,
            symbol: .failed,
            chips: [.init(label: "batch_19", code: true)],
            summary: "6 of 8 items succeeded · 2 failed",
            callout: "Retry the failed items after fixing: ripul-train batch retry batch_19",
            itemsHeading: "Failed items",
            items: [
                .init(title: "shard-3", value: "exit 1", code: "/Users/dev/.ripul/trains/jobs/s3.log", copyValue: "/Users/dev/.ripul/trains/jobs/s3.log"),
                .init(title: "shard-7", value: "exit 2", code: "/Users/dev/.ripul/trains/jobs/s7.log", copyValue: "/Users/dev/.ripul/trains/jobs/s7.log"),
            ],
            itemsDefaultExpanded: true,
            openTarget: .init(kind: .batch, machineId: "machine-STUDIO", batchId: "batch_19", label: "Open Batch")
        )

        func measure(_ notice: NativeTrainyardNotice) -> CGSize {
            let view = NativeTrainyardNoticeCard(
                notice: notice,
                isHighlighted: false,
                hasTopSenderTab: true,
                onToggleToolbar: { _ in }
            ).frame(width: 340)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(x: 0, y: 0, width: 340, height: 1200)
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }

        let trainSize = measure(train)
        let batchSize = measure(batchFailed)
        XCTAssertGreaterThan(trainSize.height, 80)
        XCTAssertLessThan(trainSize.height, 260)
        XCTAssertGreaterThan(batchSize.height, trainSize.height + 60)
    }
    #endif
}
