import XCTest
import SwiftUI
@testable import RipulAgent

@MainActor
final class NativeTrainyardJobNoticeTests: XCTestCase {
    func testDecodesStructuredJobNoticeSurvivesBackfillAndNeverSplits() throws {
        let store = NativeChatMessageStore()
        let longLog = (1...120).map { "log line \($0)" }.joined(separator: "\n")
        let row: [String: Any] = [
            "messageId": "user_msg_trainyard_jobs_job_job_7410_a",
            "role": "user",
            "method": "user-message",
            "content": "[Trainyard job · job_7410 · Succeeded]\nLabel: Sim builds\nStatus: Succeeded (exit 0)\n\nLog tail:\n```\n\(longLog)\n```",
            "senderLabel": "Trainyard",
            "senderNotice": "trainyard",
            "isGroupChat": true,
            "isOwnMessage": false,
            "trainyardJob": [
                "kind": "job",
                "jobId": "job_7410",
                "label": "Sim builds: Dev + Store Release (4 freelance & beta gates)",
                "outcome": "succeeded",
                "exitCode": 0,
                "startedAt": 1_764_835_512_000.0,
                "endedAt": 1_764_835_989_000.0,
                "durationMs": 477_000.0,
                "cwd": "/Users/petermaude/Documents/wac",
                "command": "./scripts/sim-builds.sh",
                "logFile": "/Users/petermaude/.ripul/trains/jobs/job_7410.log",
                "ranOn": "Mac mini",
                "whereNote": "It ran on Mac mini, which had more room.",
                "logTail": longLog,
                "logTruncated": true,
                "machineId": "machine-STUDIO",
            ],
        ]

        store.applyBackfill([row], chatId: "cli_test")
        let message = try XCTUnwrap(store.messages.first)
        let job = try XCTUnwrap(message.trainyardJob)

        XCTAssertEqual(message.senderNotice, .trainyard)
        XCTAssertEqual(job.jobId, "job_7410")
        XCTAssertEqual(job.label, "Sim builds: Dev + Store Release (4 freelance & beta gates)")
        XCTAssertEqual(job.outcome, .succeeded)
        XCTAssertEqual(job.exitCode, 0)
        XCTAssertEqual(job.durationText, "7m 57s")
        XCTAssertEqual(job.badgeLabel, "Succeeded")
        XCTAssertEqual(job.ranOn, "Mac mini")
        XCTAssertEqual(job.calloutText, "It ran on Mac mini, which had more room.")
        XCTAssertEqual(job.shortLogFile, "~/.ripul/trains/jobs/job_7410.log")
        XCTAssertEqual(job.shortCwd, "~/Documents/wac")
        XCTAssertEqual(job.logLineCount, 120)
        XCTAssertTrue(job.logTruncated)
        XCTAssertFalse(job.defaultLogExpanded)
        XCTAssertEqual(job.machineId, "machine-STUDIO")
        XCTAssertFalse(NativeChatMessageParts.splittable(message), "Structured job notices must stay whole")
        XCTAssertEqual(store.rows, [.user(message)])
    }

    func testOutcomeFormattingForFailedStoppedAndUnknownJobs() throws {
        let failed = try XCTUnwrap(NativeTrainyardJobNotice(dict: [
            "kind": "job",
            "jobId": "job_2",
            "label": "Unit tests",
            "outcome": "failed",
            "exitCode": 2,
            "durationMs": 3_900_000,
            "logTail": "FAIL test_login",
        ]))
        XCTAssertEqual(failed.badgeLabel, "Failed · exit 2")
        XCTAssertEqual(failed.durationText, "1h 5m")
        XCTAssertTrue(failed.defaultLogExpanded)

        let stopped = try XCTUnwrap(NativeTrainyardJobNotice(dict: [
            "kind": "job",
            "jobId": "job_3",
            "label": "Full suite",
            "outcome": "stopped",
            "exitCode": 130,
            "stoppedBy": "Peter's iPhone",
        ]))
        XCTAssertEqual(stopped.badgeLabel, "Stopped")
        XCTAssertEqual(stopped.calloutText, "Stopped by Peter's iPhone")
        XCTAssertFalse(stopped.defaultLogExpanded)

        let unknown = try XCTUnwrap(NativeTrainyardJobNotice(dict: [
            "kind": "job",
            "jobId": "job_4",
            "label": "Build",
            "outcome": "unknown",
            "error": "lost Mac mini during the job",
        ]))
        XCTAssertEqual(unknown.badgeLabel, "Ended")
        XCTAssertEqual(unknown.calloutText, "lost Mac mini during the job")
        XCTAssertTrue(unknown.defaultLogExpanded)

        XCTAssertNil(NativeTrainyardJobNotice(dict: ["kind": "train", "jobId": "job_1", "label": "x", "outcome": "succeeded"]))
        XCTAssertNil(NativeTrainyardJobNotice(dict: ["kind": "job", "jobId": "", "label": "x", "outcome": "succeeded"]))
    }

    #if os(macOS)
    func testSucceededCardStaysCompactAndFailedCardExpandsAtPhoneWidth() {
        let longLog = (1...12).map { "line \($0): build output detail" }.joined(separator: "\n")
        let succeeded = NativeTrainyardJobNotice(
            jobId: "job_7410",
            label: "Sim builds: Dev + Store Release (4 freelance & beta gates)",
            outcome: .succeeded,
            exitCode: 0,
            durationMs: 477_000,
            logFile: "/Users/petermaude/.ripul/trains/jobs/job_7410.log",
            logTail: longLog,
            logTruncated: true,
            machineId: "machine-STUDIO"
        )
        let failed = NativeTrainyardJobNotice(
            jobId: "job_7411",
            label: "Unit tests",
            outcome: .failed,
            exitCode: 1,
            durationMs: 12_000,
            logFile: "/Users/petermaude/.ripul/trains/jobs/job_7411.log",
            logTail: longLog,
            logTruncated: false,
            machineId: "machine-STUDIO"
        )

        func measure(_ job: NativeTrainyardJobNotice) -> CGSize {
            let view = NativeTrainyardJobNoticeCard(job: job, isHighlighted: false, onToggleToolbar: { _ in })
                .frame(width: 350)
                .fixedSize(horizontal: false, vertical: true)
            let host = NSHostingView(rootView: view)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 350, height: 800),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = host
            defer { window.contentView = nil }
            for _ in 0..<8 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            return host.fittingSize
        }

        let succeededSize = measure(succeeded)
        let failedSize = measure(failed)
        XCTAssertLessThanOrEqual(succeededSize.width, 350.5)
        XCTAssertGreaterThan(succeededSize.height, 90)
        XCTAssertLessThan(succeededSize.height, 220, "Succeeded card with collapsed log must stay compact")
        XCTAssertGreaterThan(failedSize.height, succeededSize.height + 60, "Failed card defaults its log output expanded")
    }
    #endif
}
