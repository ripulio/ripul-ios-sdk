import Foundation
import SwiftUI

/// Projects, the first slice (docs/plans/projects.md; chrome-extension/docs/architecture/projectDecisions.md).
/// Peter, 23 November 2026: "an answer becomes a decision", tested on the Projects initiative itself. A question
/// answered in one of the account's own chats, filed under a project, can be kept as a decision of that project:
/// what was chosen, the options not taken, what would reopen it and its level. The server numbers it (D1, D2, ...)
/// and keeps it (GET and POST under /v1/projects, projects.ts).

/// A decision's level (the plan's section 5).
public enum DecisionLevel: String, Codable, CaseIterable, Sendable {
    /// A person made or confirmed it; it outlives the project.
    case strategic
    /// A person's call for this release only; it closes with the project.
    case release
    /// An agent's ruling in its area; it retires when the area or branch does.
    case working

    public var label: String {
        switch self {
        case .strategic: return "Strategic"
        case .release: return "Release call"
        case .working: return "Working ruling"
        }
    }

    /// A list section's heading.
    public var plural: String {
        switch self {
        case .strategic: return "Strategic"
        case .release: return "Release calls"
        case .working: return "Working rulings"
        }
    }

    /// What the level means, under the picker.
    public var explanation: String {
        switch self {
        case .strategic: return "Outlives the project: shown first, to everyone, and kept in the repository's record when the project closes."
        case .release: return "For this release only: shown in the project, and closed with it."
        case .working: return "A ruling for one area: given to its agents, and retired when the area or its branch closes."
        }
    }
}

/// The decision made from a question's answer, as the question list shows it.
public struct QuestionDecisionRef: Codable, Equatable, Sendable {
    public let id: String
    public let number: Int
    public let level: String
    public var levelLabel: String { DecisionLevel(rawValue: level)?.label ?? level.capitalized }
}

/// One of the account's projects.
public struct ProjectSummary: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public var goal: String? = nil
    public let createdAt: Double
    public let decisions: Int
    public let chats: Int
    /// Milestones its chats reached while in it.
    public var milestones: Int? = nil
    /// Its open observations, of both kinds: tangents and loose ends.
    public var openObservations: Int? = nil
    /// Its active bugs (open, in_progress, fixed).
    public var openBugs: Int? = nil
    /// The chat that coordinates it (D12), and the name the server keeps for it (nil from a server before 25 November
    /// 2026).
    public var coordinatorChatId: String? = nil
    public var coordinatorTitle: String? = nil
    /// The reader's part (D13 in Projects, Peter, 25 November 2026: "Team and members"): "owner", or "member" of the
    /// team it belongs to, who reads it. Nil from an older server: the reader's own.
    public var role: String? = nil
    /// The team it belongs to.
    public var teamId: String? = nil
    public var teamName: String? = nil
    /// Whose it is, on a member's card.
    public var ownerId: String? = nil
    public var ownerName: String? = nil
    /// Its picture (Peter, 26 November 2026: "the image of the lead artefact for the project, or the user can set an icon
    /// from sf symbols"): the SF Symbol its owner chose, or else the artefact it is drawn from. Neither from an older
    /// server, or a project with nothing to draw.
    public var icon: String? = nil
    public var picture: ProjectPicture? = nil
    /// Read as a member of its team: its owner alone changes it.
    public var isMember: Bool { role == "member" }
}

/// The artefact a project's picture is drawn from: the lead its owner chose, else its newest with a page to draw.
public struct ProjectPicture: Codable, Hashable, Sendable {
    public let artefactId: String
    public let title: String
    /// The revision its picture is taken of: its latest.
    public let revision: Int
    /// Its kind ("web/v1", "declarative/v1"), from that revision.
    public var runtime: String? = nil
    /// Its owner chose it as the project's lead.
    public let chosen: Bool

    /// A browser extension has no page to draw.
    public var drawable: Bool { !(runtime ?? "").hasPrefix("browser-extension") }
}

/// A milestone one of a project's chats reached while in it (packages/api/src/projects/projectRecords.ts).
public struct ProjectMilestone: Codable, Equatable, Sendable {
    public let chatId: String
    public let id: String
    public let title: String
    public var detail: String? = nil
    /// `delivered` or `decided`.
    public let kind: String
    /// When it was reached, as the server keeps it (ISO 8601).
    public let at: String

    /// A milestone's id is its chat's own.
    public var key: String { "\(chatId)/\(id)" }
    public var decided: Bool { kind == "decided" }
}

