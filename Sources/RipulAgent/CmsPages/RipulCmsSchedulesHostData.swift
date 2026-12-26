import Foundation
import RipulCmsCore

/// Constants and value types shared between Ripul's CMS-backed Schedules views
/// (`schedules` and `schedule_detail` pages on `ripul-app`) and unit tests.
public enum RipulCmsSchedules {
    /// Finished schedules shown before tapping "Show All N".
    public static let finishedShownDefault = 10

    /// Lines of `schedule.brief` shown before folding behind "Show All".
    public static let messagePreviewLines = 6

    /// Standard quiet-run auto-cleanup choices offered in the detail picker.
    public static let standardCleanupOptions: [(tag: String, label: String)] = [
        ("keep:0", "Keep all"),
        ("archive:0", "Archive immediately"),
        ("archive:24", "Archive after 24h"),
        ("delete:0", "Delete immediately"),
        ("delete:24", "Delete after 24h"),
        ("delete:168", "Delete after 7d"),
    ]

    public struct SpecialistOption: Equatable, Sendable {
        public var id: String
        public var name: String
        public var paused: Bool

        public init(id: String, name: String, paused: Bool) {
            self.id = id
            self.name = name
            self.paused = paused
        }

        public var displayLabel: String {
            name + (paused ? " (paused)" : "")
        }
    }

    public static func folder(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return "its folder" }
        return (cwd as NSString).lastPathComponent
    }

    public static func formatTime(_ date: Date, calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInTomorrow(date) { return "tomorrow \(time)" }
        if calendar.isDateInYesterday(date) { return "yesterday \(time)" }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }

    public static func chatTitle(
        for schedule: AgentBridge.ChatSchedule,
        sessionTitle: (String) -> String?
    ) -> String {
        sessionTitle(schedule.targetChatId) ?? schedule.chatTitle ?? "A chat"
    }

    public static func subject(
        for schedule: AgentBridge.ChatSchedule,
        sessionTitle: (String) -> String?
    ) -> String {
        guard schedule.isFresh else { return chatTitle(for: schedule, sessionTitle: sessionTitle) }
        let model = schedule.model.flatMap { ModelIdentity.resolve(modelId: $0)?.label } ?? schedule.model ?? "an agent"
        return "New \(model) agent in \(folder(schedule.cwd))"
    }

    public static func macName(
        for schedule: AgentBridge.ChatSchedule,
        machines: [RemoteMachine]
    ) -> String? {
        guard machines.count > 1 else { return nil }
        return machines.first { $0.machineId == schedule.targetMachineId }?.displayName
    }

    public static func runChat(
        for run: AgentBridge.ScheduleRun,
        of schedule: AgentBridge.ChatSchedule
    ) -> String? {
        run.chatId ?? (schedule.targetChatId.isEmpty ? nil : schedule.targetChatId)
    }

    public static func cleanupChoiceTag(for schedule: AgentBridge.ChatSchedule) -> String {
        let action = schedule.resolvedCleanupAction
        return action == "keep" ? "keep:0" : "\(action):\(schedule.resolvedRetainHours)"
    }

    public static func cleanupPickerLabel(for schedule: AgentBridge.ChatSchedule) -> String {
        let tag = cleanupChoiceTag(for: schedule)
        return standardCleanupOptions.first { $0.tag == tag }?.label ?? schedule.cleanupLabel
    }

    public static func isLongMessage(_ text: String) -> Bool {
        text.count > 320 || text.filter { $0 == "\n" }.count >= messagePreviewLines
    }
}

/// Pure host-data builder for the `ripul-app` CMS `schedules` list page.
public enum RipulCmsSchedulesHostDataBuilder {
    public struct Inputs {
        public var schedules: [AgentBridge.ChatSchedule]
        public var loaded: Bool
        public var failed: Bool
        public var actionError: String?
        public var showAllFinished: Bool
        public var machines: [RemoteMachine]
        public var sessionTitle: (String) -> String?
        public var calendar: Calendar

