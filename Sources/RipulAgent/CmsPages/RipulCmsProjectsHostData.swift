import Foundation
import RipulCmsCore

/// Shared constants and formatters for the `ripul-app` CMS Projects experience (`projects`,
/// `project_page`, and `project_detail` pages).
public enum RipulCmsProjects {
    /// Where the Projects hub view mode (list, small cards, large cards) is stored per device.
    public static let layoutKey = "projects.layout"

    /// Counts summary line shared by Projects Hub tiles and the Project Page header.
    public static func countsLine(_ project: ProjectSummary) -> String {
        var parts = ["\(project.decisions) decided", "\(project.chats) \(project.chats == 1 ? "chat" : "chats")"]
        if let bugs = project.openBugs, bugs > 0 { parts.append("\(bugs) open \(bugs == 1 ? "bug" : "bugs")") }
        if let open = project.openObservations, open > 0 { parts.append("\(open) open \(open == 1 ? "observation" : "observations")") }
        return parts.joined(separator: " · ")
    }

    public static func coordinatorLine(chatId: String?, listedTitle: String?, serverTitle: String?) -> String {
        guard chatId != nil else { return "" }
        return "Coordinator: \(listedTitle ?? serverTitle ?? "a chat of its own")"
    }

    public static func teamLine(teamName: String?, isMember: Bool, ownerName: String?) -> String {
        guard let team = teamName, !team.isEmpty else { return "" }
        return isMember ? "\(ownerName ?? "Someone")'s · \(team)" : "Shared with \(team)"
    }

    public static func buildTitle(_ record: ProjectRecord) -> String {
        let track = record.detail?["track"] ?? ""
        let what: String = switch track {
        case "web": "Web deploy"
        case "ios": "iPhone build"
        case "ios-sim": "Simulator build"
        case "catalyst": "Mac app build"
        case "mac-host": "Ripul Host build"
        case "mac-canary": "Ripul Host canary"
        case "testflight": "TestFlight upload"
        case "": "Build"
        default: "\(track) train"
        }
        guard let outcome = record.detail?["outcome"] else { return what }
        return "\(what) \(outcome)"
    }

    public static func relativeAge(_ date: Date, now: Date = Date()) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h" }
        let days = hours / 24
        return days == 1 ? "yesterday" : "\(days)d"
    }

    public static func recordLine(_ record: ProjectRecord, chatTitle: (String) -> String?, now: Date = Date()) -> String {
        var parts = [record.chatId == "person" ? "Added by hand" : chatTitle(record.chatId) ?? "A chat"]
        if let commit = record.detail?["commit"] { parts.append(String(commit.prefix(9))) }
        if let at = parseISO8601(record.at) { parts.append(relativeAge(at, now: now)) }
        return parts.joined(separator: " · ")
    }

    public static func milestoneLine(_ milestone: ProjectMilestone, chatTitle: (String) -> String?, now: Date = Date()) -> String {
        let chat = chatTitle(milestone.chatId) ?? "A chat"
        guard let at = parseISO8601(milestone.at) else { return chat }
        return "\(chat) · \(relativeAge(at, now: now))"
    }

    private static let isoWithFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let isoPlain = ISO8601DateFormatter()

    public static func parseISO8601(_ raw: String) -> Date? {
        isoWithFrac.date(from: raw) ?? isoPlain.date(from: raw)
    }
}

// MARK: - Projects Hub (`projects` page)

/// Pure host-data adapter translating `[ProjectSummary]` + layout mode + drop toasts
/// into generic `host:*` datasets consumed by the `ripul-app` CMS `projects` page.
public enum RipulCmsProjectsHubHostDataBuilder {
    public struct DropNote: Equatable, Sendable {
        public let text: String
        public let failed: Bool
        public init(text: String, failed: Bool) {
            self.text = text
            self.failed = failed
        }
    }

    public struct Inputs {
        public var projects: [ProjectSummary]
        public var layoutMode: String
        public var isWide: Bool
        public var loading: Bool
        public var failed: Bool
        public var dropNotes: [String: DropNote]
        public var listedTitle: (String) -> String?

