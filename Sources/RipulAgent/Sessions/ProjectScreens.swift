#if os(iOS)
import SwiftUI

/// Projects, second slice (Peter, 23 November 2026: "Brief, areas and a screen"): the Projects screen (each project a
/// row or a card with its picture, opening its own page with its chats, questions, decisions, artefacts and progress:
/// ProjectBrowser.swift), its brief and areas (`ProjectDetailView`, all editable there), making one on purpose (the
/// plan's decision 5), and a chat's own Project section to put it in one. The records and calls are in
/// ProjectDefinition.swift.

/// Chats' titles as this app knows them, by the ids the server files them under (`cli_<uuid>` and the page's own).
@MainActor
package enum ProjectChatTitles {
    package static func read(_ bridge: AgentBridge) -> [String: String] {
        var titles: [String: String] = [:]
        for session in bridge.sessions where !session.displayName.isEmpty {
            titles[session.sourceChatId] = session.displayName
            if let host = session.hostChatId { titles[host] = session.displayName }
        }
        return titles
    }

    /// The id a chat's questions and project are filed under.
    static func chatId(of session: ChatSession) -> String { session.hostChatId ?? session.sourceChatId }

    /// Open a chat from anywhere in the app.
    package static func open(_ chatId: String) {
        NotificationCenter.default.post(name: .ripulOpenAppURL, object: RipulChatLink(sessionId: chatId).openChatURL)
    }
}

// MARK: - The Projects screen

/// What a project's Chats tab borrows from the app: its one session list, so the tab draws the Agents screen's own
/// rows, live, and the way the app opens a chat.
@available(iOS 26.0, *)
public struct ProjectChatsSource {
    package let bridge: AgentBridge
    package let cache: RipulSessionCache
    package let tokenProvider: () -> String?
    package let model: RipulSessionListModel
    /// Open a chat by its row's id, or any id it is known by, on its Mac when that is known.
    let open: (_ id: String, _ machineId: String?) -> Void
    /// The host's own artefacts list for a project's artefacts (Peter, 26 November 2026: "abstract an artefacts list that
    /// is shared between the artefacts section and projects section"); nil draws plain rows.
    package let artefacts: ((ProjectArtefactsContent) -> AnyView)?
    /// The host's picture of an artefact, filling the frame it is given, for a project's picture (Peter, 26 November
    /// 2026: "the image of the lead artefact for the project"); nil draws the project's symbol.
    package let picture: ((ProjectPictureRequest) -> AnyView)?

    public init(bridge: AgentBridge, cache: RipulSessionCache, tokenProvider: @escaping () -> String?,
                model: RipulSessionListModel, open: @escaping (_ id: String, _ machineId: String?) -> Void,
                artefacts: ((ProjectArtefactsContent) -> AnyView)? = nil,
                picture: ((ProjectPictureRequest) -> AnyView)? = nil) {
        self.bridge = bridge
        self.cache = cache
        self.tokenProvider = tokenProvider
        self.model = model
        self.open = open
        self.artefacts = artefacts
        self.picture = picture
    }

