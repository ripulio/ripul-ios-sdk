import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

final class RipulCmsSchedulesHostDataTests: XCTestCase {
    private func makeSchedule(
        id: String,
        name: String,
        brief: String = "Check builds",
        author: String = "person",
        paused: Bool = false,
        endedReason: String? = nil,
        nextAlarmMs: Double? = nil,
        lastPlannedMs: Double? = nil,
        createdAtMs: Double? = 1_700_000_000_000,
        expiresAtMs: Double? = nil,
        fresh: Bool = false,
        cwd: String? = nil,
        model: String? = nil,
        effort: String? = nil,
        specialistId: String? = nil,
        specialistName: String? = nil,
        placement: String? = nil,
        cleanupAction: String? = nil,
        retainHours: Int? = nil,
        lastNote: String? = nil,
        chatId: String = "cli_1",
        machineId: String = "m1",
        chatTitle: String? = "Deploy chat",
        rule: [String: Any] = ["kind": "every", "minutes": 60]
    ) -> AgentBridge.ChatSchedule {
        var target: [String: Any] = [
            "kind": fresh ? "fresh" : "wake",
            "chatId": fresh ? "" : chatId,
            "machineId": machineId,
        ]
        if let cwd { target["cwd"] = cwd }
        if let model { target["model"] = model }
        if let effort { target["effort"] = effort }
        if let specialistId { target["specialistId"] = specialistId }
        if let specialistName { target["specialistName"] = specialistName }
        if let placement { target["placement"] = placement }
        if let cleanupAction {
            var cleanup: [String: Any] = ["action": cleanupAction]
            if let retainHours { cleanup["retainHours"] = retainHours }
            target["cleanup"] = cleanup
        }
        var raw: [String: Any] = [
            "id": id,
            "name": name,
            "brief": brief,
            "author": author,
            "paused": paused,
            "target": target,
            "timing": ["rule": rule],
        ]
        if let endedReason { raw["endedReason"] = endedReason }
        if let nextAlarmMs { raw["nextAlarmAt"] = nextAlarmMs }
        if let lastPlannedMs { raw["lastPlannedAt"] = lastPlannedMs }
        if let createdAtMs { raw["createdAt"] = createdAtMs }
        if let expiresAtMs { raw["expiresAt"] = expiresAtMs }
        if let lastNote { raw["lastNote"] = ["text": lastNote] }
        if let chatTitle { raw["chatTitle"] = chatTitle }
        return AgentBridge.ChatSchedule(raw)!
    }

    private func makeRun(
        id: String,
        number: Int? = 1,
        chatId: String? = "cli_run_1",
        plannedMs: Double = 1_700_000_000_000,
        startedMs: Double? = 1_700_000_060_000,
        state: String = "done",
        outcome: String? = "quiet",
        summary: String? = nil,
        detail: String? = nil,
        eventTitle: String? = nil,
        humanReplied: Bool = false,
        cleanedUpAction: String? = nil
    ) -> AgentBridge.ScheduleRun {
        var raw: [String: Any] = [
            "id": id,
            "plannedAt": plannedMs,
            "state": state,
            "humanReplied": humanReplied,
        ]
        if let number { raw["number"] = number }
        if let chatId { raw["chatId"] = chatId }
        if let startedMs { raw["startedAt"] = startedMs }
        if let outcome { raw["outcome"] = outcome }
        if let summary { raw["summary"] = summary }
        if let detail { raw["detail"] = detail }
        if let eventTitle { raw["event"] = ["title": eventTitle] }
        if let cleanedUpAction { raw["cleanedUp"] = ["action": cleanedUpAction, "at": plannedMs + 120_000] }
        return AgentBridge.ScheduleRun(raw)!
    }

    func testSchedulesListGroupsSortsAndCapsFinishedAtTen() {
        let liveLater = makeSchedule(id: "live2", name: "Later", nextAlarmMs: 2_000_000_000_000)
        let liveSoon = makeSchedule(id: "live1", name: "Sooner", nextAlarmMs: 1_900_000_000_000, fresh: true, cwd: "/Users/dev/ripul", model: "claude-opus")
        let pausedFailure = makeSchedule(id: "p1", name: "Broken", paused: true, endedReason: "failures")
        let finished = (1...12).map { i in
            makeSchedule(id: "fin\(i)", name: "Done \(i)", endedReason: "done", lastPlannedMs: Double(1_700_000_000_000 + i * 60_000))
        }

        let datasets = RipulCmsSchedulesHostDataBuilder.build(.init(
            schedules: [liveLater, pausedFailure, liveSoon] + finished,
            loaded: true,
            failed: false,
            showAllFinished: false
        ))

        let state = datasets["host:schedules_state"]?.first
        XCTAssertEqual(state?["hasContent"]?.stringValue, "true")
        XCTAssertEqual(state?["hasComingUp"]?.stringValue, "true")
        XCTAssertEqual(state?["hasPaused"]?.stringValue, "true")
        XCTAssertEqual(state?["hasFinished"]?.stringValue, "true")
        XCTAssertEqual(state?["hasMoreFinished"]?.stringValue, "true")
        XCTAssertEqual(state?["finishedCount"]?.stringValue, "12")

        let comingUp = datasets["host:schedules_coming_up"] ?? []
        XCTAssertEqual(comingUp.map { $0["id"]?.stringValue }, ["live1", "live2"])
        XCTAssertEqual(comingUp[0]["icon"]?.stringValue, "clock")
        XCTAssertEqual(comingUp[0]["iconColor"]?.stringValue, "blue")
        XCTAssertEqual(comingUp[0]["canPause"]?.stringValue, "true")
        XCTAssertTrue(comingUp[0]["subtitle"]?.stringValue?.contains("in ripul") == true)

        let paused = datasets["host:schedules_paused"] ?? []
        XCTAssertEqual(paused.map { $0["id"]?.stringValue }, ["p1"])
        XCTAssertEqual(paused[0]["icon"]?.stringValue, "exclamationmark.triangle")
        XCTAssertEqual(paused[0]["iconColor"]?.stringValue, "warning")
        XCTAssertEqual(paused[0]["canResume"]?.stringValue, "true")

        let finishedRows = datasets["host:schedules_finished"] ?? []
        XCTAssertEqual(finishedRows.count, 10)
        XCTAssertEqual(finishedRows.first?["id"]?.stringValue, "fin12")
        XCTAssertEqual(finishedRows.first?["canPause"]?.stringValue, "false")
        XCTAssertEqual(finishedRows.first?["canResume"]?.stringValue, "false")

        let expanded = RipulCmsSchedulesHostDataBuilder.build(.init(
            schedules: [liveLater, pausedFailure, liveSoon] + finished,
            loaded: true,
            failed: false,
            showAllFinished: true
        ))
        XCTAssertEqual(expanded["host:schedules_finished"]?.count, 12)
        XCTAssertEqual(expanded["host:schedules_state"]?.first?["hasMoreFinished"]?.stringValue, "false")
    }