        public init(
            projects: [ProjectSummary],
            layoutMode: String,
            isWide: Bool,
            loading: Bool,
            failed: Bool,
            dropNotes: [String: DropNote] = [:],
            listedTitle: @escaping (String) -> String? = { _ in nil }
        ) {
            self.projects = projects
            self.layoutMode = layoutMode
            self.isWide = isWide
            self.loading = loading
            self.failed = failed
            self.dropNotes = dropNotes
            self.listedTitle = listedTitle
        }
    }

    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        let isEmpty = input.projects.isEmpty && !input.loading && !input.failed
        let mode = (input.layoutMode == "list" || input.layoutMode == "large") ? input.layoutMode : "grid"
        let pictureAspect: Double = input.isWide ? 1.6 : (390.0 / 448.0)
        let smallMinWidth: Double = input.isWide ? 220 : 150
        let largeMinWidth: Double = input.isWide ? 420 : 300

        let stateRow: [String: CmsJSON] = [
            "loading": .string(input.loading && input.projects.isEmpty && !input.failed ? "true" : "false"),
            "failed": .string(input.failed ? "true" : "false"),
            "isEmpty": .string(isEmpty ? "true" : "false"),
            "hasProjects": .string(input.projects.isEmpty ? "false" : "true"),
            "layoutMode": .string(mode),
            "isList": .string(mode == "list" && !input.projects.isEmpty ? "true" : "false"),
            "isGrid": .string(mode == "grid" && !input.projects.isEmpty ? "true" : "false"),
            "isLarge": .string(mode == "large" && !input.projects.isEmpty ? "true" : "false"),
            "isWide": .string(input.isWide ? "true" : "false"),
            "smallMinWidth": .number(smallMinWidth),
            "largeMinWidth": .number(largeMinWidth),
            "pictureAspect": .number(pictureAspect),
        ]

        let rows: [[String: CmsJSON]] = input.projects.map { project in
            let hasArtefactPicture = project.icon == nil && project.picture?.drawable == true
            let note = input.dropNotes[project.id]
            return [
                "id": .string(project.id),
                "name": .string(project.name),
                "goal": .string(project.goal ?? ""),
                "coordinatorLine": .string(RipulCmsProjects.coordinatorLine(
                    chatId: project.coordinatorChatId,
                    listedTitle: project.coordinatorChatId.flatMap(input.listedTitle),
                    serverTitle: project.coordinatorTitle
                )),
                "teamLine": .string(RipulCmsProjects.teamLine(
                    teamName: project.teamName,
                    isMember: project.isMember,
                    ownerName: project.ownerName
                )),
                "countsLine": .string(RipulCmsProjects.countsLine(project)),
                "hasArtefactPicture": .string(hasArtefactPicture ? "true" : "false"),
                "pictureArtefactId": .string(hasArtefactPicture ? (project.picture?.artefactId ?? "") : ""),
                "pictureRevision": .string(hasArtefactPicture ? String(project.picture?.revision ?? 1) : ""),
                "pictureRuntime": .string(hasArtefactPicture ? (project.picture?.runtime ?? "") : ""),
                "icon": .string(project.icon ?? ProjectSymbols.fallback),
                "canEditPicture": .string(project.isMember ? "false" : "true"),
                "canDropChat": .string(project.isMember ? "false" : "true"),
                "pictureAspect": .number(pictureAspect),
                "dropNoteText": .string(note?.text ?? ""),
                "dropNoteIcon": .string(note?.failed == true ? "exclamationmark.triangle" : "checkmark.circle"),
                "dropNoteMaterial": .string(note?.failed == true ? "warning" : "check_circle"),
                "dropNoteColor": .string(note?.failed == true ? "warning" : "success"),
            ]
        }

        return [
            "host:projects_state": [stateRow],
            "host:projects_rows": rows,
        ]
    }
}

// MARK: - Project Page (`project_page` page)

/// Pure host-data adapter translating a project's header + Chats / Artefacts / Progress
/// tab state into generic `host:*` datasets for the `ripul-app` `project_page` CMS page.
public enum RipulCmsProjectPageHostDataBuilder {
    public struct NotListedChat: Equatable, Sendable {
        public let id: String
        public let title: String
        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public struct OutsideStartRow: Equatable, Sendable {
        public let id: String
        public let chatId: String
        public let title: String
        public let subtitle: String
        public init(id: String, chatId: String, title: String, subtitle: String) {
            self.id = id
            self.chatId = chatId
            self.title = title
            self.subtitle = subtitle
        }
    }