    /// Pre-indexed parent->children adjacency table built once per `bringFamilies` sweep so
    /// projects with 100+ chats never rescan hundreds of sessions on the main thread per chat.
    @MainActor
    package struct FamilyIndex {
        private let under: [String: [UnifiedSession]]
        private let keysByCanonical: [String: Set<String>]

        init(sessions: [UnifiedSession], placements: [String: String]) {
            func placement(_ session: UnifiedSession) -> String? {
                guard !placements.isEmpty else { return nil }
                func lookup(_ key: String) -> String? {
                    placements[key] ?? (key.hasPrefix("cli_") ? placements[String(key.dropFirst(4))] : nil)
                }
                if let under = lookup(session.metadataKey) ?? lookup(session.id) { return under }
                for key in session.matchKeys { if let under = lookup(key) { return under } }
                return nil
            }
            var under: [String: [UnifiedSession]] = [:]
            var keysByCanonical: [String: Set<String>] = [:]
            under.reserveCapacity(sessions.count)
            keysByCanonical.reserveCapacity(sessions.count * 2)
            for session in sessions {
                var parents: [String] = []
                if let placed = placement(session) {
                    if !placed.isEmpty { parents.append(placed) }
                } else if let starter = session.startedBy {
                    if let row = starter.sessionId { parents.append(row) }
                    // A starter on another Mac is named with its Mac (`machine-…/cli_<uuid>`), as the list reads it.
                    parents.append(SessionFamilies.onAnotherMac(starter.agentId)?.id ?? starter.agentId)
                }
                for parent in Set(parents.map(UnifiedSession.canonicalKey)) {
                    under[parent, default: []].append(session)
                }
                let allKeys = Set((session.attentionKeys + [session.metadataKey]).map(UnifiedSession.canonicalKey))
                for canonical in allKeys where keysByCanonical[canonical] == nil {
                    keysByCanonical[canonical] = allKeys
                }
            }
            self.under = under
            self.keysByCanonical = keysByCanonical
        }

        package var isEmpty: Bool { under.isEmpty }

        package func family(of chatIds: [String]) -> [ProjectFamilyMember] {
            guard !under.isEmpty else { return [] }
            var family: [ProjectFamilyMember] = []
            var seen = Set(chatIds.map(UnifiedSession.canonicalKey))
            var queue = chatIds
            var head = 0
            while head < queue.count, family.count < 100 {
                let parent = queue[head]
                head += 1
                let wanted = UnifiedSession.canonicalKey(parent)
                let parentKeys = keysByCanonical[wanted] ?? [wanted]
                for key in parentKeys {
                    for child in under[key] ?? [] {
                        let id = child.projectChatId
                        guard seen.insert(UnifiedSession.canonicalKey(id)).inserted else { continue }
                        family.append(ProjectFamilyMember(chatId: id, parentChatId: parent, title: child.title))
                        queue.append(id)
                    }
                }
            }
            return family
        }
    }

    @MainActor
    package func familyIndex() -> FamilyIndex {
        FamilyIndex(sessions: model.unifiedSessionsUnobserved, placements: model.sessionPlacements)
    }

    /// The chats nested under these in the session list, and under those, by the ids the server keeps them under, each
    /// with the one it sits under: the list's own families (`SessionFamilies`), so the "children" a person sees are the
    /// ones that come (D9 in Projects). A person's placement wins; with none, a chat sits under the one that started
    /// it; placed "by itself", under none. Read unobserved.
    @MainActor
    package func family(of chatIds: [String]) -> [ProjectFamilyMember] {
        familyIndex().family(of: chatIds)
    }

    /// A chat's title from the list's rows, read unobserved: a busy list must not redraw the tab asking.
    @MainActor
    package func listedTitle(_ chatId: String) -> String? {
        let wanted = PendingQuestionStore.canonical(chatId)
        return model.unifiedSessionsUnobserved.first { session in
            session.attentionKeys.contains { PendingQuestionStore.canonical($0) == wanted }
        }?.title
    }

    /// Process-wide cache of canonical key -> session title keyed by `(model, titlesRev, idsRev, count)`
    /// so CMS host-data builders never rescan hundreds of sessions inside SwiftUI `body`.
    @MainActor
    private struct CanonicalTitlesCache {
        var modelId: ObjectIdentifier?
        var titlesRevision: Int = -1
        var idsRevision: Int = -1
        var count: Int = -1
        var map: [String: String] = [:]
    }
    @MainActor private static var canonicalTitlesCache = CanonicalTitlesCache()

    /// Builds (or returns the cached) O(1) lookup table from canonical chat key to listed
    /// session title without subscribing the caller to `RipulSessionListModel` updates.
    @MainActor
    package func listedTitlesByCanonicalKey() -> [String: String] {
        let sessions = model.unifiedSessionsUnobserved
        let modelId = ObjectIdentifier(model)
        let titlesRev = model.sessionTitlesRevisionUnobserved
        let idsRev = model.unifiedSessionIdsRevisionUnobserved
        if Self.canonicalTitlesCache.modelId == modelId,
           Self.canonicalTitlesCache.titlesRevision == titlesRev,
           Self.canonicalTitlesCache.idsRevision == idsRev,
           Self.canonicalTitlesCache.count == sessions.count {
            return Self.canonicalTitlesCache.map
        }
        var map: [String: String] = [:]
        map.reserveCapacity(sessions.count * 2)
        for session in sessions {
            for key in session.attentionKeys {
                let canonical = PendingQuestionStore.canonical(key)
                if map[canonical] == nil {
                    map[canonical] = session.title
                }
            }
        }
        Self.canonicalTitlesCache = CanonicalTitlesCache(
            modelId: modelId,
            titlesRevision: titlesRev,
            idsRevision: idsRev,
            count: sessions.count,
            map: map
        )
        return map
    }