        public init(
            schedules: [AgentBridge.ChatSchedule],
            loaded: Bool,
            failed: Bool,
            actionError: String? = nil,
            showAllFinished: Bool = false,
            machines: [RemoteMachine] = [],
            sessionTitle: @escaping (String) -> String? = { _ in nil },
            calendar: Calendar = .current
        ) {
            self.schedules = schedules
            self.loaded = loaded
            self.failed = failed
            self.actionError = actionError
            self.showAllFinished = showAllFinished
            self.machines = machines
            self.sessionTitle = sessionTitle
            self.calendar = calendar
        }
    }

    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        let comingUp = input.schedules
            .filter(\.isLive)
            .sorted { ($0.nextRunAt ?? .distantFuture) < ($1.nextRunAt ?? .distantFuture) }
        let paused = input.schedules
            .filter { !$0.isLive && !$0.isFinished }
        let finished = input.schedules
            .filter(\.isFinished)
            .sorted { ($0.lastRunAt ?? $0.createdAt ?? .distantPast) > ($1.lastRunAt ?? $1.createdAt ?? .distantPast) }
        let shownFinished = input.showAllFinished
            ? finished
            : Array(finished.prefix(RipulCmsSchedules.finishedShownDefault))

        let hasError = !(input.actionError ?? "").isEmpty
        let hasContent = input.loaded && !input.failed && !input.schedules.isEmpty
        let hasMoreFinished = shownFinished.count < finished.count

        let stateRow: [String: CmsJSON] = [
            "loaded": .string(input.loaded ? "true" : "false"),
            "loading": .string(!input.loaded ? "true" : "false"),
            "failed": .string((input.loaded && input.failed) ? "true" : "false"),
            "isEmpty": .string((input.loaded && !input.failed && input.schedules.isEmpty) ? "true" : "false"),
            "hasContent": .string(hasContent ? "true" : "false"),
            "hasError": .string(hasError ? "true" : "false"),
            "actionError": .string(input.actionError ?? ""),
            "hasComingUp": .string((hasContent && !comingUp.isEmpty) ? "true" : "false"),
            "hasPaused": .string((hasContent && !paused.isEmpty) ? "true" : "false"),
            "hasFinished": .string((hasContent && !finished.isEmpty) ? "true" : "false"),
            "hasMoreFinished": .string(hasMoreFinished ? "true" : "false"),
            "finishedCount": .string("\(finished.count)"),
            "finishedLoading": .string("false"),
        ]

        return [
            "host:schedules_state": [stateRow],
            "host:schedules_coming_up": comingUp.map { scheduleRow($0, input: input) },
            "host:schedules_paused": paused.map { scheduleRow($0, input: input) },
            "host:schedules_finished": shownFinished.map { scheduleRow($0, input: input) },
        ]
    }

    private static func scheduleRow(
        _ schedule: AgentBridge.ChatSchedule,
        input: Inputs
    ) -> [String: CmsJSON] {
        let symbol: String
        let material: String
        if schedule.endedReason == "failures" {
            symbol = "exclamationmark.triangle"
            material = "warning"
        } else if schedule.isFinished {
            symbol = "checkmark.circle"
            material = "check_circle"
        } else if schedule.paused {
            symbol = "pause.circle"
            material = "pause_circle"
        } else {
            symbol = "clock"
            material = "schedule"
        }

        let iconColor: String
        if schedule.endedReason == "failures" {
            iconColor = "warning"
        } else if schedule.isLive {
            iconColor = "blue"
        } else {
            iconColor = "mutedText"
        }

        let subject = RipulCmsSchedules.subject(for: schedule, sessionTitle: input.sessionTitle)
        let mac = RipulCmsSchedules.macName(for: schedule, machines: input.machines)
        let subtitle = [subject, mac].compactMap { $0 }.joined(separator: " · ")

        var parts = [schedule.when]
        if schedule.isOnEvent {
            if !schedule.isLive {
                parts.append(schedule.stateLabel.lowercased())
            } else if let last = schedule.lastRunAt {
                parts.append("last \(RipulCmsSchedules.formatTime(last, calendar: input.calendar))")
            }
        } else if schedule.isLive, let next = schedule.nextRunAt {
            parts.append("next \(RipulCmsSchedules.formatTime(next, calendar: input.calendar))")
        } else if schedule.isFinished, let last = schedule.lastRunAt {
            parts.append("due \(RipulCmsSchedules.formatTime(last, calendar: input.calendar))")
            parts.append(schedule.stateLabel.lowercased())
        } else {
            parts.append(schedule.stateLabel.lowercased())
        }
        parts.append(schedule.author == "agent" ? "set by an agent" : "set by you")
        let timing = parts.joined(separator: " · ")

        let canPause = !schedule.isFinished && !schedule.paused
        let canResume = !schedule.isFinished && schedule.paused

        return [
            "id": .string(schedule.id),
            "name": .string(schedule.name),
            "subtitle": .string(subtitle),
            "timing": .string(timing),
            "icon": .string(symbol),
            "material": .string(material),
            "iconColor": .string(iconColor),
            "canPause": .string(canPause ? "true" : "false"),
            "canResume": .string(canResume ? "true" : "false"),
        ]
    }
}