    public struct ObservationFallbackRow: Equatable, Sendable {
        public let id: String
        public let severity: String
        public let title: String
        public let facts: String
        public init(id: String, severity: String, title: String, facts: String) {
            self.id = id
            self.severity = severity
            self.title = title
            self.facts = facts
        }
    }

    public struct Inputs {
        public var project: ProjectSummary
        public var isWide: Bool
        public var listedTitle: (String) -> String?
        // Chats tab
        public var definition: ProjectDefinition?
        public var chatsFailed: Bool
        public var startingCoordinator: Bool
        public var coordinatorFailure: String?
        public var takeOutFailure: String?
        public var coordinatorCanOpen: Bool
        public var notListedChats: [NotListedChat]
        public var notSharedCount: Int
        public var outsideStarts: [OutsideStartRow]
        // Artefacts tab
        public var artefacts: [ProjectRecord]?
        public var artefactsTotal: Int
        public var artefactsFailed: Bool
        public var artefactsProblem: String?
        public var artefactsHasHostList: Bool
        // Progress tab
        public var progress: ProjectProgress?
        public var observations: [ObservationFallbackRow]?
        public var progressFailed: Bool
        public var allMilestones: Bool
        public var allObservations: Bool
        public var allBuilds: Bool
        public var canOpenChat: (String) -> Bool
        public var now: Date

        public init(
            project: ProjectSummary,
            isWide: Bool,
            listedTitle: @escaping (String) -> String? = { _ in nil },
            definition: ProjectDefinition? = nil,
            chatsFailed: Bool = false,
            startingCoordinator: Bool = false,
            coordinatorFailure: String? = nil,
            takeOutFailure: String? = nil,
            coordinatorCanOpen: Bool = false,
            notListedChats: [NotListedChat] = [],
            notSharedCount: Int = 0,
            outsideStarts: [OutsideStartRow] = [],
            artefacts: [ProjectRecord]? = nil,
            artefactsTotal: Int = 0,
            artefactsFailed: Bool = false,
            artefactsProblem: String? = nil,
            artefactsHasHostList: Bool = false,
            progress: ProjectProgress? = nil,
            observations: [ObservationFallbackRow]? = nil,
            progressFailed: Bool = false,
            allMilestones: Bool = false,
            allObservations: Bool = false,
            allBuilds: Bool = false,
            canOpenChat: @escaping (String) -> Bool = { _ in true },
            now: Date = Date()
        ) {
            self.project = project
            self.isWide = isWide
            self.listedTitle = listedTitle
            self.definition = definition
            self.chatsFailed = chatsFailed
            self.startingCoordinator = startingCoordinator
            self.coordinatorFailure = coordinatorFailure
            self.takeOutFailure = takeOutFailure
            self.coordinatorCanOpen = coordinatorCanOpen
            self.notListedChats = notListedChats
            self.notSharedCount = notSharedCount
            self.outsideStarts = outsideStarts
            self.artefacts = artefacts
            self.artefactsTotal = artefactsTotal
            self.artefactsFailed = artefactsFailed
            self.artefactsProblem = artefactsProblem
            self.artefactsHasHostList = artefactsHasHostList
            self.progress = progress
            self.observations = observations
            self.progressFailed = progressFailed
            self.allMilestones = allMilestones
            self.allObservations = allObservations
            self.allBuilds = allBuilds
            self.canOpenChat = canOpenChat
            self.now = now
        }
    }

    public static let progressPreviewLimit = 8

    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        let project = input.project
        let hasArtefactPicture = project.icon == nil && project.picture?.drawable == true
        let isMember = project.isMember || (input.definition?.isMember == true)

        // Chats tab computed state
        let def = input.definition
        let chatsLoaded = def != nil
        let chatsEmpty = def?.chats.isEmpty == true
        let hasChats = def != nil && !(def?.chats.isEmpty ?? true)
        let coordinatorChatId = def?.coordinatorChatId
        let coordinatorName: String = {
            if let id = coordinatorChatId {
                return input.listedTitle(id) ?? def?.chats.first(where: { $0.chatId == id })?.title ?? def?.coordinatorTitle ?? "The coordinator's chat"
            }
            return ""
        }()
        let coordinatorState: String = {
            guard def != nil else { return "hidden" }
            if input.startingCoordinator { return "starting" }
            if coordinatorChatId != nil { return "assigned" }
            return isMember ? "hidden" : "none"
        }()
        let notSharedLine: String = {
            guard isMember, input.notSharedCount > 0 else { return "" }
            return input.notSharedCount == 1
                ? "1 of its chats is not shared with you."
                : "\(input.notSharedCount) of its chats are not shared with you."
        }()