    /// Fast filter reusing an already-built `listedTitlesByCanonicalKey` map so callers
    /// avoid re-scanning hundreds of sessions and re-canonicalizing thousands of keys.
    @MainActor
    package static func notListed(_ chats: [ProjectChat], listedCanonicalKeys: [String: String], tabs: [ChatSession]) -> [ProjectChat] {
        guard !chats.isEmpty else { return [] }
        var tabKeys = Set<String>()
        tabKeys.reserveCapacity(tabs.count * 3)
        for tab in tabs {
            tabKeys.insert(PendingQuestionStore.canonical(tab.id))
            tabKeys.insert(PendingQuestionStore.canonical(tab.sourceChatId))
            if let host = tab.hostChatId { tabKeys.insert(PendingQuestionStore.canonical(host)) }
        }
        return chats.filter { chat in
            let canonical = PendingQuestionStore.canonical(chat.chatId)
            return listedCanonicalKeys[canonical] == nil && !tabKeys.contains(canonical)
        }
    }
}

/// One of a project's artefacts, for the host's artefacts list: what the Artefacts screen draws of one (its kind, the
/// revision its picture is drawn at), with who brought it into the project and when.
public struct ProjectArtefact: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// Its kind ("web/v1", "declarative/v1", "browser-extension/v1"), from its latest revision.
    public let runtime: String?
    public let revision: Int
    /// The chat that made it, or "Added by hand", and when.
    public let line: String
}

/// What a project's Artefacts tab hands the host's artefacts list: the project's artefacts, newest first, and for its
/// owner Take Out and Use as Project Picture (nil for a member of its team).
public struct ProjectArtefactsContent {
    public let items: [ProjectArtefact]
    public let takeOut: ((String) -> Void)?
    public var usePicture: ((String) -> Void)? = nil
}

extension UnifiedSession {
    /// The id the server keeps a chat's project under: its host chat id (`cli_<uuid>`), as a chat's own panel files it,
    /// or, for a chat with no tab on this device, the `cli_` id it is known by.
    package var projectChatId: String {
        if let tab = ripulSession { return tab.hostChatId ?? tab.sourceChatId }
        return wakeChatId ?? id
    }
}

/// A project's tabs on the Projects screen.
package enum ProjectTab: String, CaseIterable, Hashable {
    case chats, bugs, questions, decisions, artefacts, progress

    var label: String {
        switch self {
        case .chats: "Chats"
        case .bugs: "Bugs"
        case .questions: "Questions"
        case .decisions: "Decisions"
        case .artefacts: "Artefacts"
        case .progress: "Progress"
        }
    }
}

/// Which tab each project's page shows, while the app runs: the page is made afresh each time it is opened.
@MainActor @Observable
package final class ProjectsScreenMemory {
    package static let shared = ProjectsScreenMemory()
    package var tabs: [String: ProjectTab] = [:]
    /// The project chats whose families were brought in this run, so each is asked about once.
    @ObservationIgnored package var familiesBrought: Set<String> = []
    /// The projects whose chats' names this device's list gave the server this run, so each is named once.
    @ObservationIgnored package var namesGiven: Set<String> = []
}


/// A line in a project's card: there is nothing yet, or a read failed, with Try Again.
struct ProjectNotice: View {
    let text: String
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let retry {
                Label(text, systemImage: "exclamationmark.triangle")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.warning))
                Button("Try Again", action: retry)
                    .font(.ripul(.subheadline))
                    .uiKitIdentifier("ProjectsHub.retry")
            } else {
                Text(text)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


@available(iOS 26.0, *)
/// One record in a project's tabs: a build, or an artefact where the host draws no artefacts list of its own.
struct ProjectRecordRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let line: String
    var problem: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol)
                .font(.ripulIcon(.caption))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.text))
                    .multilineTextAlignment(.leading)
                Text(line)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                if let problem {
                    Text(problem)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.danger))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    /// The chat that made it or asked for it (or "Added by hand" for an artefact linked by a person), a build's commit,
    /// and when.
    @MainActor
    static func line(_ record: ProjectRecord, chatTitle: (String) -> String?) -> String {
        var parts = [record.chatId == "person" ? "Added by hand" : chatTitle(record.chatId) ?? "A chat"]
        if let commit = record.detail?["commit"] { parts.append(String(commit.prefix(9))) }
        if let at = AgentBridge.observationDate(record.at) { parts.append(ObservationRow.age(at)) }
        return parts.joined(separator: " · ")
    }
}