/// An artefact one of a project's chats made, or a train it asked for (projectRecords.ts, migration 0121).
public struct ProjectRecord: Codable, Equatable, Sendable {
    /// `artefact` or `build`.
    public let kind: String
    /// An artefact's id; a build's Mac, Trainyard and train.
    public let id: String
    public let chatId: String
    /// An artefact's title; a build's track and outcome ("ios shipped").
    public let title: String
    /// A build's `track`, `outcome`, `commit` and `error`.
    public var detail: [String: String]? = nil
    public let at: String

    public var key: String { "\(kind)/\(id)" }
}

/// What a project's chats filed under it: milestones newest first, with how many it has, and since migration 0121 the
/// artefacts they made and the builds they asked for. Its open observations come through the page
/// (`AgentBridge.listObservations(project:)`).
public struct ProjectProgress: Codable, Equatable, Sendable {
    public let milestones: [ProjectMilestone]
    public let milestoneCount: Int
    public var artefacts: [ProjectRecord]? = nil
    public var artefactCount: Int? = nil
    public var builds: [ProjectRecord]? = nil
    public var buildCount: Int? = nil
}

/// One of the options a decision weighed: the one chosen, or one not taken, with its card's words for it.
public struct DecisionChoice: Codable, Equatable, Sendable {
    public let label: String
    public var description: String? = nil
    public var chosen: Bool? = nil

    public var isChosen: Bool { chosen == true }
}

/// A decision of a project.
public struct ProjectDecision: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let projectId: String
    public let projectName: String
    /// D1, D2, ... within the project.
    public let number: Int
    public let level: String
    public let title: String
    /// What was chosen.
    public let decision: String
    public var optionsNotTaken: [String]? = nil
    /// What would reopen it.
    public var reopenWhen: String? = nil
    public var decidedBy: String? = nil
    public var sourceChatId: String? = nil
    public var sourceQuestionId: String? = nil
    /// The question it came from, in full.
    public var question: String? = nil
    /// Who answered the question, when someone other than the decider did.
    public var answeredBy: String? = nil
    /// "person", or "agent" for an agent's working ruling.
    public var decidedByKind: String? = nil
    /// The area a working ruling binds.
    public var areaName: String? = nil
    /// The decision this one replaced, by number.
    public var replaces: Int? = nil
    /// What was being decided and why.
    public var context: String? = nil
    /// Every option weighed, the chosen one first, each with its card's words when it came from a question.
    public var choices: [DecisionChoice]? = nil
    public let state: String
    public let createdAt: Double

    public var levelLabel: String { DecisionLevel(rawValue: level)?.label ?? level.capitalized }
    public var byAgent: Bool { decidedByKind == "agent" }
    public var inForce: Bool { state == "in_force" }
}

/// The server's own words when it refuses.
public struct ProjectRequestError: Error, Equatable, Sendable {
    public let message: String
}

extension PendingQuestionStore {
    /// The account's projects, newest activity first; nil when they could not be read.
    public func projects() async -> [ProjectSummary]? {
        guard let token = historyToken() else { return nil }
        guard let (status, data) = await Self.projectsCall("projects", token: token), status == 200 else { return nil }
        return Self.decodeProjectsReply(data)?.projects
    }

    /// A project's decisions, strategic first; nil when they could not be read.
    public func projectDecisions(_ projectId: String) async -> [ProjectDecision]? {
        guard let token = historyToken() else { return nil }
        let path = "projects/\(projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId)/decisions"
        guard let (status, data) = await Self.projectsCall(path, token: token), status == 200 else { return nil }
        return Self.decodeDecisionsReply(data)?.decisions
    }