        // Artefacts tab computed state
        let artefactsLoaded = input.artefacts != nil
        let artefactsEmpty = input.artefacts?.isEmpty == true
        let artefactsHasItems = !(input.artefacts?.isEmpty ?? true)
        let artefactsNoticeLine: String = {
            guard let list = input.artefacts, input.artefactsTotal > list.count else { return "" }
            return "The newest \(list.count) of \(input.artefactsTotal) are shown."
        }()
        let artefactsEmptyText = isMember
            ? "No artefacts in this project yet."
            : "No artefacts yet. The ones its chats make come in by themselves, and Add Artefact brings in one of yours."

        // Progress tab computed state
        let progressLoaded = input.progress != nil && input.observations != nil
        let milestonesAll = input.progress?.milestones ?? []
        let observationsAll = input.observations ?? []
        let buildsAll = input.progress?.builds ?? []
        let progressEmpty = progressLoaded && milestonesAll.isEmpty && observationsAll.isEmpty && buildsAll.isEmpty
        let milestoneCount = input.progress?.milestoneCount ?? milestonesAll.count
        let buildCount = input.progress?.buildCount ?? buildsAll.count

        let shownMilestones = input.allMilestones ? milestonesAll : Array(milestonesAll.prefix(progressPreviewLimit))
        let shownObservations = input.allObservations ? observationsAll : Array(observationsAll.prefix(progressPreviewLimit))
        let shownBuilds = input.allBuilds ? buildsAll : Array(buildsAll.prefix(progressPreviewLimit))

