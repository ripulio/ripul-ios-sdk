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
}