/// A project's artefacts (Peter, 26 November 2026: an Artefacts tab, and "abstract an artefacts list that is shared
/// between the artefacts section and projects section"): the ones its chats made and the ones linked by hand, newest
/// first. Drawn by the host's own artefacts list when it gives one (`ProjectChatsSource.artefacts`: the Artefacts
/// screen's pictures or rows), else as rows that open the artefact's web page. Its owner adds one of theirs (Add
/// Artefact) or takes one out (each one's menu); a member of its team reads them.
@available(iOS 26.0, *)
package struct ProjectArtefactsTab: View {
    package let projectId: String
    package let isMember: Bool
    /// The host's artefacts list, and the way it opens a chat's name; nil on a page drawn without them.
    package let source: ProjectChatsSource?
    /// A chat's name, for who brought each in.
    package let chatTitle: (String) -> String?
    package let refreshes: Int
    /// An artefact came in or went out: the card's counts changed.
    package let changed: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var records: [ProjectRecord]?
    @State private var total = 0
    @State private var failed = false
    @State private var adding = false
    @State private var creatingBoard = false
    @State private var problem: String?

    package var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let records {
                if records.isEmpty {
                    ProjectNotice(text: isMember
                        ? "No artefacts in this project yet."
                        : "No artefacts yet. The ones its chats make come in by themselves, and Add Artefact brings in one of yours.")
                } else if let list = source?.artefacts {
                    list(ProjectArtefactsContent(items: records.map(artefact), takeOut: isMember ? nil : { takeOut($0) },
                                                 usePicture: isMember ? nil : { usePicture($0) }))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                } else {
                    ForEach(records, id: \.key) { record in
                        Button { openPage(record.id) } label: {
                            ProjectRecordRow(symbol: "square.stack.3d.up", tint: .ripul(.info), title: record.title,
                                             line: ProjectRecordRow.line(record, chatTitle: chatTitle))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !isMember {
                                Button(role: .destructive) { takeOut(record.id) } label: {
                                    Label("Take Out of Project", systemImage: "minus.circle")
                                }
                            }
                        }
                        .uiKitIdentifier("ProjectsHub.artefact")
                    }
                }
                if total > records.count {
                    Text("The newest \(records.count) of \(total) are shown.")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            } else if failed {
                ProjectNotice(text: "The project's artefacts could not be read.") { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(16)
            }
            // One-tap live Triage Board (available to owners and team members) and Add Artefact (owner-only).
            if records != nil {
                if let problem { ProjectNotice(text: problem) }
                Divider()
                Button { createTriageBoard() } label: {
                    HStack(spacing: 8) {
                        if creatingBoard {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "checklist")
                        }
                        Text(creatingBoard ? "Creating Triage Board…" : "New Triage Board")
                            .font(.ripul(.body))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(creatingBoard)
                .uiKitIdentifier("ProjectsHub.artefacts.newTriageBoard")
                if !isMember {
                    Divider()
                    Button { adding = true } label: {
                        Label("Add Artefact", systemImage: "plus")
                            .font(.ripul(.body))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .uiKitIdentifier("ProjectsHub.artefacts.add")
                }
            }
        }
        .task(id: [projectId, String(refreshes)]) { await load() }
        .ripulSheet(isPresented: $adding, size: .form) {
            AddArtefactSheet(projectId: projectId, inProject: Set((records ?? []).map(\.id))) { added in
                adding = false
                if added {
                    problem = nil
                    Task {
                        await load()
                        changed()
                    }
                }
            }
        }
        .uiKitIdentifier("ProjectsHub.artefacts")
    }

    private func createTriageBoard() {
        guard !creatingBoard else { return }
        creatingBoard = true
        problem = nil
        Task {
            defer { creatingBoard = false }
            switch await PendingQuestionStore.shared.createProjectTriageBoard(projectId) {
            case .success(let newId):
                await load()
                changed()
                openPage(newId)
            case .failure(let error):
                problem = error.message
            }
        }
    }

    /// One artefact as the host's list draws it: its kind and revision from the server, and who brought it in.
    private func artefact(_ record: ProjectRecord) -> ProjectArtefact {
        ProjectArtefact(id: record.id, title: record.title, runtime: record.detail?["runtime"],
                        revision: record.detail?["revision"].flatMap(Int.init) ?? 1,
                        line: ProjectRecordRow.line(record, chatTitle: chatTitle))
    }

    private func load() async {
        guard let read = await PendingQuestionStore.shared.projectArtefacts(projectId) else { failed = records == nil; return }
        failed = false
        if read.artefacts != records { records = read.artefacts }
        total = read.total
    }

    /// Take an artefact out of the project: it is in none until it is linked again.
    private func takeOut(_ id: String) {
        Task {
            if case .failure(let error) = await PendingQuestionStore.shared.unlinkArtefact(id, from: projectId) {
                problem = error.message
                return
            }
            problem = nil
            await load()
            changed()
        }
    }

    /// Make an artefact the project's picture, as its lead (Peter, 26 November 2026: "the image of the lead artefact for
    /// the project").
    private func usePicture(_ id: String) {
        Task {
            if case .failure(let error) = await PendingQuestionStore.shared.updateProject(projectId, ProjectPatch(leadArtefactId: id)) {
                problem = error.message
                return
            }
            problem = nil
            changed()
        }
    }

    /// An artefact's own page in the app's web view, as a chat's shortcut to it opens it (chatShortcuts.ts
    /// `artefactPageUrl`), where the host draws no list of its own.
    private func openPage(_ id: String) {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let url = URL(string: "\(AgentConfiguration.defaultBaseURL.absoluteString)/popup#/artefacts/\(encoded)") else { return }
        if !RipulSecureConnection.open(url) { openURL(url) }
    }

    package init(
        projectId: String,
        isMember: Bool,
        source: ProjectChatsSource?,
        chatTitle: @escaping (String) -> String?,
        refreshes: Int,
        changed: @escaping () -> Void
    ) {
        self.projectId = projectId
        self.isMember = isMember
        self.source = source
        self.chatTitle = chatTitle
        self.refreshes = refreshes
        self.changed = changed
    }
}


// MARK: - Sheets

/// Make a project, on purpose: a name and what it is for.
public struct NewProjectSheet: View {
    let done: (ProjectSummary?) -> Void
    @State private var name = ""
    @State private var goal = ""
    @State private var saving = false
    @State private var failure: String?

    public init(done: @escaping (ProjectSummary?) -> Void) { self.done = done }

    public var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Name") {
                    TextField("A release or piece of work", text: $name)
                        .font(.ripul(.body))
                        .uiKitIdentifier("NewProject.name")
                }
                .ripulThemedListRows()
                Section(themed: "Goal") {
                    TextField("What it is for", text: $goal, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(2...6)
                        .uiKitIdentifier("NewProject.goal")
                }
                .ripulThemedListRows()
                if let failure { failureSection(failure) }
            }
            .ripulThemedList()
            .navigationTitle("New Project")
            .toolbar { ScreenHelpToolbar(key: "projects") }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make") { save() }
                        .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .uiKitIdentifier("NewProject.make")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
    }

    private func save() {
        saving = true
        failure = nil
        let goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let result = await PendingQuestionStore.shared.makeProject(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                       goal: goal.isEmpty ? nil : goal)
            saving = false
            switch result {
            case .success(let project): done(project)
            case .failure(let error): failure = error.message
            }
        }
    }
}