        let stateRow: [String: CmsJSON] = [
            "projectId": .string(project.id),
            "name": .string(project.name),
            "goal": .string(project.goal ?? ""),
            "coordinatorLine": .string(RipulCmsProjects.coordinatorLine(
                chatId: project.coordinatorChatId,
                listedTitle: project.coordinatorChatId.flatMap(input.listedTitle),
                serverTitle: project.coordinatorTitle
            )),
            "teamLine": .string(RipulCmsProjects.teamLine(
                teamName: project.teamName,
                isMember: project.isMember,
                ownerName: project.ownerName
            )),
            "countsLine": .string(RipulCmsProjects.countsLine(project)),
            "hasArtefactPicture": .string(hasArtefactPicture ? "true" : "false"),
            "pictureArtefactId": .string(hasArtefactPicture ? (project.picture?.artefactId ?? "") : ""),
            "pictureRevision": .string(hasArtefactPicture ? String(project.picture?.revision ?? 1) : ""),
            "pictureRuntime": .string(hasArtefactPicture ? (project.picture?.runtime ?? "") : ""),
            "icon": .string(project.icon ?? ProjectSymbols.fallback),
            "canEditPicture": .string(project.isMember ? "false" : "true"),
            "bannerHeight": .number(input.isWide ? 220 : 170),
            "openBugsCount": .number(Double(project.openBugs ?? 0)),
            "isMember": .string(isMember ? "true" : "false"),

            // Chats tab
            "chatsLoading": .string(!chatsLoaded && !input.chatsFailed ? "true" : "false"),
            "chatsFailed": .string(!chatsLoaded && input.chatsFailed ? "true" : "false"),
            "chatsLoaded": .string(chatsLoaded ? "true" : "false"),
            "chatsEmpty": .string(chatsEmpty ? "true" : "false"),
            "hasChats": .string(hasChats ? "true" : "false"),
            "coordinatorState": .string(coordinatorState),
            "coordinatorChatId": .string(coordinatorChatId ?? ""),
            "coordinatorName": .string(coordinatorName),
            "coordinatorCanOpen": .string(input.coordinatorCanOpen ? "true" : "false"),
            "coordinatorCanStart": .string(!isMember ? "true" : "false"),
            "coordinatorFailure": .string(input.coordinatorFailure ?? ""),
            "takeOutFailure": .string(input.takeOutFailure ?? ""),
            "notSharedLine": .string(notSharedLine),
            "hasNotListed": .string(!isMember && !input.notListedChats.isEmpty ? "true" : "false"),
            "hasOutsideStarts": .string(!input.outsideStarts.isEmpty ? "true" : "false"),
            "canAddChats": .string(!isMember ? "true" : "false"),
            "addChatsDisabled": .string(chatsLoaded ? "false" : "true"),

            // Artefacts tab
            "artefactsLoading": .string(!artefactsLoaded && !input.artefactsFailed ? "true" : "false"),
            "artefactsFailed": .string(!artefactsLoaded && input.artefactsFailed ? "true" : "false"),
            "artefactsEmpty": .string(artefactsEmpty ? "true" : "false"),
            "artefactsHasItems": .string(artefactsHasItems ? "true" : "false"),
            "artefactsUseHostList": .string(artefactsHasItems && input.artefactsHasHostList ? "true" : "false"),
            "artefactsUseFallbackList": .string(artefactsHasItems && !input.artefactsHasHostList ? "true" : "false"),
            "artefactsEmptyText": .string(artefactsEmptyText),
            "artefactsNoticeLine": .string(artefactsNoticeLine),
            "artefactsProblem": .string(input.artefactsProblem ?? ""),
            "canAddArtefact": .string(!isMember && artefactsLoaded ? "true" : "false"),

            // Progress tab
            "progressLoading": .string(!progressLoaded && !input.progressFailed ? "true" : "false"),
            "progressFailed": .string(!progressLoaded && input.progressFailed ? "true" : "false"),
            "progressEmpty": .string(progressEmpty ? "true" : "false"),
            "hasMilestones": .string(progressLoaded && !milestonesAll.isEmpty ? "true" : "false"),
            "milestonesHeading": .string(milestoneCount == 1 ? "1 milestone" : "\(milestoneCount) milestones"),
            "milestonesShowAllLabel": .string(!input.allMilestones && milestonesAll.count > progressPreviewLimit ? "Show All \(milestonesAll.count)" : ""),
            "milestonesMoreNote": .string((input.allMilestones || milestonesAll.count <= progressPreviewLimit) && milestoneCount > milestonesAll.count ? "The newest \(milestonesAll.count) are shown." : ""),
            "hasObservations": .string(progressLoaded && !observationsAll.isEmpty ? "true" : "false"),
            "observationsShowDivider": .string(progressLoaded && !observationsAll.isEmpty && !milestonesAll.isEmpty ? "true" : "false"),
            "observationsHeading": .string(observationsAll.count == 1 ? "1 open observation" : "\(observationsAll.count) open observations"),
            "observationsShowAllLabel": .string(!input.allObservations && observationsAll.count > progressPreviewLimit ? "Show All \(observationsAll.count)" : ""),
            "hasBuilds": .string(progressLoaded && !buildsAll.isEmpty ? "true" : "false"),
            "buildsShowDivider": .string(progressLoaded && !buildsAll.isEmpty && (!milestonesAll.isEmpty || !observationsAll.isEmpty) ? "true" : "false"),
            "buildsHeading": .string(buildCount == 1 ? "1 build" : "\(buildCount) builds"),
            "buildsShowAllLabel": .string(!input.allBuilds && buildsAll.count > progressPreviewLimit ? "Show All \(buildsAll.count)" : ""),
        ]

        let notListedRows: [[String: CmsJSON]] = input.notListedChats.map { item in
            ["id": .string(item.id), "chatId": .string(item.id), "title": .string(item.title)]
        }

        let outsideRows: [[String: CmsJSON]] = input.outsideStarts.prefix(10).map { item in
            ["id": .string(item.id), "chatId": .string(item.chatId), "title": .string(item.title), "subtitle": .string(item.subtitle)]
        }

        let artefactRows: [[String: CmsJSON]] = (input.artefacts ?? []).map { rec in
            [
                "id": .string(rec.id),
                "title": .string(rec.title),
                "line": .string(RipulCmsProjects.recordLine(rec, chatTitle: input.listedTitle, now: input.now)),
                "canTakeOut": .string(isMember ? "false" : "true"),
            ]
        }