/// Pure host-data builder for the `ripul-app` CMS `schedule_detail` pushed page.
public enum RipulCmsScheduleDetailHostDataBuilder {
    public struct Inputs {
        public var schedule: AgentBridge.ChatSchedule?
        public var runs: [AgentBridge.ScheduleRun]
        public var runsLoaded: Bool
        public var specialists: [RipulCmsSchedules.SpecialistOption]
        public var machines: [RemoteMachine]
        public var sessionTitle: (String) -> String?
        public var error: String?
        public var cleanupNotice: String?
        public var busy: Bool
        public var messageExpanded: Bool
        public var calendar: Calendar

        public init(
            schedule: AgentBridge.ChatSchedule?,
            runs: [AgentBridge.ScheduleRun] = [],
            runsLoaded: Bool = false,
            specialists: [RipulCmsSchedules.SpecialistOption] = [],
            machines: [RemoteMachine] = [],
            sessionTitle: @escaping (String) -> String? = { _ in nil },
            error: String? = nil,
            cleanupNotice: String? = nil,
            busy: Bool = false,
            messageExpanded: Bool = false,
            calendar: Calendar = .current
        ) {
            self.schedule = schedule
            self.runs = runs
            self.runsLoaded = runsLoaded
            self.specialists = specialists
            self.machines = machines
            self.sessionTitle = sessionTitle
            self.error = error
            self.cleanupNotice = cleanupNotice
            self.busy = busy
            self.messageExpanded = messageExpanded
            self.calendar = calendar
        }
    }

    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        guard let schedule = input.schedule else {
            return [
                "host:schedule_detail_state": [[
                    "hasSchedule": .string("false"),
                    "isGone": .string("true"),
                ]],
                "host:schedule_detail_specialists": [],
                "host:schedule_detail_cleanup_options": [],
                "host:schedule_detail_runs": [],
            ]
        }

        let status = Self.statusLine(for: schedule, runs: input.runs, calendar: input.calendar)
        let isLong = RipulCmsSchedules.isLongMessage(schedule.brief)
        let messageFolded = isLong && !input.messageExpanded

        let modelLabel = schedule.model.map { ModelIdentity.resolve(modelId: $0)?.label ?? $0 } ?? ""
        let effortLabel = schedule.effort?.capitalized ?? ""
        let hasSpecialistPicker = schedule.isFresh && !input.specialists.isEmpty
        let hasSpecialistStatic = schedule.isFresh && input.specialists.isEmpty && !(schedule.specialistName ?? "").isEmpty
        let specialistLabel: String = {
            if let sid = schedule.specialistId, !sid.isEmpty {
                if let matched = input.specialists.first(where: { $0.id == sid }) {
                    return matched.displayLabel
                }
                if let name = schedule.specialistName, !name.isEmpty { return name }
            }
            return "None"
        }()

        let mac = RipulCmsSchedules.macName(for: schedule, machines: input.machines) ?? ""
        let made = schedule.createdAt.map { RipulCmsSchedules.formatTime($0, calendar: input.calendar) } ?? ""
        let ends = (schedule.endedReason == nil ? schedule.expiresAt.map { RipulCmsSchedules.formatTime($0, calendar: input.calendar) } : nil) ?? ""

        let targetFooter: String = {
            guard schedule.isFresh, let cwd = schedule.cwd, !cwd.isEmpty else { return "" }
            return "Each run is a new chat in \(cwd), which ends by saying whether it found anything."
        }()

        let runNowFooter: String = {
            if schedule.when.hasPrefix("Once") && !schedule.isFinished {
                return "Run Now runs it now instead of at its time."
            }
            if schedule.isFresh {
                return "Run Now starts one more run now, in a new chat; its times stay as they are."
            }
            return "Run Now sends it once more now; its times stay as they are."
        }()

        let cleanupTag = RipulCmsSchedules.cleanupChoiceTag(for: schedule)
        let cleanupPickerLabel = RipulCmsSchedules.cleanupPickerLabel(for: schedule)
        let canCleanupNow = schedule.resolvedCleanupAction != "keep"
        let isDeleteCleanup = schedule.resolvedCleanupAction == "delete"