/// The project's name and brief.
package struct ProjectBriefSheet: View {
    let project: ProjectDefinition
    let done: (ProjectDefinition?) -> Void
    @State private var name: String
    @State private var goal: String
    @State private var words: String
    @State private var doneWhen: String
    @State private var rules: String
    @State private var keepsStartedAgents: Bool
    @State private var saving = false
    @State private var failure: String?

    package init(project: ProjectDefinition, done: @escaping (ProjectDefinition?) -> Void) {
        self.project = project
        self.done = done
        _name = State(initialValue: project.name)
        _goal = State(initialValue: project.goal ?? "")
        _words = State(initialValue: project.words ?? "")
        _doneWhen = State(initialValue: project.doneWhen ?? "")
        _rules = State(initialValue: project.rules.joined(separator: "\n"))
        _keepsStartedAgents = State(initialValue: project.keepsStartedAgents ?? false)
    }

    package var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Name") {
                    TextField("Name", text: $name)
                        .font(.ripul(.body))
                        .uiKitIdentifier("ProjectBrief.name")
                }
                .ripulThemedListRows()
                Section(themed: "Goal") {
                    TextField("What it is for", text: $goal, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(2...6)
                }
                .ripulThemedListRows()
                Section(themed: "In your words") {
                    TextField("What you said when you started it", text: $words, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(3...10)
                }
                .ripulThemedListRows()
                Section(themed: "Done when") {
                    TextField("What has to be true for it to be finished", text: $doneWhen, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(2...6)
                }
                .ripulThemedListRows()
                Section {
                    TextField("One rule a line", text: $rules, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(3...12)
                        .uiKitIdentifier("ProjectBrief.rules")
                } header: {
                    RipulSectionHeader { Text("Standing rules") }
                } footer: {
                    RipulSectionFooter { Text("What agents in this project may do without asking, one a line.") }
                }
                .ripulThemedListRows()
                Section {
                    Toggle("Every Agent Its Chats Start Joins", isOn: $keepsStartedAgents)
                        .font(.ripul(.body))
                        .uiKitIdentifier("ProjectBrief.keepsStartedAgents")
                } footer: {
                    RipulSectionFooter {
                        Text("Off: an agent may start one outside the project for a side job, giving a reason the project shows.")
                    }
                }
                .ripulThemedListRows()
                if let failure { failureSection(failure) }
            }
            .ripulThemedList()
            .navigationTitle("Edit Project")
            .toolbar { ScreenHelpToolbar(key: "projects") }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .uiKitIdentifier("ProjectBrief.save")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
    }

    private func save() {
        saving = true
        failure = nil
        let patch = ProjectPatch(name: name, goal: goal, words: words, doneWhen: doneWhen,
                                 rules: rules.split(separator: "\n").map(String.init), keepsStartedAgents: keepsStartedAgents)
        Task {
            let result = await PendingQuestionStore.shared.updateProject(project.id, patch)
            saving = false
            switch result {
            case .success(let saved): done(saved)
            case .failure(let error): failure = error.message
            }
        }
    }
}

/// Add an area, or rename one, change its lead chat or remove it.
package struct ProjectAreaSheet: View {
    let projectId: String
    let area: ProjectArea?
    let chats: [ProjectChat]
    let titles: [String: String]
    /// Whether anything changed.
    let done: (Bool) -> Void
    @State private var name: String
    @State private var lead: String
    @State private var saving = false
    @State private var failure: String?

    package init(projectId: String, area: ProjectArea?, chats: [ProjectChat], titles: [String: String], done: @escaping (Bool) -> Void) {
        self.projectId = projectId
        self.area = area
        self.chats = chats
        self.titles = titles
        self.done = done
        _name = State(initialValue: area?.name ?? "")
        _lead = State(initialValue: area?.leadChatId ?? "")
    }

    package var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Name") {
                    TextField("Server, sign-in, design…", text: $name)
                        .font(.ripul(.body))
                        .uiKitIdentifier("ProjectArea.name")
                }
                .ripulThemedListRows()
                Section(themed: "Lead chat") {
                    Picker("Lead chat", selection: $lead) {
                        Text("None").tag("")
                        ForEach(chats) { chat in
                            Text(titles[chat.chatId] ?? chat.title ?? "A chat").tag(chat.chatId)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .uiKitIdentifier("ProjectArea.lead")
                }
                .ripulThemedListRows()
                if area != nil {
                    Section {
                        Button(role: .destructive) { remove() } label: { Label("Remove Area", systemImage: "trash") }
                            .uiKitIdentifier("ProjectArea.remove")
                    }
                    .ripulThemedListRows()
                }
                if let failure { failureSection(failure) }
            }
            .ripulThemedList()
            .navigationTitle(area == nil ? "New Area" : "Area")
            .toolbar { ScreenHelpToolbar(key: "projects") }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(false) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(area == nil ? "Add" : "Save") { save() }
                        .disabled(saving || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .uiKitIdentifier("ProjectArea.save")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
    }

    private func save() {
        saving = true
        failure = nil
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let store = PendingQuestionStore.shared
            let result: Result<Void, ProjectRequestError>
            if let area {
                result = await store.updateArea(projectId, areaId: area.id, name: name, leadChatId: lead)
            } else {
                result = await store.addArea(projectId, name: name, leadChatId: lead.isEmpty ? nil : lead)
            }
            saving = false
            switch result {
            case .success: done(true)
            case .failure(let error): failure = error.message
            }
        }
    }

    private func remove() {
        guard let area else { return }
        saving = true
        Task {
            let result = await PendingQuestionStore.shared.removeArea(projectId, areaId: area.id)
            saving = false
            switch result {
            case .success: done(true)
            case .failure(let error): failure = error.message
            }
        }
    }
}