        let milestoneRows: [[String: CmsJSON]] = shownMilestones.map { m in
            [
                "id": .string(m.key),
                "chatId": .string(m.chatId),
                "icon": .string(m.decided ? "diamond.fill" : "checkmark.circle.fill"),
                "material": .string(m.decided ? "diamond" : "check_circle"),
                "iconColor": .string(m.decided ? "blue" : "success"),
                "title": .string(m.title),
                "line": .string(RipulCmsProjects.milestoneLine(m, chatTitle: input.listedTitle, now: input.now)),
                "canOpen": .string(input.canOpenChat(m.chatId) ? "true" : "false"),
            ]
        }

        let observationRows: [[String: CmsJSON]] = shownObservations.map { obs in
            let sevColor: String = switch obs.severity {
            case "critical": "error"
            case "high": "warning"
            case "medium": "blue"
            default: "mutedText"
            }
            return [
                "id": .string(obs.id),
                "severity": .string(obs.severity),
                "severityColor": .string(sevColor),
                "title": .string(obs.title),
                "facts": .string(obs.facts),
            ]
        }

        let buildRows: [[String: CmsJSON]] = shownBuilds.map { rec in
            let outcome = rec.detail?["outcome"] ?? ""
            let icon = outcome == "failed" ? "xmark.octagon.fill" : outcome == "shipped" ? "tram.fill" : "minus.circle"
            let material = outcome == "failed" ? "cancel" : outcome == "shipped" ? "train" : "remove_circle"
            let tint = outcome == "failed" ? "error" : outcome == "shipped" ? "success" : "mutedText"
            return [
                "id": .string(rec.key),
                "chatId": .string(rec.chatId),
                "icon": .string(icon),
                "material": .string(material),
                "iconColor": .string(tint),
                "title": .string(RipulCmsProjects.buildTitle(rec)),
                "line": .string(RipulCmsProjects.recordLine(rec, chatTitle: input.listedTitle, now: input.now)),
                "problem": .string(outcome == "failed" ? (rec.detail?["error"] ?? "") : ""),
                "canOpen": .string(input.canOpenChat(rec.chatId) ? "true" : "false"),
            ]
        }

        return [
            "host:project_page_state": [stateRow],
            "host:project_chats_not_listed": notListedRows,
            "host:project_chats_outside": outsideRows,
            "host:project_artefacts_rows": artefactRows,
            "host:project_progress_milestones": milestoneRows,
            "host:project_progress_observations": observationRows,
            "host:project_progress_builds": buildRows,
        ]
    }
}

// MARK: - Project Detail / Brief & Areas (`project_detail` page)

/// Pure host-data adapter translating a `ProjectDefinition` into generic `host:*`
/// datasets for the `ripul-app` `project_detail` CMS page (zero `hostSlot`s).
public enum RipulCmsProjectDetailHostDataBuilder {
    public static let chatsPreviewLimit = 25

    public struct Inputs {
        public var project: ProjectDefinition?
        public var failed: Bool
        public var problem: String?
        public var startingCoordinator: Bool
        public var coordinatorFailure: String?
        public var hasChatSource: Bool
        public var teams: [ProjectTeamChoice]?
        public var artefactCount: Int?
        public var allChats: Bool
        public var chatTitle: (String) -> String?
        public var canOpenChat: (String) -> Bool

        public init(
            project: ProjectDefinition?,
            failed: Bool,
            problem: String? = nil,
            startingCoordinator: Bool = false,
            coordinatorFailure: String? = nil,
            hasChatSource: Bool = false,
            teams: [ProjectTeamChoice]? = nil,
            artefactCount: Int? = nil,
            allChats: Bool = false,
            chatTitle: @escaping (String) -> String? = { _ in nil },
            canOpenChat: @escaping (String) -> Bool = { _ in true }
        ) {
            self.project = project
            self.failed = failed
            self.problem = problem
            self.startingCoordinator = startingCoordinator
            self.coordinatorFailure = coordinatorFailure
            self.hasChatSource = hasChatSource
            self.teams = teams
            self.artefactCount = artefactCount
            self.allChats = allChats
            self.chatTitle = chatTitle
            self.canOpenChat = canOpenChat
        }
    }