    /// A project's milestones, artefacts and builds, newest first; nil when they could not be read. Decoded off the main
    /// thread.
    /// A project's artefacts, newest first, and how many it has: its Artefacts tab (Peter, 26 November 2026), from the
    /// progress route asked for artefacts alone. Each carries its kind and revision in `detail`. Nil when unread.
    public func projectArtefacts(_ projectId: String) async -> (artefacts: [ProjectRecord], total: Int)? {
        guard let token = historyToken() else { return nil }
        let path = "projects/\(projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId)/progress"
        let query = [URLQueryItem(name: "milestones", value: "1"), URLQueryItem(name: "observations", value: "1"),
                     URLQueryItem(name: "artefacts", value: "200"), URLQueryItem(name: "builds", value: "1")]
        guard let (status, data) = await Self.projectsCall(path, query: query, token: token), status == 200 else { return nil }
        let progress = await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(ProjectProgress.self, from: data)
        }.value
        guard let progress else { return nil }
        let artefacts = progress.artefacts ?? []
        return (artefacts, progress.artefactCount ?? artefacts.count)
    }

    public func projectProgress(_ projectId: String) async -> ProjectProgress? {
        guard let token = historyToken() else { return nil }
        let path = "projects/\(projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? projectId)/progress"
        // Its observations come through the page with the observation rows' actions (AgentBridge.listObservations).
        // Its artefacts have a tab of their own (`projectArtefacts`): one is the least the route sends.
        let query = [URLQueryItem(name: "milestones", value: "100"), URLQueryItem(name: "observations", value: "1"),
                     URLQueryItem(name: "artefacts", value: "1"), URLQueryItem(name: "builds", value: "50")]
        guard let (status, data) = await Self.projectsCall(path, query: query, token: token), status == 200 else { return nil }
        return await Task.detached(priority: .userInitiated) {
            try? JSONDecoder().decode(ProjectProgress.self, from: data)
        }.value
    }

    /// Keep an answered question in one of the account's own chats as a decision of the project it is filed under.
    public func makeDecision(chatId: String, questionId: String, level: DecisionLevel,
                             reopenWhen: String?) async -> Result<ProjectDecision, ProjectRequestError> {
        guard let token = historyToken() else { return .failure(ProjectRequestError(message: "Sign in to keep decisions.")) }
        let body = Self.decisionBody(chatId: chatId, questionId: questionId, level: level.rawValue, reopenWhen: reopenWhen)
        guard let (status, data) = await Self.projectsCall("projects/decisions", method: "POST", body: body, token: token) else {
            return .failure(ProjectRequestError(message: "Ripul's service could not be reached. Try again."))
        }
        if status == 200, let decision = Self.decodeDecisionReply(data)?.decision { return .success(decision) }
        return .failure(ProjectRequestError(message: Self.decodeErrorReply(data) ?? "The decision could not be kept. Try again."))
    }

    /// Open the chat a decision came from, at its question.
    public func openSource(of decision: ProjectDecision) {
        guard let chatId = decision.sourceChatId, let questionId = decision.sourceQuestionId else { return }
        openQuestion?(PendingAgentQuestion(chatId: chatId, questionId: questionId, title: decision.projectName,
                                           question: decision.question ?? decision.title, blocking: 0,
                                           createdAt: decision.createdAt, expiresAt: nil))
    }

    nonisolated static func projectsCall(_ path: String, method: String = "GET", body: Data? = nil,
                                         query: [URLQueryItem] = [], token: String) async -> (Int, Data)? {
        var url = AgentConfiguration.defaultBaseURL.appendingPathComponent("api/v1/\(path)")
        if !query.isEmpty, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query
            url = parts.url ?? url
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return nil }
        return (http.statusCode, data)
    }

    nonisolated static func decisionBody(chatId: String, questionId: String, level: String, reopenWhen: String?) -> Data? {
        var body: [String: String] = ["chatId": chatId, "questionId": questionId, "level": level]
        if let reopenWhen { body["reopenWhen"] = reopenWhen }
        return try? JSONEncoder().encode(body)
    }

    struct ProjectsReply: Decodable { let projects: [ProjectSummary] }
    struct DecisionsReply: Decodable { let decisions: [ProjectDecision] }
    struct DecisionReply: Decodable { let decision: ProjectDecision }

    nonisolated static func decodeProjectsReply(_ data: Data) -> ProjectsReply? {
        try? JSONDecoder().decode(ProjectsReply.self, from: data)
    }

    nonisolated static func decodeDecisionsReply(_ data: Data) -> DecisionsReply? {
        try? JSONDecoder().decode(DecisionsReply.self, from: data)
    }

    nonisolated static func decodeDecisionReply(_ data: Data) -> DecisionReply? {
        try? JSONDecoder().decode(DecisionReply.self, from: data)
    }

    nonisolated static func decodeErrorReply(_ data: Data) -> String? {
        struct Reply: Decodable { struct Inner: Decodable { let message: String? }; let error: Inner? }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.error?.message
    }
}

#if os(iOS)
/// A project's decisions, strategic first, then release calls, then working rulings, each in number order: the
/// app's Decisions screen. A row opens the chat its question was asked in.
public struct DecisionListView: View {
    let projectId: String
    let open: (ProjectDecision) -> Void
    @State private var decisions: [ProjectDecision] = []
    @State private var loading = true
    @State private var failed = false
    /// The decisions folded out.
    @State private var openIds: Set<String> = []