/// Chats to put in the project, ticked in the app's own session list (`RipulSessionsPresentation.picking`): the
/// Agents screen's rows and search, every chat of every Mac, leaving out the chats already in it (Peter, 24 November
/// 2026: "why can't the session list be used, I thought it could be used as a component and be used as a chat
/// picker"). An area, when the project has some, applies to every chat added.
@available(iOS 26.0, *)
package struct AddChatsSheet: View {
    package let projectId: String
    package let areas: [ProjectArea]
    package let source: ProjectChatsSource
    package let inProject: Set<String>
    let done: (Bool) -> Void
    @State private var picked: [String] = []
    @State private var areaId = ""
    @State private var saving = false
    @State private var failure: String?
    /// The list's callbacks behind one reference, so its rows are not drawn again on each of this sheet's renders.
    @State private var actions = RipulSessionsViewActions()

    package var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !areas.isEmpty {
                    Picker("Area", selection: $areaId) {
                        Text("No Area").tag("")
                        ForEach(areas) { area in Text(area.name).tag(area.id) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .uiKitIdentifier("AddChats.area")
                }
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.warning))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .uiKitIdentifier("AddChats.failure")
                }
                let _ = actions.update(onSelectSession: { _ in },
                                       onPickedSessionsChanged: { sessions in picked = sessions.map(Self.serverChatId) })
                RipulSessionsView(bridge: source.bridge, cache: source.cache, tokenProvider: source.tokenProvider,
                                  actions: actions, model: source.model, showsTitleLozenge: false,
                                  showsMachinesPanel: false, reservesTopBarSpace: false, sessionsPanelTitle: "Chats",
                                  presentation: .picking(excluding: inProject))
            }
            .background(.ripul(.surfaceSunken))
            .navigationTitle("Add Chats")
            .toolbar { ScreenHelpToolbar(key: "projects") }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(false) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(picked.isEmpty ? "Add" : "Add \(picked.count)") { save() }
                        .disabled(saving || picked.isEmpty)
                        .uiKitIdentifier("AddChats.add")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
    }

    /// The id the server keeps a chat under: its host chat id (`cli_<uuid>`), as a chat's own panel files it, or, for
    /// a chat with no tab on this device, the `cli_` id it is known by.
    static func serverChatId(_ session: UnifiedSession) -> String { session.projectChatId }

    private func save() {
        saving = true
        failure = nil
        let area = areaId.isEmpty ? nil : areaId
        Task {
            for chatId in Set(picked) {
                // The chats it started come with it (D9), as the session list knows them.
                let family = source.family(of: [chatId])
                if case .failure(let error) = await PendingQuestionStore.shared.addChat(chatId, to: projectId, areaId: area, family: family,
                                                                                        title: source.listedTitle(chatId)) {
                    failure = error.message
                    saving = false
                    return
                }
            }
            saving = false
            done(true)
        }
    }

    package init(
        projectId: String,
        areas: [ProjectArea],
        source: ProjectChatsSource,
        inProject: Set<String>,
        done: @escaping (Bool) -> Void
    ) {
        self.projectId = projectId
        self.areas = areas
        self.source = source
        self.inProject = inProject
        self.done = done
    }
}