        let stateRow: [String: CmsJSON] = [
            "hasSchedule": .string("true"),
            "isGone": .string("false"),
            "id": .string(schedule.id),
            "name": .string(schedule.name),
            "status": .string(status),
            "when": .string(schedule.when),
            "hasError": .string(!(input.error ?? "").isEmpty ? "true" : "false"),
            "error": .string(input.error ?? ""),
            "hasCleanupNotice": .string(!(input.cleanupNotice ?? "").isEmpty ? "true" : "false"),
            "cleanupNotice": .string(input.cleanupNotice ?? ""),
            "brief": .string(schedule.brief),
            "briefLong": .string(isLong ? "true" : "false"),
            "messageExpanded": .string(input.messageExpanded ? "true" : "false"),
            "messageFolded": .string(messageFolded ? "true" : "false"),
            "messageToggleLabel": .string(input.messageExpanded ? "Show Less" : "Show All"),
            "isFresh": .string(schedule.isFresh ? "true" : "false"),
            "isWake": .string(schedule.isFresh ? "false" : "true"),
            "targetHeading": .string(schedule.isFresh ? "Starts a new agent each run" : "Wakes"),
            "targetFooter": .string(targetFooter),
            "folder": .string(RipulCmsSchedules.folder(schedule.cwd)),
            "hasModel": .string(!modelLabel.isEmpty ? "true" : "false"),
            "model": .string(modelLabel),
            "hasEffort": .string(!effortLabel.isEmpty ? "true" : "false"),
            "effort": .string(effortLabel),
            "hasSpecialistPicker": .string(hasSpecialistPicker ? "true" : "false"),
            "hasSpecialistStatic": .string(hasSpecialistStatic ? "true" : "false"),
            "specialistLabel": .string(specialistLabel),
            "specialistStatic": .string(schedule.specialistName ?? ""),
            "chatLabel": .string(RipulCmsSchedules.chatTitle(for: schedule, sessionTitle: input.sessionTitle)),
            "targetChatId": .string(schedule.targetChatId),
            "hasMac": .string(!mac.isEmpty ? "true" : "false"),
            "mac": .string(mac),
            "setBy": .string(schedule.author == "agent" ? "An agent" : "You"),
            "hasMade": .string(!made.isEmpty ? "true" : "false"),
            "made": .string(made),
            "hasEnds": .string(!ends.isEmpty ? "true" : "false"),
            "ends": .string(ends),
            "placement": .string(schedule.resolvedPlacement),
            "placementLabel": .string(schedule.placementLabel),
            "cleanupTag": .string(cleanupTag),
            "cleanupPickerLabel": .string(cleanupPickerLabel),
            "canCleanupNow": .string(canCleanupNow ? "true" : "false"),
            "cleanupNowLabel": .string(isDeleteCleanup ? "Delete Quiet Runs Now" : "Archive Quiet Runs Now"),
            "cleanupNowIcon": .string(isDeleteCleanup ? "trash.slash" : "archivebox"),
            "cleanupNowMaterial": .string(isDeleteCleanup ? "delete_sweep" : "archive"),
            "hasLastNote": .string(!(schedule.lastNote ?? "").isEmpty ? "true" : "false"),
            "lastNote": .string(schedule.lastNote ?? ""),
            "runsLoading": .string(!input.runsLoaded ? "true" : "false"),
            "runsEmpty": .string((input.runsLoaded && input.runs.isEmpty) ? "true" : "false"),
            "hasRuns": .string((input.runsLoaded && !input.runs.isEmpty) ? "true" : "false"),
            "canPause": .string((!schedule.isFinished && !schedule.paused) ? "true" : "false"),
            "canResume": .string((!schedule.isFinished && schedule.paused) ? "true" : "false"),
            "busy": .string(input.busy ? "true" : "false"),
            "busyOpacity": .number(input.busy ? 0.45 : 1.0),
            "runNowFooter": .string(runNowFooter),
        ]

