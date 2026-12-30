import XCTest
@testable import RipulAgentCore
@testable import RipulUI

@MainActor
final class ChatTrainyardPanelTests: XCTestCase {
    func testDecodesJobTrainBatchAndOpenTargets() {
        let payload: [String: Any] = [
            "chatId": "cli_alpha",
            "activeCount": 2,
            "waitingCount": 1,
            "runningCount": 1,
            "failedCount": 0,
            "hasAttention": false,
            "items": [
                [
                    "id": "job_42",
                    "kind": "job",
                    "workCategory": "test",
                    "title": "Unit tests",
                    "statusLabel": "Running",
                    "detail": "2/5 · Running auth suite",
                    "why": "Check auth regression before pushing",
                    "state": "running",
                    "watching": false,
                    "since": 1_800_000_000_000.0,
                    "expectedMs": 120_000.0,
                    "machineName": "Mac Studio",
                    "progressStep": "2/5",
                    "progressFraction": 0.4,
                    "recentLogLines": ["RUN auth.test.ts", "PASS login.test.ts"],
                    "artifacts": [["name": "report", "note": "summary ready"]],
                    "indentLevel": 0,
                    "machineId": "machine_studio",
                    "jobId": "job_42",
                    "canStop": true,
                ],
                [
                    "id": "train_7",
                    "kind": "train",
                    "workCategory": "release",
                    "title": "ios train",
                    "statusLabel": "Queued",
                    "detail": "Waiting for the train ahead to arrive",
                    "state": "waiting",
                    "since": 1_800_000_010_000.0,
                    "stepsDone": 1,
                    "stepsTotal": 3,
                    "machineId": "machine_studio",
                    "projectId": "ripul",
                    "trainId": "train_6",
                    "canForce": true,
                ],
            ],
        ]

        let snapshot = ChatTrainyardPanelSnapshot(dict: payload)
        XCTAssertNotNil(snapshot)
        XCTAssertEqual(snapshot?.chatId, "cli_alpha")
        XCTAssertEqual(snapshot?.activeCount, 2)
        XCTAssertEqual(snapshot?.items.count, 2)

        let job = snapshot?.items[0]
        XCTAssertEqual(job?.kind, .job)
        XCTAssertEqual(job?.workCategory, .test)
        XCTAssertEqual(job?.progressFraction, 0.4)
        XCTAssertEqual(job?.recentLogLines, ["RUN auth.test.ts", "PASS login.test.ts"])
        XCTAssertEqual(job?.artifacts.map(\.name), ["report"])
        XCTAssertEqual(job?.openTarget, ["machineId": "machine_studio", "jobId": "job_42"])
        XCTAssertEqual(job?.canStop, true)

        let train = snapshot?.items[1]
        XCTAssertEqual(train?.kind, .train)
        XCTAssertEqual(train?.state, .waiting)
        XCTAssertEqual(train?.openTarget, ["machineId": "machine_studio", "projectId": "ripul", "trainId": "train_6"])
        XCTAssertEqual(train?.canForce, true)
    }

    func testStoreIsolatesChatsAndDefersUpdatesDuringScrollHold() {
        let queue = ScrollDeferredWorkQueue()
        let store = ChatTrainyardStore(deferredWork: queue)

        let dict: [String: Any] = [
            "type": "agent-framework:trainyard:panel",
            "chatId": "cli_a",
            "snapshot": [
                "chatId": "cli_a",
                "activeCount": 1,
                "items": [[
                    "id": "job_1",
                    "kind": "job",
                    "workCategory": "build",
                    "title": "Build RipulApp",
                    "statusLabel": "Running",
                    "detail": "Compiling NativeChatView.swift",
                    "state": "running",
                    "jobId": "job_1",
                ]],
            ],
        ]

        store.receive(dict)
        XCTAssertEqual(store.snapshot(for: "cli_a")?.items.first?.id, "job_1")
        XCTAssertNil(store.snapshot(for: "cli_b"))
        XCTAssertEqual(store.snapshot(for: "local_alias", canonicalFallback: "cli_a")?.items.first?.id, "job_1")

        // Updates arriving while a scroll/slide hold is active wait until release.
        queue.beginSlide()
        store.receive(["type": "agent-framework:trainyard:panel", "chatId": "cli_a", "snapshot": NSNull()])
        XCTAssertEqual(store.snapshot(for: "cli_a")?.items.first?.id, "job_1")

        queue.endSlide()
        XCTAssertNil(store.snapshot(for: "cli_a"))
    }