    private func openBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { openIds.contains(id) }, set: { open in if open { openIds.insert(id) } else { openIds.remove(id) } })
    }

    public init(projectId: String, open: @escaping (ProjectDecision) -> Void) {
        self.projectId = projectId
        self.open = open
    }

    public var body: some View {
        List {
            if failed {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("The decisions could not be read.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                        Button("Try Again") { Task { await load() } }
                            .uiKitIdentifier("DecisionList.retry")
                    }
                }
                .ripulThemedListRows()
            }
            ForEach(DecisionLevel.allCases, id: \.self) { level in
                let group = decisions.filter { $0.level == level.rawValue }
                if !group.isEmpty {
                    Section(themed: level.plural) {
                        ForEach(group) { decision in
                            DecisionRow(decision: decision, isOpen: openBinding(decision.id),
                                        onOpenChat: DecisionRow.chatOpener(for: decision, open: open))
                                .uiKitIdentifier("DecisionList.row")
                        }
                    }
                    .ripulThemedListRows()
                }
            }
            if decisions.isEmpty && !failed {
                Section {
                    if loading {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    } else {
                        ContentUnavailableView(themed: "No decisions yet", systemImage: "checkmark.seal",
                                               description: Text("Keep an answered question as a decision from its row in Questions."))
                            .uiKitIdentifier("DecisionList.empty")
                    }
                }
                .ripulThemedListRows()
            }
        }
        .ripulThemedList()
        .task(id: projectId) { await load() }
        .refreshable { await load() }
        .uiKitIdentifier("DecisionList")
    }

    private func load() async {
        loading = true
        let read = await PendingQuestionStore.shared.projectDecisions(projectId)
        loading = false
        guard let read else { failed = true; return }
        failed = false
        if read != decisions { decisions = read }
    }
}