    public static func build(_ input: Inputs) -> [String: [[String: CmsJSON]]] {
        guard let project = input.project else {
            return [
                "host:project_detail_state": [[
                    "loaded": .string("false"),
                    "loading": .string(input.failed ? "false" : "true"),
                    "failed": .string(input.failed ? "true" : "false"),
                    "problem": .string(input.problem ?? ""),
                    "showCoordinator": .string("false"),
                    "hasOutsideStarts": .string("false"),
                ]],
                "host:project_detail_rules": [],
                "host:project_detail_people": [],
                "host:project_detail_areas": [],
                "host:project_detail_chats": [],
                "host:project_detail_outside": [],
                "host:project_detail_records": [],
            ]
        }

        let serverTitlesByChatId: [String: String] = Dictionary(
            project.chats.compactMap { chat in chat.title.map { (chat.chatId, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let areaNamesById: [String: String] = Dictionary(
            project.areas.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first }
        )
        var ledAreasByChatId: [String: [String]] = [:]
        for area in project.areas {
            if let lead = area.leadChatId {
                ledAreasByChatId[lead, default: []].append(area.name)
            }
        }
        func titleOfChat(_ chatId: String) -> String {
            input.chatTitle(chatId) ?? serverTitlesByChatId[chatId] ?? "A chat"
        }

        let showCoordinator = project.coordinatorChatId != nil || (input.hasChatSource && !project.isMember)
        let coordinatorState: String = {
            if !showCoordinator { return "hidden" }
            if input.startingCoordinator { return "starting" }
            if project.coordinatorChatId != nil { return "assigned" }
            return "none"
        }()
        let coordinatorName = project.coordinatorChatId.map(titleOfChat) ?? project.coordinatorTitle ?? "The coordinator's chat"
        let coordinatorCanOpen = project.coordinatorChatId.map(input.canOpenChat) == true
        let coordinatorCanStart = !project.isMember && input.hasChatSource

        let showTeamPicker = !project.isMember && !(input.teams?.isEmpty ?? true)
        let people = project.people ?? []
        let showPeopleFallback = project.people == nil && (project.isMember || (input.teams?.isEmpty != false))
        let peopleFallbackText = project.teamName.map { "Shared with \($0)." } ?? "Only you see this project."
        let peopleFooter = project.teamName.map {
            "\($0)'s members read its decisions, questions, milestones, observations and artefacts. They see a chat only when it is shared with them."
        } ?? "Put it in one of your teams, and the team's members read its decisions, questions, milestones, observations and artefacts."

        let outside = project.outsideStarts ?? []

        let stateRow: [String: CmsJSON] = [
            "loaded": .string("true"),
            "loading": .string("false"),
            "failed": .string("false"),
            "problem": .string(input.problem ?? ""),
            "name": .string(project.name),
            "goal": .string(project.goal ?? "No goal yet"),
            "goalColor": .string(project.goal == nil ? "mutedText" : "text"),
            "words": .string(project.words ?? "Not written down yet"),
            "wordsColor": .string(project.words == nil ? "mutedText" : "text"),
            "doneWhen": .string(project.doneWhen ?? "Not said yet"),
            "doneWhenColor": .string(project.doneWhen == nil ? "mutedText" : "text"),
            "hasRules": .string(project.rules.isEmpty ? "false" : "true"),
            "noRules": .string(project.rules.isEmpty ? "true" : "false"),

            "showCoordinator": .string(showCoordinator ? "true" : "false"),
            "coordinatorState": .string(coordinatorState),
            "coordinatorChatId": .string(project.coordinatorChatId ?? ""),
            "coordinatorName": .string(coordinatorName),
            "coordinatorCanOpen": .string(coordinatorCanOpen ? "true" : "false"),
            "coordinatorCanStart": .string(coordinatorCanStart ? "true" : "false"),
            "coordinatorFailure": .string(input.coordinatorFailure ?? ""),

            "showTeamPicker": .string(showTeamPicker ? "true" : "false"),
            "teamDisplay": .string(project.teamName ?? "Only you"),
            "hasPeople": .string(people.isEmpty ? "false" : "true"),
            "showPeopleDivider": .string(showTeamPicker && !people.isEmpty ? "true" : "false"),
            "showPeopleFallback": .string(showPeopleFallback ? "true" : "false"),
            "peopleFallbackText": .string(peopleFallbackText),
            "peopleFooter": .string(peopleFooter),

            "hasAreas": .string(project.areas.isEmpty ? "false" : "true"),
            "canAddArea": .string(project.isMember ? "false" : "true"),
            "showAddAreaDivider": .string(!project.isMember && !project.areas.isEmpty ? "true" : "false"),
            "showNoAreas": .string(project.isMember && project.areas.isEmpty ? "true" : "false"),

            "hasChats": .string(project.chats.isEmpty ? "false" : "true"),
            "chatsShowAllLabel": .string(!input.allChats && project.chats.count > chatsPreviewLimit ? "Show all \(project.chats.count) chats" : ""),
            "showChatsShowAllDivider": .string(!input.allChats && project.chats.count > chatsPreviewLimit ? "true" : "false"),
            "canAddChats": .string(input.hasChatSource && !project.isMember ? "true" : "false"),
            "showAddChatsDivider": .string(input.hasChatSource && !project.isMember && !project.chats.isEmpty ? "true" : "false"),

            "hasOutsideStarts": .string(outside.isEmpty ? "false" : "true"),
        ]

        let ruleRows: [[String: CmsJSON]] = project.rules.enumerated().map { idx, rule in
            ["id": .string("rule-\(idx)"), "text": .string(rule)]
        }

        let peopleRows: [[String: CmsJSON]] = people.map { person in
            ["id": .string(person.userId), "name": .string(person.name), "roleLabel": .string(person.roleLabel)]
        }

        let areaRows: [[String: CmsJSON]] = project.areas.map { area in
            let lead = area.leadChatId.map { "Led by \(titleOfChat($0))" } ?? "No lead chat"
            let line = "\(lead) · \(area.chats) \(area.chats == 1 ? "chat" : "chats")"
            return [
                "id": .string(area.id),
                "name": .string(area.name),
                "line": .string(line),
                "canEdit": .string(project.isMember ? "false" : "true"),
            ]
        }

        let shownChats = input.allChats ? project.chats : Array(project.chats.prefix(chatsPreviewLimit))
        let chatRows: [[String: CmsJSON]] = shownChats.map { chat in
            let leads = ledAreasByChatId[chat.chatId] ?? []
            let role = chat.chatId == project.coordinatorChatId
                ? "Coordinator"
                : (leads.isEmpty ? nil : "Leads \(leads.joined(separator: ", "))")
            let area = chat.areaId.flatMap { areaNamesById[$0] }
            let starter = chat.startedBy.map { "Started by \(titleOfChat($0))" }
            let line = [role, area, starter].compactMap { $0 }.joined(separator: " · ")
            return [
                "id": .string(chat.chatId),
                "title": .string(titleOfChat(chat.chatId)),
                "line": .string(line),
                "canOpen": .string(input.canOpenChat(chat.chatId) ? "true" : "false"),
                "canManage": .string(project.isMember ? "false" : "true"),
                "canSetArea": .string(!project.isMember && !project.areas.isEmpty ? "true" : "false"),
            ]
        }

        let outsideRows: [[String: CmsJSON]] = outside.map { start in
            [
                "id": .string(start.chatId),
                "chatId": .string(start.chatId),
                "title": .string(input.chatTitle(start.chatId) ?? start.title ?? "An agent's chat"),
                "line": .string("\(titleOfChat(start.parentChatId)): \(start.reason)"),
            ]
        }

        let recordRows: [[String: CmsJSON]] = [
            ["id": .string("bugs"), "title": .string("Bugs"), "value": .string(project.bugs.map(String.init) ?? "")],
            ["id": .string("decisions"), "title": .string("Decisions"), "value": .string("\(project.decisions)")],
            ["id": .string("questions"), "title": .string("Questions"), "value": .string("\(project.questions)")],
            ["id": .string("artefacts"), "title": .string("Artefacts"), "value": .string(input.artefactCount.map(String.init) ?? "")],
        ]

        return [
            "host:project_detail_state": [stateRow],
            "host:project_detail_rules": ruleRows,
            "host:project_detail_people": peopleRows,
            "host:project_detail_areas": areaRows,
            "host:project_detail_chats": chatRows,
            "host:project_detail_outside": outsideRows,
            "host:project_detail_records": recordRows,
        ]
    }
}