/// A sheet's failure, in the theme's warning colour.
@MainActor
private func failureSection(_ message: String) -> some View {
    Section {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.ripul(.subheadline))
            .foregroundStyle(.ripul(.warning))
    }
    .ripulThemedListRows()
}

// MARK: - A chat's project, in its panel

/// The Project section of a chat's panel: the project and area it is in, and Add to Project or Change.
struct ChatProjectSection: View {
    let chatId: String
    @State private var ref: ChatProjectRef?
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PROJECT")
                .font(.ripul(.caption, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
            HStack(alignment: .firstTextBaseline) {
                if let project = ref?.project {
                    Text(ref?.area.map { "\(project.name) · \($0.name)" } ?? project.name)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .uiKitIdentifier("SessionMetadataPanel.project.name")
                } else {
                    Text(ref == nil ? "…" : "Not in a project")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer()
                Button(ref?.project == nil ? "Add to Project…" : "Change…") { choosing = true }
                    .font(.ripul(.subheadline))
                    .uiKitIdentifier("SessionMetadataPanel.project.change")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassPanelBackground())
        .uiKitIdentifier("SessionMetadataPanel.project")
        .task(id: chatId) { ref = await PendingQuestionStore.shared.chatProject(chatId) ?? ChatProjectRef() }
        .ripulSheet(isPresented: $choosing, size: .form) {
            ChatProjectSheet(chatId: chatId, current: ref ?? ChatProjectRef()) { changed in
                choosing = false
                if changed { Task { ref = await PendingQuestionStore.shared.chatProject(chatId) ?? ChatProjectRef() } }
            }
        }
    }
}

/// Choose the project a chat is in (one at a time) and its area, make a new one, or take it out.
struct ChatProjectSheet: View {
    let chatId: String
    let current: ChatProjectRef
    let done: (Bool) -> Void
    @State private var projects: [ProjectSummary] = []
    @State private var projectId: String?
    @State private var areas: [ProjectArea] = []
    @State private var areaId = ""
    @State private var making = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Section(themed: "Project") {
                    ForEach(projects) { project in
                        Button { projectId = project.id } label: {
                            HStack {
                                Text(project.name)
                                    .font(.ripul(.body))
                                    .foregroundStyle(.ripul(.text))
                                Spacer()
                                if projectId == project.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("ChatProject.project")
                    }
                    Button { making = true } label: { Label("New Project…", systemImage: "plus") }
                        .uiKitIdentifier("ChatProject.new")
                }
                .ripulThemedListRows()
                if projectId != nil, !areas.isEmpty {
                    Section(themed: "Area") {
                        Picker("Area", selection: $areaId) {
                            Text("None").tag("")
                            ForEach(areas) { area in Text(area.name).tag(area.id) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        .uiKitIdentifier("ChatProject.area")
                    }
                    .ripulThemedListRows()
                }
                if let current = current.project {
                    Section {
                        Button(role: .destructive) { takeOut(current.id) } label: {
                            Label("Take Out of \(current.name)", systemImage: "minus.circle")
                        }
                        .uiKitIdentifier("ChatProject.takeOut")
                    }
                    .ripulThemedListRows()
                }
                if let failure { failureSection(failure) }
            }
            .ripulThemedList()
            .navigationTitle(current.project == nil ? "Add to Project" : "Project")
            .toolbar { ScreenHelpToolbar(key: "projects") }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(false) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(saving || projectId == nil)
                        .uiKitIdentifier("ChatProject.save")
                }
            }
        }
        .task {
            projectId = current.project?.id
            areaId = current.area?.id ?? ""
            projects = await PendingQuestionStore.shared.projects() ?? []
        }
        .task(id: projectId) {
            guard let projectId else { areas = []; return }
            areas = await PendingQuestionStore.shared.projectDefinition(projectId)?.areas ?? []
            if !areas.contains(where: { $0.id == areaId }) { areaId = "" }
        }
        .ripulSheet(isPresented: $making, size: .form) {
            NewProjectSheet { made in
                making = false
                if let made {
                    projects.insert(made, at: 0)
                    projectId = made.id
                }
            }
        }
    }

    private func save() {
        guard let projectId else { return }
        saving = true
        failure = nil
        Task {
            let result = await PendingQuestionStore.shared.addChat(chatId, to: projectId, areaId: areaId.isEmpty ? nil : areaId)
            saving = false
            switch result {
            case .success: done(true)
            case .failure(let error): failure = error.message
            }
        }
    }

    private func takeOut(_ projectId: String) {
        saving = true
        Task {
            let result = await PendingQuestionStore.shared.removeChat(chatId, from: projectId)
            saving = false
            switch result {
            case .success: done(true)
            case .failure(let error): failure = error.message
            }
        }
    }
}
#endif