        // Specialist picker rows ("None" + account specialists)
        var specialistRows: [[String: CmsJSON]] = []
        if hasSpecialistPicker {
            let currentSpecId = schedule.specialistId ?? ""
            specialistRows.append([
                "id": .string(""),
                "label": .string("None"),
                "selected": .string(currentSpecId.isEmpty ? "true" : "false"),
            ])
            for spec in input.specialists {
                specialistRows.append([
                    "id": .string(spec.id),
                    "label": .string(spec.displayLabel),
                    "selected": .string(currentSpecId == spec.id ? "true" : "false"),
                ])
            }
        }

        // Cleanup picker rows (6 standard choices + optional custom current choice)
        var cleanupRows: [[String: CmsJSON]] = RipulCmsSchedules.standardCleanupOptions.map { opt in
            [
                "id": .string(opt.tag),
                "tag": .string(opt.tag),
                "label": .string(opt.label),
                "selected": .string(cleanupTag == opt.tag ? "true" : "false"),
            ]
        }
        if !RipulCmsSchedules.standardCleanupOptions.contains(where: { $0.tag == cleanupTag }) {
            cleanupRows.append([
                "id": .string(cleanupTag),
                "tag": .string(cleanupTag),
                "label": .string(schedule.cleanupLabel),
                "selected": .string("true"),
            ])
        }

        // Runs list rows
        let runRows: [[String: CmsJSON]] = input.runs.map { run in
            let chatId = RipulCmsSchedules.runChat(for: run, of: schedule) ?? ""
            let canOpen = run.canOpenChat && !chatId.isEmpty
            let badgeLabel: String
            let badgeColor: String
            if run.cleanedUpAction == "delete" {
                badgeLabel = "Deleted"
                badgeColor = "mutedText"
            } else if run.cleanedUpAction == "archive" {
                badgeLabel = "Archived"
                badgeColor = "mutedText"
            } else if run.humanReplied {
                badgeLabel = "Kept"
                badgeColor = "blue"
            } else {
                badgeLabel = ""
                badgeColor = "mutedText"
            }
            let summary = run.summary ?? ""
            let detail = (summary.isEmpty && (run.isTrouble || run.state == "skipped")) ? (run.detail ?? "") : ""
            return [
                "id": .string(run.id),
                "numberLabel": .string(run.number.map { "#\($0)" } ?? ""),
                "hasNumber": .string(run.number != nil ? "true" : "false"),
                "time": .string(RipulCmsSchedules.formatTime(run.startedAt ?? run.plannedAt, calendar: input.calendar)),
                "stateLabel": .string(run.stateLabel),
                "stateColor": .string(run.isTrouble ? "warning" : "mutedText"),
                "badgeLabel": .string(badgeLabel),
                "badgeColor": .string(badgeColor),
                "hasBadge": .string(!badgeLabel.isEmpty ? "true" : "false"),
                "eventTitle": .string(run.eventTitle ?? ""),
                "hasEventTitle": .string(!(run.eventTitle ?? "").isEmpty ? "true" : "false"),
                "summary": .string(summary),
                "hasSummary": .string(!summary.isEmpty ? "true" : "false"),
                "detail": .string(detail),
                "hasDetail": .string(!detail.isEmpty ? "true" : "false"),
                "canOpenChat": .string(canOpen ? "true" : "false"),
                "chatId": .string(chatId),
            ]
        }

        return [
            "host:schedule_detail_state": [stateRow],
            "host:schedule_detail_specialists": specialistRows,
            "host:schedule_detail_cleanup_options": cleanupRows,
            "host:schedule_detail_runs": runRows,
        ]
    }

    private static func statusLine(
        for schedule: AgentBridge.ChatSchedule,
        runs: [AgentBridge.ScheduleRun],
        calendar: Calendar
    ) -> String {
        if schedule.isOnEvent && schedule.isLive {
            if let ran = runs.first(where: { $0.state != "skipped" })?.startedAt {
                return "Waiting for the next one · last ran \(RipulCmsSchedules.formatTime(ran, calendar: calendar))"
            }
            return "Waiting for its event"
        }
        if schedule.isLive, let next = schedule.nextRunAt {
            return "Next \(RipulCmsSchedules.formatTime(next, calendar: calendar))"
        }
        if schedule.isFinished {
            if let ran = runs.first?.startedAt {
                return "\(schedule.stateLabel), ran \(RipulCmsSchedules.formatTime(ran, calendar: calendar))"
            }
            if let due = schedule.lastRunAt {
                return "\(schedule.stateLabel), due \(RipulCmsSchedules.formatTime(due, calendar: calendar))"
            }
        }
        return schedule.stateLabel
    }
}