/// A decision that folds out (Peter, 24 November 2026: "it should fold out to make it clear with an iconic X next to the
/// individual choices, also are we missing some narrative about the decision question"). Folded, it shows its number
/// and level, what it was about, what was chosen and how many other options were weighed. Open, it adds what was being
/// decided and why, every option on its own line with its card's words (a tick on the one chosen, an X on each not
/// taken), what would reopen it, who decided, and its chat.
struct DecisionRow: View {
    let decision: ProjectDecision
    @Binding var isOpen: Bool
    /// Opens the question it came from in its chat, or a ruling's chat; nil when there is none.
    var onOpenChat: (() -> Void)? = nil
    private static let relative = RelativeDateTimeFormatter()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy) { isOpen.toggle() } } label: { summary }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? "Open" : "Folded")
                .accessibilityHint(isOpen ? "Folds the decision away." : "Shows why it was decided and every option weighed.")
                .uiKitIdentifier("DecisionRow.summary")
            if isOpen {
                details
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("D\(decision.number)")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(decision.inForce ? .ripul(.success) : .ripul(.textSecondary))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((decision.inForce ? Color.ripul(.success) : Color.ripul(.textSecondary)).opacity(0.14), in: Capsule())
                Text(levelLine)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Self.relative.localizedString(for: Date(timeIntervalSince1970: decision.createdAt / 1000), relativeTo: Date()))
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.ripulIcon(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .accessibilityHidden(true)
            }
            Text(Self.title(decision.title))
                .font(.ripul(.body))
                .foregroundStyle(.ripul(.text))
                .multilineTextAlignment(.leading)
                .lineLimit(isOpen ? nil : 3)
            // Open, what was chosen leads the options below, with its card's words.
            if !isOpen {
                Label {
                    Text(decision.decision).lineLimit(3)
                } icon: { Image(systemName: "checkmark.seal") }
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
            }
            if !isOpen, others > 0 {
                Text(others == 1 ? "1 other option weighed" : "\(others) other options weighed")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let context = decision.context {
                Text(context)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
                    .fixedSize(horizontal: false, vertical: true)
                    .uiKitIdentifier("DecisionRow.context")
            }
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(choices.enumerated()), id: \.offset) { _, choice in
                    choiceRow(choice)
                }
            }
            if let reopen = decision.reopenWhen {
                Text("Reopen if: " + reopen)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let replaces = decision.replaces {
                Text("Replaces D\(replaces)")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if let decidedBy = decision.decidedBy {
                Text(decidedByLine(decidedBy))
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(2)
            }
            if let onOpenChat {
                Button(decision.sourceQuestionId != nil ? "Open the Question in Its Chat" : "Open Its Chat",
                       systemImage: "bubble.left.and.text.bubble.right") { onOpenChat() }
                    .font(.ripul(.subheadline))
                    .buttonStyle(.borderless)
                    .uiKitIdentifier("DecisionRow.openChat")
            }
        }
    }

    /// A tick on the option chosen, an X on each not taken, with the card's words for it under its name.
    private func choiceRow(_ choice: DecisionChoice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: choice.isChosen ? "checkmark.circle.fill" : "xmark.circle")
                .font(.ripulIcon(.subheadline, weight: .semibold))
                .foregroundStyle(choice.isChosen ? .ripul(.success) : .ripul(.textSecondary))
                .accessibilityLabel(choice.isChosen ? "Chosen" : "Not taken")
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.label)
                    .font(.ripul(.subheadline, weight: choice.isChosen ? .semibold : .regular))
                    .foregroundStyle(choice.isChosen ? .ripul(.text) : .ripul(.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                if let description = choice.description {
                    Text(description)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .uiKitIdentifier("DecisionRow.choice")
    }

    /// Every option weighed, the chosen one first: the server's, or what was chosen and the options not taken.
    private var choices: [DecisionChoice] {
        if let choices = decision.choices, !choices.isEmpty { return choices }
        return [DecisionChoice(label: decision.decision, chosen: true)] + (decision.optionsNotTaken ?? []).map { DecisionChoice(label: $0) }
    }

    private var others: Int { choices.filter { !$0.isChosen }.count }

    /// A title as a heading: without the colon a card's question often ends with.
    static func title(_ text: String) -> String {
        text.replacingOccurrences(of: #"\s*[:：]\s*$"#, with: "", options: .regularExpression)
    }

    /// Where its chat opens: the question it came from, or a ruling's chat.
    static func chatOpener(for decision: ProjectDecision, open: @escaping (ProjectDecision) -> Void) -> (() -> Void)? {
        decision.sourceChatId == nil ? nil : { open(decision) }
    }

    /// The level, a working ruling's area, and whether it was replaced.
    private var levelLine: String {
        [decision.levelLabel, decision.level == DecisionLevel.working.rawValue ? decision.areaName : nil, decision.inForce ? nil : "Replaced"]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// A person decides; an agent's working ruling is ruled, by its chat.
    private func decidedByLine(_ decidedBy: String) -> String {
        if decision.byAgent { return "Ruled by \(decidedBy), an agent" }
        return decision.answeredBy.map { "Decided by \(decidedBy), answered by \($0)" } ?? "Decided by \(decidedBy)"
    }
}

/// Keep an answered question as a decision: its level and what would reopen it. What was chosen and the options not
/// taken come from the card; the server keeps both.
struct MakeDecisionSheet: View {
    let item: QuestionHistoryItem
    /// The decision kept, or nil when the sheet was cancelled.
    let done: (ProjectDecision?) -> Void
    @State private var level: DecisionLevel = .release
    @State private var reopenWhen = ""
    @State private var saving = false
    @State private var failure: String?

    /// The card's other choices, for showing; the server works them out itself.
    private var notTaken: [String] {
        let chosen = item.answer ?? ""
        return (item.options ?? []).filter { option in
            option != chosen && !chosen.components(separatedBy: ", ").contains(option)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Question") {
                    Text(item.question)
                        .font(.ripul(.body))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(8)
                }
                .ripulThemedListRows()
                Section(themed: "Chosen") {
                    Text(item.answer ?? "")
                        .font(.ripul(.body, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                    if !notTaken.isEmpty {
                        Text("Not taken: " + notTaken.joined(separator: " · "))
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
                .ripulThemedListRows()
                Section(themed: "Level") {
                    Picker("Level", selection: $level) {
                        ForEach(DecisionLevel.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .uiKitIdentifier("MakeDecision.level")
                    Text(level.explanation)
                        .font(.ripul(.footnote))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                .ripulThemedListRows()
                Section(themed: "What would reopen it?") {
                    TextField("Something that would make you decide again", text: $reopenWhen, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(2...5)
                        .uiKitIdentifier("MakeDecision.reopen")
                }
                .ripulThemedListRows()
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .navigationTitle("Make It a Decision")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { done(nil) }
                        .uiKitIdentifier("MakeDecision.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving)
                        .uiKitIdentifier("MakeDecision.save")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
        .uiKitIdentifier("MakeDecision")
    }

    private func save() {
        saving = true
        failure = nil
        let reopen = reopenWhen.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let result = await PendingQuestionStore.shared.makeDecision(chatId: item.chatId, questionId: item.questionId,
                                                                        level: level, reopenWhen: reopen.isEmpty ? nil : reopen)
            saving = false
            switch result {
            case .success(let decision): done(decision)
            case .failure(let error): failure = error.message
            }
        }
    }
}
#endif