    func testExpandedDetailOmitsLinesAlreadyInRecentLogPreview() {
        // Exact match modulo repeated whitespace (e.g. git push line in proportional vs monospace).
        let echoJob = ChatTrainyardItem(dict: [
            "id": "job_echo",
            "kind": "job",
            "title": "SDK 0.10.25 tests, release check & publish",
            "statusLabel": "Running",
            "detail": "90c038559..5cc20c348 HEAD -> main",
            "state": "running",
            "recentLogLines": [
                "HEAD is up to date.",
                "To https://github.com/ripulio/ripul.git",
                "90c038559..5cc20c348  HEAD -> main",
            ],
        ])
        XCTAssertNil(echoJob?.expandedDetail)

        // Distinct ::progress:: summary stays visible above the log preview.
        let progressJob = ChatTrainyardItem(dict: [
            "id": "job_prog",
            "kind": "job",
            "title": "Unit tests",
            "statusLabel": "Running",
            "detail": "2/5 · Running auth suite",
            "state": "running",
            "recentLogLines": ["RUN auth.test.ts", "PASS login.test.ts"],
        ])
        XCTAssertEqual(progressJob?.expandedDetail, "2/5 · Running auth suite")

        // Compound train/status detail strips only the duplicated trailing log line.
        let trainItem = ChatTrainyardItem(dict: [
            "id": "train_9",
            "kind": "train",
            "title": "web train",
            "statusLabel": "Running",
            "detail": "Running the job · Built bundle in 4.2s",
            "state": "running",
            "recentLogLines": ["Building client...", "Built bundle in 4.2s"],
        ])
        XCTAssertEqual(trainItem?.expandedDetail, "Running the job")

        // Middle-ellipsized long log line (200-char lastLogLine vs 160-char recentLogLines).
        let longPrefix = "Compiling /Users/petermaude/Documents/ripul/ripul-ios-sdk/Sources/RipulAgent"
        let longSuffix = "ChatTrainyardPanel.swift -target arm64-apple-ios26.0"
        let clippedJob = ChatTrainyardItem(dict: [
            "id": "job_clip",
            "kind": "job",
            "title": "Build",
            "statusLabel": "Running",
            "detail": "\(longPrefix)/ExtraDir/SubDir/\(longSuffix)",
            "state": "running",
            "recentLogLines": ["\(longPrefix) … \(longSuffix)"],
        ])
        XCTAssertNil(clippedJob?.expandedDetail)

        // Without log lines, detail always remains visible.
        let queuedJob = ChatTrainyardItem(dict: [
            "id": "job_wait",
            "kind": "job",
            "title": "Build iOS app",
            "statusLabel": "Queued",
            "detail": "Queued after job_55",
            "state": "waiting",
        ])
        XCTAssertEqual(queuedJob?.expandedDetail, "Queued after job_55")
    }

    func testExpandedSummaryTitleDescribesMultiItemCounts() {
        let snapshot = ChatTrainyardPanelSnapshot(dict: [
            "chatId": "cli_multi",
            "items": [
                [
                    "id": "job_1",
                    "kind": "job",
                    "title": "Unit tests",
                    "detail": "Running",
                    "state": "running",
                ],
                [
                    "id": "job_2",
                    "kind": "job",
                    "title": "Build iOS",
                    "detail": "Queued",
                    "state": "waiting",
                ],
                [
                    "id": "job_3",
                    "kind": "job",
                    "title": "Lint",
                    "detail": "Done",
                    "state": "done",
                ],
            ],
        ])
        XCTAssertEqual(snapshot?.expandedSummaryTitle, "Trainyard · 1 running, 1 waiting, 1 done")
    }
}