    func testScheduleDetailFreshPickersCustomCleanupAndRuns() {
        let longBrief = String(repeating: "Line\n", count: 7)
        let schedule = makeSchedule(
            id: "sch_fresh",
            name: "Nightly audit",
            brief: longBrief,
            author: "agent",
            fresh: true,
            cwd: "/Users/dev/ripul",
            model: "claude-opus",
            effort: "high",
            specialistId: "spc_2",
            specialistName: "Release",
            placement: "schedules",
            cleanupAction: "archive",
            retainHours: 48,
            lastNote: "Checked through commit abc123",
            rule: ["kind": "cron", "expression": "0 9 * * *"]
        )
        let runs = [
            makeRun(id: "r2", number: 2, chatId: "cli_r2", state: "done", outcome: "found", summary: "Found 1 issue", humanReplied: true),
            makeRun(id: "r1", number: 1, chatId: "cli_r1", state: "done", outcome: "quiet", cleanedUpAction: "delete"),
        ]
        let specialists: [RipulCmsSchedules.SpecialistOption] = [
            .init(id: "spc_1", name: "QA", paused: false),
            .init(id: "spc_2", name: "Release", paused: true),
        ]

        let datasets = RipulCmsScheduleDetailHostDataBuilder.build(.init(
            schedule: schedule,
            runs: runs,
            runsLoaded: true,
            specialists: specialists,
            busy: false,
            messageExpanded: false
        ))

        let state = datasets["host:schedule_detail_state"]?.first
        XCTAssertEqual(state?["hasSchedule"]?.stringValue, "true")
        XCTAssertEqual(state?["isFresh"]?.stringValue, "true")
        XCTAssertEqual(state?["briefLong"]?.stringValue, "true")
        XCTAssertEqual(state?["messageFolded"]?.stringValue, "true")
        XCTAssertEqual(state?["messageToggleLabel"]?.stringValue, "Show All")
        XCTAssertEqual(state?["folder"]?.stringValue, "ripul")
        XCTAssertEqual(state?["effort"]?.stringValue, "High")
        XCTAssertEqual(state?["hasSpecialistPicker"]?.stringValue, "true")
        XCTAssertEqual(state?["specialistLabel"]?.stringValue, "Release (paused)")
        XCTAssertEqual(state?["placement"]?.stringValue, "schedules")
        XCTAssertEqual(state?["placementLabel"]?.stringValue, "Schedules only")
        XCTAssertEqual(state?["cleanupTag"]?.stringValue, "archive:48")
        XCTAssertEqual(state?["cleanupPickerLabel"]?.stringValue, "Archive quiet after 2 days")
        XCTAssertEqual(state?["canCleanupNow"]?.stringValue, "true")
        XCTAssertEqual(state?["cleanupNowLabel"]?.stringValue, "Archive Quiet Runs Now")
        XCTAssertEqual(state?["hasLastNote"]?.stringValue, "true")
        XCTAssertEqual(state?["setBy"]?.stringValue, "An agent")

        let specRows = datasets["host:schedule_detail_specialists"] ?? []
        XCTAssertEqual(specRows.map { $0["id"]?.stringValue }, ["", "spc_1", "spc_2"])
        XCTAssertEqual(specRows.map { $0["selected"]?.stringValue }, ["false", "false", "true"])

        // 6 standard cleanup options + 1 custom (archive:48)
        let cleanupRows = datasets["host:schedule_detail_cleanup_options"] ?? []
        XCTAssertEqual(cleanupRows.count, 7)
        XCTAssertEqual(cleanupRows.last?["tag"]?.stringValue, "archive:48")
        XCTAssertEqual(cleanupRows.last?["selected"]?.stringValue, "true")

        let runRows = datasets["host:schedule_detail_runs"] ?? []
        XCTAssertEqual(runRows.count, 2)
        XCTAssertEqual(runRows[0]["numberLabel"]?.stringValue, "#2")
        XCTAssertEqual(runRows[0]["badgeLabel"]?.stringValue, "Kept")
        XCTAssertEqual(runRows[0]["badgeColor"]?.stringValue, "blue")
        XCTAssertEqual(runRows[0]["canOpenChat"]?.stringValue, "true")
        XCTAssertEqual(runRows[1]["badgeLabel"]?.stringValue, "Deleted")
        XCTAssertEqual(runRows[1]["canOpenChat"]?.stringValue, "false")
    }
}
