#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

/// Projects, second slice (Peter, 23 November 2026: "Brief, areas and a screen"): the Projects screen (each project a
/// row or a card with its picture, opening its own page with its chats, questions, decisions, artefacts and progress:
/// ProjectBrowser.swift), its brief and areas (`ProjectDetailView`, all editable there), making one on purpose (the
/// plan's decision 5), and a chat's own Project section to put it in one. The records and calls are in
/// ProjectDefinition.swift.

/// Chats' titles as this app knows them, by the ids the server files them under (`cli_<uuid>` and the page's own).
@MainActor
enum ProjectChatTitles {
    static func read(_ bridge: AgentBridge) -> [String: String] {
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
    static func open(_ chatId: String) {
        NotificationCenter.default.post(name: .ripulOpenAppURL, object: RipulChatLink(sessionId: chatId).openChatURL)
    }
}

// MARK: - The Projects screen

/// What a project's Chats tab borrows from the app: its one session list, so the tab draws the Agents screen's own
/// rows, live, and the way the app opens a chat.
@available(iOS 26.0, *)
public struct ProjectChatsSource {
    let bridge: AgentBridge
    let cache: RipulSessionCache
    let tokenProvider: () -> String?
    let model: RipulSessionListModel
    /// Open a chat by its row's id, or any id it is known by, on its Mac when that is known.
    let open: (_ id: String, _ machineId: String?) -> Void
    /// The host's own artefacts list for a project's artefacts (Peter, 26 November 2026: "abstract an artefacts list that
    /// is shared between the artefacts section and projects section"); nil draws plain rows.
    let artefacts: ((ProjectArtefactsContent) -> AnyView)?
    /// The host's picture of an artefact, filling the frame it is given, for a project's picture (Peter, 26 November
    /// 2026: "the image of the lead artefact for the project"); nil draws the project's symbol.
    let picture: ((ProjectPictureRequest) -> AnyView)?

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

    /// The chats nested under these in the session list, and under those, by the ids the server keeps them under, each
    /// with the one it sits under: the list's own families (`SessionFamilies`), so the "children" a person sees are the
    /// ones that come (D9 in Projects). A person's placement wins; with none, a chat sits under the one that started
    /// it; placed "by itself", under none. Read unobserved.
    @MainActor
    func family(of chatIds: [String]) -> [ProjectFamilyMember] {
        let sessions = model.unifiedSessionsUnobserved
        let placements = model.sessionPlacements
        func placement(_ session: UnifiedSession) -> String? {
            guard !placements.isEmpty else { return nil }
            func lookup(_ key: String) -> String? {
                placements[key] ?? (key.hasPrefix("cli_") ? placements[String(key.dropFirst(4))] : nil)
            }
            if let under = lookup(session.metadataKey) ?? lookup(session.id) { return under }
            for key in session.matchKeys { if let under = lookup(key) { return under } }
            return nil
        }
        // Each chat under the keys of the one it sits under.
        var under: [String: [UnifiedSession]] = [:]
        for session in sessions {
            var parents: [String] = []
            if let placed = placement(session) {
                if !placed.isEmpty { parents.append(placed) }
            } else if let starter = session.startedBy {
                if let row = starter.sessionId { parents.append(row) }
                // A starter on another Mac is named with its Mac (`machine-…/cli_<uuid>`), as the list reads it.
                parents.append(SessionFamilies.onAnotherMac(starter.agentId)?.id ?? starter.agentId)
            }
            for parent in Set(parents.map(UnifiedSession.canonicalKey)) { under[parent, default: []].append(session) }
        }
        guard !under.isEmpty else { return [] }
        /// Every key a chat is known by, for finding what sits under it.
        func keys(of chatId: String) -> Set<String> {
            let wanted = UnifiedSession.canonicalKey(chatId)
            guard let row = sessions.first(where: { $0.attentionKeys.contains { UnifiedSession.canonicalKey($0) == wanted } }) else {
                return [wanted]
            }
            return Set((row.attentionKeys + [row.metadataKey]).map(UnifiedSession.canonicalKey))
        }
        var family: [ProjectFamilyMember] = []
        var seen = Set(chatIds.map(UnifiedSession.canonicalKey))
        var queue = chatIds
        while !queue.isEmpty, family.count < 100 {
            let parent = queue.removeFirst()
            for key in keys(of: parent) {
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

    /// A chat's title from the list's rows, read unobserved: a busy list must not redraw the tab asking.
    @MainActor
    func listedTitle(_ chatId: String) -> String? {
        let wanted = PendingQuestionStore.canonical(chatId)
        return model.unifiedSessionsUnobserved.first { session in
            session.attentionKeys.contains { PendingQuestionStore.canonical($0) == wanted }
        }?.title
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
    var projectChatId: String {
        if let tab = ripulSession { return tab.hostChatId ?? tab.sourceChatId }
        return wakeChatId ?? id
    }
}

/// A project's tabs on the Projects screen.
enum ProjectTab: String, CaseIterable, Hashable {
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
final class ProjectsScreenMemory {
    static let shared = ProjectsScreenMemory()
    var tabs: [String: ProjectTab] = [:]
    /// The project chats whose families were brought in this run, so each is asked about once.
    @ObservationIgnored var familiesBrought: Set<String> = []
    /// The projects whose chats' names this device's list gave the server this run, so each is named once.
    @ObservationIgnored var namesGiven: Set<String> = []
}

/// The Projects screen: the account's projects, newest activity first, in the view chosen in the top bar (Peter,
/// 26 November 2026: "a similar list, thumbnail, large thumbnail view of projects where the image is the image of the
/// lead artefact for the project, or the user can set an icon from sf symbols"). Each opens its own page
/// (`ProjectPageView`: "a drill down and full screen for a project"), where its tabs are. Until then each was a card
/// that opened in place (Peter, 23 November 2026: "make each project a disclosure"). Its brief and areas open from a
/// project's menu and its page.
@available(iOS 26.0, *)
public struct ProjectsHubView: View {
    /// Where the view chosen is kept, per device: a `RipulCollectionLayout`.
    public static let layoutKey = "projects.layout"
    let reloadToken: Int
    let chats: ProjectChatsSource
    let open: (ProjectSummary) -> Void
    let openDetails: (ProjectSummary) -> Void
    @State private var projects: [ProjectSummary] = []
    @State private var loading = true
    @State private var failed = false
    /// The project whose picture its owner is choosing, from its menu.
    @State private var choosingPicture: ProjectSummary?

    public init(reloadToken: Int = 0, chats: ProjectChatsSource, open: @escaping (ProjectSummary) -> Void,
                openDetails: @escaping (ProjectSummary) -> Void) {
        self.reloadToken = reloadToken
        self.chats = chats
        self.open = open
        self.openDetails = openDetails
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if failed {
                    ProjectNotice(text: "The projects could not be read.") { Task { await load() } }
                        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if projects.isEmpty {
                    if loading {
                        ProgressView().padding(.top, 40)
                    } else {
                        ContentUnavailableView(themed: "No projects yet", systemImage: "briefcase",
                                               description: Text("A project gathers a piece of work's chats, questions and decisions. Make one with New Project."))
                            .uiKitIdentifier("ProjectsHub.empty")
                    }
                }
                ProjectsCollection(projects: projects, chats: chats, open: open, openBrief: openDetails,
                                   choosePicture: { choosingPicture = $0 }, changed: { Task { await load() } })
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .scrollEdgeEffectHidden(true, for: .all)
        .task(id: reloadToken) { await load() }
        .refreshable { await load() }
        .ripulSheet(item: $choosingPicture) { project in
            ProjectPictureSheet(project: project, source: chats) { changed in
                choosingPicture = nil
                if changed { Task { await load() } }
            }
        }
        .uiKitIdentifier("ProjectsHub")
    }

    private func load() async {
        let read = await PendingQuestionStore.shared.projects()
        loading = false
        guard let read else { failed = true; return }
        failed = false
        if read != projects { projects = read }
    }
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

/// A project's chats: the Agents screen's own rows, live, for the chats in the project and the agents they started
/// (`RipulSessionsPresentation.only`), then any the chat list does not hold, and Add Chats. A member of its team (D13)
/// sees the ones shared with them, and changes nothing.
@available(iOS 26.0, *)
struct ProjectChatsTab: View {
    let projectId: String
    /// Read as a member of its team.
    let isMember: Bool
    let source: ProjectChatsSource
    let refreshes: Int
    let changed: () -> Void
    @State private var project: ProjectDefinition?
    @State private var failed = false
    @State private var adding = false
    /// The list's callbacks behind one reference, so its rows are not drawn again on each of this tab's renders.
    @State private var actions = RipulSessionsViewActions()
    /// Why taking a chat out failed, shown until the next try.
    @State private var takeOutFailure: String?
    /// Its coordinator is being started (D12), and why the last start failed.
    @State private var startingCoordinator = false
    @State private var coordinatorFailure: String?

    var body: some View {
        VStack(spacing: 0) {
            if let project {
                let member = isMember || project.isMember
                ProjectCoordinatorRow(coordinatorChatId: project.coordinatorChatId,
                                      name: project.coordinatorChatId.flatMap { chatTitle($0, in: project) } ?? project.coordinatorTitle,
                                      starting: startingCoordinator,
                                      start: member ? nil : { startCoordinator(project) },
                                      open: project.coordinatorChatId.map(opens) == true ? { source.open($0, nil) } : nil)
                    .padding(.leading, 16)
                    .padding(.trailing, 6)
                    .padding(.vertical, 8)
                if let coordinatorFailure {
                    ProjectNotice(text: coordinatorFailure) { startCoordinator(project) }
                }
                Divider()
                if project.chats.isEmpty {
                    ProjectNotice(text: "No chats in this project yet.")
                } else {
                    let open = source.open
                    let _ = actions.update(onSelectSession: { _ in },
                                           onPickUnifiedSession: { session in open(session.id, session.machineId) },
                                           rowMenuAction: { session in member ? nil : takeOutAction(session, in: project) })
                    if let takeOutFailure { ProjectNotice(text: takeOutFailure) }
                    // The project's own chats only: one kept out of it is listed below on its own, and one taken
                    // out of it is not drawn, though the list nests both under the chat that started them.
                    RipulSessionsView(bridge: source.bridge, cache: source.cache, tokenProvider: source.tokenProvider,
                                      actions: actions, model: source.model,
                                      presentation: .only(chatIds: Set(project.chats.map(\.chatId))))
                        .equatable()
                    notListed(project, member: member)
                }
                startedOutside(project)
            } else if failed {
                ProjectNotice(text: "The project's chats could not be read.") { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(16)
            }
            if !(isMember || project?.isMember == true) {
                Divider()
                Button { adding = true } label: {
                    Label("Add Chats", systemImage: "plus")
                        .font(.ripul(.body))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(project == nil)
                .uiKitIdentifier("ProjectsHub.chats.add")
            }
        }
        .task(id: refreshes) { await load() }
        .ripulSheet(isPresented: $adding) {
            AddChatsSheet(projectId: projectId, areas: project?.areas ?? [], source: source,
                          inProject: Set(project?.chats.map(\.chatId) ?? [])) { added in
                adding = false
                if added {
                    Task { await load() }
                    changed()
                }
            }
        }
        .uiKitIdentifier("ProjectsHub.chats")
    }

    /// The project's chats the chat list does not hold (archived, or older than the list reaches), by the title the
    /// server last saw; a tap opens one. Only once the list has settled, so one still loading lists nothing here. A
    /// member of its team is told how many are not shared with them, and no more (D4: its chats only when shared).
    @ViewBuilder
    private func notListed(_ project: ProjectDefinition, member: Bool) -> some View {
        // Chats joining or leaving the list, not each chat's every change.
        let _ = source.model.unifiedSessionIdsRevision
        let missing = source.model.hasSettledChats
            ? Self.notListed(project.chats, sessions: source.model.unifiedSessionsUnobserved, tabs: source.bridge.tabsUnobserved)
            : []
        if member, !missing.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                Text(missing.count == 1 ? "1 of its chats is not shared with you." : "\(missing.count) of its chats are not shared with you.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .uiKitIdentifier("ProjectsHub.chats.notShared")
            }
        } else if !missing.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                Text("Not in your chat list")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 4)
                ForEach(missing) { chat in
                    Button { source.open(chat.chatId, nil) } label: {
                        Label(chat.title ?? "A chat", systemImage: "clock.arrow.circlepath")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("ProjectsHub.chats.notListed")
                }
            }
            .padding(.bottom, 4)
        }
    }

    /// Agents the project's chats started outside it, each with the reason its starter gave (Peter, 24 November 2026:
    /// an agent may keep a side job out of the project, but never quietly). A tap opens the agent's chat. Peter, 25
    /// November 2026, of "Started outside the project": "what does that mean", so it says what they are.
    @ViewBuilder
    private func startedOutside(_ project: ProjectDefinition) -> some View {
        if let outside = project.outsideStarts, !outside.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                Text("Kept out of this project")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                Text("Side jobs its chats started for other work, with the reason they gave. They and their chats are not in it.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                ForEach(outside.prefix(10)) { start in
                    Button { source.open(start.chatId, nil) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(chatTitle(start.chatId, in: project) ?? start.title ?? "An agent's chat")
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(1)
                            Text((chatTitle(start.parentChatId, in: project) ?? start.parentTitle)
                                .map { "Started by \($0): \(start.reason)" } ?? start.reason)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("ProjectsHub.chats.startedOutside")
                }
            }
            .padding(.bottom, 4)
        }
    }

    /// Start the project's coordinator (D12), or a fresh one: it opens with its first message in the composer.
    private func startCoordinator(_ project: ProjectDefinition) {
        guard !startingCoordinator else { return }
        startingCoordinator = true
        coordinatorFailure = nil
        Task {
            let started = await ProjectCoordinator.start(projectId: project.id, projectName: project.name,
                                                         chatIds: project.chats.map(\.chatId), source: source)
            startingCoordinator = false
            if case .failure(let error) = started { coordinatorFailure = error.message }
            await load()
            changed()
        }
    }

    /// "Take Out of <project>" on a row that is one of the project's own chats, not one it only draws under them (Peter,
    /// 25 November 2026: "How do we remove a chat from a project?"). It stays out, and the chats that came in with it
    /// leave too (the server's `removeChatFromProject`); Add Chats puts it back.
    private func takeOutAction(_ session: UnifiedSession, in project: ProjectDefinition) -> RipulRowMenuAction? {
        let keys = Set((session.attentionKeys + [session.projectChatId]).map(UnifiedSession.canonicalKey))
        guard let chat = project.chats.first(where: { keys.contains(UnifiedSession.canonicalKey($0.chatId)) }) else { return nil }
        return RipulRowMenuAction(title: "Take Out of \(project.name)", systemImage: "minus.circle", destructive: true) {
            Task { await takeOut(chat.chatId) }
        }
    }

    private func takeOut(_ chatId: String) async {
        if case .failure(let error) = await PendingQuestionStore.shared.removeChat(chatId, from: projectId) {
            takeOutFailure = error.message
            return
        }
        takeOutFailure = nil
        await load()
        changed()
    }

    /// A chat's title from the list's rows, else the server's.
    private func chatTitle(_ chatId: String, in project: ProjectDefinition) -> String? {
        source.listedTitle(chatId) ?? project.chats.first { $0.chatId == chatId }?.title
    }

    /// Whether the reader can open the chat: its owner always; a member of its team only one in their list (D13).
    private func opens(_ chatId: String) -> Bool {
        !(isMember || project?.isMember == true) || source.listedTitle(chatId) != nil
    }

    /// The chats none of the list's rows or this device's tabs is known by.
    static func notListed(_ chats: [ProjectChat], sessions: [UnifiedSession], tabs: [ChatSession]) -> [ProjectChat] {
        var listed = Set<String>()
        for session in sessions {
            for key in session.attentionKeys { listed.insert(PendingQuestionStore.canonical(key)) }
        }
        for tab in tabs {
            listed.insert(PendingQuestionStore.canonical(tab.id))
            listed.insert(PendingQuestionStore.canonical(tab.sourceChatId))
            if let host = tab.hostChatId { listed.insert(PendingQuestionStore.canonical(host)) }
        }
        return chats.filter { !listed.contains(PendingQuestionStore.canonical($0.chatId)) }
    }

    private func load() async {
        guard let read = await PendingQuestionStore.shared.projectDefinition(projectId) else { failed = project == nil; return }
        failed = false
        if read != project { project = read }
        // Names and families are written to the project, which only its owner does.
        guard !read.isMember else { return }
        await giveNames(read)
        if await bringFamilies(read) {
            if let again = await PendingQuestionStore.shared.projectDefinition(projectId), again != project { project = again }
            changed()
        }
    }

    /// The names this device's list gives the project's chats, and the ones started outside it, where the server has
    /// none or another (Peter, 25 November 2026: "What is going on here, 'a chat'"): another device whose list does not
    /// hold a chat then shows its name. Once a run for each project, only once the list has settled.
    private func giveNames(_ project: ProjectDefinition) async {
        guard source.model.hasSettledChats, !ProjectsScreenMemory.shared.namesGiven.contains(project.id) else { return }
        ProjectsScreenMemory.shared.namesGiven.insert(project.id)
        var known: [(String, String?)] = project.chats.map { ($0.chatId, $0.title) }
        for start in project.outsideStarts ?? [] {
            known.append((start.chatId, start.title))
            known.append((start.parentChatId, start.parentTitle))
        }
        var seen = Set<String>()
        let names = known.compactMap { chatId, kept -> ProjectChatName? in
            guard seen.insert(chatId).inserted, let listed = source.listedTitle(chatId)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !listed.isEmpty, listed != kept else { return nil }
            return ProjectChatName(chatId: chatId, title: listed)
        }
        _ = await PendingQuestionStore.shared.nameChats(names, in: project.id)
    }

    /// The tab draws each chat's started chats under it. Ones the project does not hold yet, started before families
    /// came with a chat (D9 in Projects, Peter, 24 November 2026: "Family joins with it"), are brought in: once a run for
    /// each chat, and only once the list has settled. The server leaves out ones in another project or started outside
    /// one on purpose. Answers whether any joined.
    private func bringFamilies(_ project: ProjectDefinition) async -> Bool {
        guard source.model.hasSettledChats else { return false }
        let members = Set(project.chats.map { UnifiedSession.canonicalKey($0.chatId) })
        let memory = ProjectsScreenMemory.shared
        var joined = 0
        for chat in project.chats where !memory.familiesBrought.contains(chat.chatId) {
            memory.familiesBrought.insert(chat.chatId)
            let missing = source.family(of: [chat.chatId]).filter { !members.contains(UnifiedSession.canonicalKey($0.chatId)) }
            guard !missing.isEmpty else { continue }
            joined += await PendingQuestionStore.shared.bringFamily(of: chat.chatId, in: projectId, family: missing,
                                                                    title: source.listedTitle(chat.chatId)) ?? 0
        }
        return joined > 0
    }
}

/// A project's questions, newest first, drawn as the Questions screen draws them. One still waiting opens as its card,
/// any other its chat; an answered one in your own chat can be kept as a decision from its menu.
struct ProjectQuestionsTab: View {
    let projectId: String
    let projectName: String
    /// Read as a member of its team: the project's own list of its owner's questions (D13).
    let isMember: Bool
    let refreshes: Int
    let changed: () -> Void
    @State private var model: QuestionHistoryModel
    /// The answered question being kept as a decision (MakeDecisionSheet).
    @State private var deciding: QuestionHistoryItem?

    init(projectId: String, projectName: String, isMember: Bool, refreshes: Int, changed: @escaping () -> Void) {
        self.projectId = projectId
        self.projectName = projectName
        self.isMember = isMember
        self.refreshes = refreshes
        self.changed = changed
        _model = State(initialValue: isMember
            ? QuestionHistoryModel(load: { filter, before in
                await PendingQuestionStore.shared.projectQuestions(projectId, filter: filter, before: before)
            })
            : QuestionHistoryModel())
    }

    private var filter: QuestionHistoryFilter { QuestionHistoryFilter(project: projectName) }

    var body: some View {
        LazyVStack(spacing: 0) {
            if model.items.isEmpty {
                if model.failed {
                    ProjectNotice(text: "The questions could not be read.") { Task { await model.reload(filter) } }
                } else if model.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(16)
                } else {
                    ProjectNotice(text: "No questions in this project yet.")
                }
            }
            ForEach(model.items) { item in
                if item.id != model.items.first?.id { Divider().padding(.leading, 16) }
                Button { WaitingOnYouCentre.shared.openListed(item) } label: {
                    QuestionListRow(item: item, showsProject: false)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // A member opens only a card waiting on them: the owner's chats are not theirs (D13).
                .allowsHitTesting(!isMember || (item.isOpen && item.askedOfYou == true))
                // Peter, 23 November 2026: "an answer becomes a decision".
                .contextMenu {
                    if item.canBecomeDecision && !isMember {
                        Button { deciding = item } label: { Label("Make It a Decision", systemImage: "checkmark.seal") }
                    }
                }
                .uiKitIdentifier("ProjectsHub.question")
            }
            if model.hasMore {
                Divider()
                Button { Task { await model.loadMore() } } label: {
                    HStack(spacing: 8) {
                        Text("Show More")
                        if model.loading { ProgressView() }
                    }
                    .font(.ripul(.body))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(model.loading)
                .uiKitIdentifier("ProjectsHub.questions.more")
            }
        }
        .task(id: [projectName, String(refreshes)]) { await model.reload(filter) }
        .ripulSheet(item: $deciding, size: .form) { item in
            MakeDecisionSheet(item: item) { kept in
                deciding = nil
                if kept != nil {
                    Task { await model.reload(filter) }
                    changed()
                }
            }
        }
        .uiKitIdentifier("ProjectsHub.questions")
    }
}

/// A project's decisions: strategic, then release calls, then working rulings, each in number order. A row opens the
/// chat its question was asked in.
struct ProjectDecisionsTab: View {
    let projectId: String
    /// A decision opens its chat: never for a member of its team, whose the chats are not (D13).
    let canOpenChats: Bool
    let refreshes: Int
    @State private var decisions: [ProjectDecision] = []
    @State private var loading = true
    @State private var failed = false
    /// The decisions folded out.
    @State private var openIds: Set<String> = []

    private func openBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { openIds.contains(id) }, set: { open in if open { openIds.insert(id) } else { openIds.remove(id) } })
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if decisions.isEmpty {
                if failed {
                    ProjectNotice(text: "The decisions could not be read.") { Task { await load() } }
                } else if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(16)
                } else {
                    ProjectNotice(text: "No decisions yet. Keep an answered question as one from its menu in Questions.")
                }
            }
            ForEach(DecisionLevel.allCases, id: \.self) { level in
                let group = decisions.filter { $0.level == level.rawValue }
                if !group.isEmpty {
                    Text(level.plural)
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 2)
                    ForEach(group) { decision in
                        DecisionRow(decision: decision, isOpen: openBinding(decision.id),
                                    onOpenChat: canOpenChats ? DecisionRow.chatOpener(for: decision) { decision in
                                        if decision.sourceQuestionId != nil { PendingQuestionStore.shared.openSource(of: decision) }
                                        else if let chatId = decision.sourceChatId { ProjectChatTitles.open(chatId) }
                                    } : nil)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .uiKitIdentifier("ProjectsHub.decision")
                        if decision.id != group.last?.id { Divider().padding(.leading, 16) }
                    }
                }
            }
        }
        .task(id: [projectId, String(refreshes)]) { await load() }
        .uiKitIdentifier("ProjectsHub.decisions")
    }

    private func load() async {
        let read = await PendingQuestionStore.shared.projectDecisions(projectId)
        loading = false
        guard let read else { failed = true; return }
        failed = false
        if read != decisions { decisions = read }
    }
}

/// What the project's chats filed under it (Peter, 24 November 2026: "every observation it makes and every milestone it
/// creates automatically links to that project", then "Artefacts and builds"): its milestones, newest first, each
/// opening the chat that reached it; its open observations (tangents and loose ends, most severe first) in the rows the chat
/// panel and the repository list use, with their actions; the artefacts its chats made, each opening its page; and the
/// builds they asked for, each opening the chat that asked.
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
struct ProjectArtefactsTab: View {
    let projectId: String
    let isMember: Bool
    /// The host's artefacts list, and the way it opens a chat's name; nil on a page drawn without them.
    let source: ProjectChatsSource?
    /// A chat's name, for who brought each in.
    let chatTitle: (String) -> String?
    let refreshes: Int
    /// An artefact came in or went out: the card's counts changed.
    let changed: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var records: [ProjectRecord]?
    @State private var total = 0
    @State private var failed = false
    @State private var adding = false
    @State private var problem: String?

    var body: some View {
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
            // Its owner links any artefact of theirs by hand (Peter, 25 November 2026: "How do I link an artefact").
            if !isMember, records != nil {
                if let problem { ProjectNotice(text: problem) }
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
}

@available(iOS 26.0, *)
struct ProjectProgressTab: View {
    let projectId: String
    /// Read as a member of its team: its observations read only, chats opened only when shared with them (D13).
    let isMember: Bool
    let source: ProjectChatsSource
    let refreshes: Int
    /// An observation was closed or deleted: the card's count changed.
    let changed: () -> Void
    @State private var milestones: ProjectProgress?
    @State private var observations: [AgentBridge.RepoObservation]?
    @State private var failed = false
    @State private var openId: String?
    @State private var allMilestones = false
    @State private var allObservations = false
    @State private var allBuilds = false

    /// Rows shown of each before Show All.
    private static let shown = 8

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if let milestones, let observations {
                // Its artefacts have a tab of their own (Peter, 26 November 2026).
                let builds = milestones.builds ?? []
                if milestones.milestones.isEmpty && observations.isEmpty && builds.isEmpty {
                    ProjectNotice(text: "Nothing filed yet. The milestones, observations and builds its chats make are filed here by themselves.")
                }
                if !milestones.milestones.isEmpty { milestonesSection(milestones) }
                if !observations.isEmpty { observationsSection(observations) }
                if !builds.isEmpty { buildsSection(builds, total: milestones.buildCount ?? builds.count) }
            } else if failed {
                ProjectNotice(text: "The project's progress could not be read.") { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(16)
            }
        }
        .task(id: [projectId, String(refreshes)]) { await load() }
        .uiKitIdentifier("ProjectsHub.progress")
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.ripul(.caption, weight: .semibold))
            .foregroundStyle(.ripul(.textSecondary))
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 2)
    }

    private func showAll(_ label: String, _ shown: Binding<Bool>) -> some View {
        Button(label) { withAnimation(.snappy) { shown.wrappedValue = true } }
            .font(.ripul(.subheadline))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .uiKitIdentifier("ProjectsHub.progress.showAll")
    }

    @ViewBuilder
    private func milestonesSection(_ read: ProjectProgress) -> some View {
        heading(read.milestoneCount == 1 ? "1 milestone" : "\(read.milestoneCount) milestones")
        let list = allMilestones ? read.milestones : Array(read.milestones.prefix(Self.shown))
        ForEach(list, id: \.key) { milestone in
            Button { source.open(milestone.chatId, nil) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: milestone.decided ? "diamond.fill" : "checkmark.circle.fill")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(milestone.decided ? .ripul(.info) : .ripul(.success))
                        .accessibilityLabel(milestone.decided ? "Decided" : "Delivered")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(milestone.title)
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.text))
                            .multilineTextAlignment(.leading)
                        Text(line(milestone))
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(opens(milestone.chatId))
            .uiKitIdentifier("ProjectsHub.progress.milestone")
        }
        if !allMilestones && read.milestones.count > Self.shown {
            showAll("Show All \(read.milestones.count)", $allMilestones)
        } else if read.milestoneCount > read.milestones.count {
            Text("The newest \(read.milestones.count) are shown.")
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
        }
    }

    /// The chat that reached it, and when.
    private func line(_ milestone: ProjectMilestone) -> String {
        let chat = source.listedTitle(milestone.chatId) ?? "A chat"
        guard let at = AgentBridge.observationDate(milestone.at) else { return chat }
        return "\(chat) · \(ObservationRow.age(at))"
    }

    @ViewBuilder
    /// Both kinds, tangents and loose ends: each row says which.
    private func observationsSection(_ list: [AgentBridge.RepoObservation]) -> some View {
        if !(milestones?.milestones.isEmpty ?? true) { Divider().padding(.top, 8) }
        heading(list.count == 1 ? "1 open observation" : "\(list.count) open observations")
        let shown = allObservations ? list : Array(list.prefix(Self.shown))
        ForEach(shown) { observation in
            ObservationRow(
                observation: observation,
                thisChatId: nil,
                isOpen: Binding(get: { openId == observation.id }, set: { openId = $0 ? observation.id : nil }),
                onPatch: { patch(observation.id, $0) },
                onDelete: { delete(observation.id) },
                onOpenChat: isMember ? nil : { source.open($0, nil) },
                showRepository: true,
                readOnly: isMember
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .uiKitIdentifier("ProjectsHub.progress.observation")
        }
        if !allObservations && list.count > Self.shown {
            showAll("Show All \(list.count)", $allObservations)
        }
    }

    @ViewBuilder
    private func buildsSection(_ list: [ProjectRecord], total: Int) -> some View {
        Divider().padding(.top, 8)
        heading(total == 1 ? "1 build" : "\(total) builds")
        ForEach(allBuilds ? list : Array(list.prefix(Self.shown)), id: \.key) { record in
            let outcome = record.detail?["outcome"]
            Button { source.open(record.chatId, nil) } label: {
                ProjectRecordRow(symbol: outcome == "failed" ? "xmark.octagon.fill" : outcome == "shipped" ? "tram.fill" : "minus.circle",
                                 tint: outcome == "failed" ? .ripul(.danger) : outcome == "shipped" ? .ripul(.success) : .ripul(.textSecondary),
                                 title: Self.buildTitle(record), line: ProjectRecordRow.line(record, chatTitle: source.listedTitle),
                                 problem: outcome == "failed" ? record.detail?["error"] : nil)
            }
            .buttonStyle(.plain)
            .allowsHitTesting(opens(record.chatId))
            .uiKitIdentifier("ProjectsHub.progress.build")
        }
        if !allBuilds && list.count > Self.shown { showAll("Show All \(list.count)", $allBuilds) }
    }

    /// A build in words: "Web deploy shipped", "iPhone build failed".
    static func buildTitle(_ record: ProjectRecord) -> String {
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

    /// Whether the reader can open a chat: the project's owner always; a member of its team one shared with them.
    private func opens(_ chatId: String) -> Bool {
        !isMember || source.listedTitle(chatId) != nil
    }

    private func patch(_ id: String, _ body: [String: Any]) {
        Task {
            await source.bridge.patchObservation(chatId: nil, id: id, patch: body)
            await load()
            changed()
        }
    }

    private func delete(_ id: String) {
        Task {
            await source.bridge.deleteObservation(id: id)
            openId = nil
            await load()
            changed()
        }
    }

    private func load() async {
        let bridge = source.bridge
        async let readMilestones = PendingQuestionStore.shared.projectProgress(projectId)
        async let readObservations = bridge.listObservations(project: projectId)
        let (newMilestones, newObservations) = await (readMilestones, readObservations)
        guard let newMilestones, let newObservations else {
            failed = milestones == nil || observations == nil
            return
        }
        failed = false
        if newMilestones != milestones { milestones = newMilestones }
        if newObservations != observations { observations = newObservations }
    }
}

// MARK: - A project's page

/// A project: its brief, areas, chats, and its decisions and questions, all changed from here.
@available(iOS 26.0, *)
public struct ProjectDetailView: View {
    let projectId: String
    /// For chats' titles; without it, the titles the server last saw.
    let bridge: AgentBridge?
    /// The app's session list, which Add Chats picks from; without it, the page offers no Add Chats.
    let chats: ProjectChatsSource?
    @State private var project: ProjectDefinition?
    @State private var failed = false
    @State private var titles: [String: String] = [:]
    @State private var editingBrief = false
    @State private var editingArea: ProjectArea?
    @State private var addingArea = false
    @State private var addingChats = false
    @State private var problem: String?
    /// Its coordinator is being started (D12), and why the last start failed.
    @State private var startingCoordinator = false
    @State private var coordinatorFailure: String?
    /// The teams its owner is in, to put it in one (D13), and the one waiting on the owner's confirmation.
    @State private var teams: [ProjectTeamChoice]?
    @State private var sharingWith: ProjectTeamChoice?
    /// How many artefacts it has, for its Records row.
    @State private var artefactCount: Int?

    public init(projectId: String, bridge: AgentBridge?, chats: ProjectChatsSource? = nil) {
        self.projectId = projectId
        self.bridge = bridge
        self.chats = chats
    }

    public var body: some View {
        List {
            if let project {
                briefSection(project)
                coordinatorSection(project)
                peopleSection(project)
                areasSection(project)
                chatsSection(project)
                outsideSection(project)
                recordsSection(project)
            } else if failed {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("The project could not be read.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                        Button("Try Again") { Task { await load() } }
                    }
                }
                .ripulThemedListRows()
            } else {
                Section { HStack { Spacer(); ProgressView(); Spacer() } }
                    .ripulThemedListRows()
            }
            if let problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.warning))
                }
                .ripulThemedListRows()
            }
        }
        .ripulThemedList()
        .navigationTitle(project?.name ?? "Project")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            // Its owner changes it; a member of its team reads it (D13).
            if project?.isMember != true {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editingBrief = true }
                        .disabled(project == nil)
                        .uiKitIdentifier("ProjectDetail.edit")
                }
            }
        }
        .ripulConfirmationDialog("Share \(project?.name ?? "the project") with \(sharingWith?.teamName ?? "the team")?",
                                 isPresented: Binding(get: { sharingWith != nil }, set: { if !$0 { sharingWith = nil } }),
                                 titleVisibility: .visible) {
            Button("Share with \(sharingWith?.teamName ?? "the Team")") {
                if let team = sharingWith { Task { await setTeam(team.teamId) } }
                sharingWith = nil
            }
            Button("Cancel", role: .cancel) { sharingWith = nil }
        } message: {
            Text("Its members will read its decisions, questions, milestones, observations and artefacts. They see a chat only when it is shared with them.")
        }
        .task {
            titles = bridge.map(ProjectChatTitles.read) ?? [:]
            await load()
        }
        .refreshable { await load() }
        .ripulSheet(isPresented: $editingBrief, size: .form) {
            if let project {
                ProjectBriefSheet(project: project) { saved in
                    editingBrief = false
                    if let saved { self.project = saved }
                }
            }
        }
        .ripulSheet(item: $editingArea, size: .form) { area in
            ProjectAreaSheet(projectId: projectId, area: area, chats: project?.chats ?? [], titles: titles) { changed in
                editingArea = nil
                if changed { Task { await load() } }
            }
        }
        .ripulSheet(isPresented: $addingArea, size: .form) {
            ProjectAreaSheet(projectId: projectId, area: nil, chats: project?.chats ?? [], titles: titles) { changed in
                addingArea = false
                if changed { Task { await load() } }
            }
        }
        .ripulSheet(isPresented: $addingChats) {
            if let chats {
                AddChatsSheet(projectId: projectId, areas: project?.areas ?? [], source: chats,
                              inProject: Set(project?.chats.map(\.chatId) ?? [])) { changed in
                    addingChats = false
                    if changed { Task { await load() } }
                }
            }
        }
        .uiKitIdentifier("ProjectDetail")
    }

    private func load() async {
        guard let read = await PendingQuestionStore.shared.projectDefinition(projectId) else { failed = project == nil; return }
        failed = false
        if read != project { project = read }
        // The teams its owner could put it in.
        if !read.isMember, teams == nil { teams = await PendingQuestionStore.shared.myTeams() }
        if let count = await PendingQuestionStore.shared.projectArtefacts(projectId)?.total, count != artefactCount { artefactCount = count }
        // Titles from the app's session list too, which holds every Mac's chats, not only this device's tabs.
        if let chats {
            var known = titles
            for id in read.chats.map(\.chatId) + (read.outsideStarts ?? []).map(\.chatId) where known[id] == nil {
                if let listed = chats.listedTitle(id) { known[id] = listed }
            }
            if known != titles { titles = known }
        }
    }

    private func title(of chat: ProjectChat) -> String {
        titles[chat.chatId] ?? chat.title ?? "A chat"
    }

    private func title(ofChatId chatId: String, in project: ProjectDefinition) -> String {
        titles[chatId] ?? project.chats.first { $0.chatId == chatId }?.title ?? "A chat"
    }

    // The brief: what the work is for, as the person put it, what done means, and what agents may do without asking.
    private func briefSection(_ project: ProjectDefinition) -> some View {
        Section(themed: "Brief") {
            briefRow("Goal", project.goal, empty: "No goal yet")
            briefRow("In your words", project.words, empty: "Not written down yet")
            briefRow("Done when", project.doneWhen, empty: "Not said yet")
            VStack(alignment: .leading, spacing: 6) {
                Text("Standing rules")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                if project.rules.isEmpty {
                    Text("None yet")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                } else {
                    ForEach(Array(project.rules.enumerated()), id: \.offset) { _, rule in
                        Label(rule, systemImage: "checkmark.shield")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.text))
                    }
                }
            }
            .uiKitIdentifier("ProjectDetail.rules")
        }
        .ripulThemedListRows()
    }

    private func briefRow(_ label: String, _ value: String?, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.ripul(.caption, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
            Text(value ?? empty)
                .font(.ripul(.subheadline))
                .foregroundStyle(value == nil ? .ripul(.textSecondary) : .ripul(.text))
        }
        .accessibilityElement(children: .combine)
    }

    // Its coordinator (D12): the chat that takes the brief forward, started from here or the project's card.
    @ViewBuilder
    private func coordinatorSection(_ project: ProjectDefinition) -> some View {
        if project.coordinatorChatId != nil || (chats != nil && !project.isMember) {
            Section {
                ProjectCoordinatorRow(coordinatorChatId: project.coordinatorChatId,
                                      name: project.coordinatorChatId.flatMap { id in
                                          titles[id] ?? project.chats.first { $0.chatId == id }?.title
                                      } ?? project.coordinatorTitle,
                                      starting: startingCoordinator,
                                      start: project.isMember ? nil : chats.map { source in { startCoordinator(project, source: source) } },
                                      open: project.coordinatorChatId.map { opens($0, in: project) } == true ? { ProjectChatTitles.open($0) } : nil)
                if let coordinatorFailure {
                    Label(coordinatorFailure, systemImage: "exclamationmark.triangle")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.warning))
                }
            } header: {
                RipulSectionHeader { Text("Coordinator") }
            } footer: {
                RipulSectionFooter { Text("It takes the brief forward and starts agents for the areas. Every chat in the project is told which chat it is.") }
            }
            .ripulThemedListRows()
        }
    }

    // Its people (D13 in Projects, Peter, 25 November 2026: "Team and members"): its owner and the team it belongs to,
    // whose members read it. Its owner chooses the team; sharing with one is confirmed first.
    private func peopleSection(_ project: ProjectDefinition) -> some View {
        Section {
            if !project.isMember, let teams, !teams.isEmpty {
                RipulMenu {
                    Button { Task { await setTeam(nil) } } label: {
                        Label("Only You", systemImage: project.teamId == nil ? "checkmark" : "person")
                    }
                    ForEach(teams) { team in
                        Button { if team.teamId != project.teamId { sharingWith = team } } label: {
                            Label(team.teamName, systemImage: team.teamId == project.teamId ? "checkmark" : "person.2")
                        }
                    }
                } label: {
                    LabeledContent("Team", value: project.teamName ?? "Only you")
                        .font(.ripul(.body))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .uiKitIdentifier("ProjectDetail.team")
            }
            ForEach(project.people ?? []) { person in
                LabeledContent(person.name, value: person.roleLabel)
                    .font(.ripul(.body))
                    .uiKitIdentifier("ProjectDetail.person")
            }
            if project.people == nil, project.isMember || teams?.isEmpty != false {
                Text(project.teamName.map { "Shared with \($0)." } ?? "Only you see this project.")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        } header: {
            RipulSectionHeader { Text("People") }
        } footer: {
            RipulSectionFooter {
                Text(project.teamName.map { "\($0)'s members read its decisions, questions, milestones, observations and artefacts. They see a chat only when it is shared with them." }
                     ?? "Put it in one of your teams, and the team's members read its decisions, questions, milestones, observations and artefacts.")
            }
        }
        .ripulThemedListRows()
    }

    /// Put it in a team, or none.
    private func setTeam(_ teamId: String?) async {
        switch await PendingQuestionStore.shared.updateProject(projectId, ProjectPatch(teamId: teamId ?? "")) {
        case .success(let saved):
            problem = nil
            if saved != project { project = saved }
        case .failure(let error):
            problem = error.message
        }
    }

    /// Whether the reader can open a chat: its owner always; a member of its team one in their own list (D13).
    private func opens(_ chatId: String, in project: ProjectDefinition) -> Bool {
        !project.isMember || titles[chatId] != nil || chats?.listedTitle(chatId) != nil
    }

    private func startCoordinator(_ project: ProjectDefinition, source: ProjectChatsSource) {
        guard !startingCoordinator else { return }
        startingCoordinator = true
        coordinatorFailure = nil
        Task {
            let started = await ProjectCoordinator.start(projectId: project.id, projectName: project.name,
                                                         chatIds: project.chats.map(\.chatId), source: source)
            startingCoordinator = false
            if case .failure(let error) = started { coordinatorFailure = error.message }
            await load()
        }
    }

    // Areas: labels inside the project, each with a lead chat (the plan's decision 1).
    private func areasSection(_ project: ProjectDefinition) -> some View {
        Section(themed: "Areas") {
            ForEach(project.areas) { area in
                Button { editingArea = area } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(area.name)
                            .font(.ripul(.body))
                            .foregroundStyle(.ripul(.text))
                        Text(areaLine(area, in: project))
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
                .buttonStyle(.plain)
                .allowsHitTesting(!project.isMember)
                .uiKitIdentifier("ProjectDetail.area")
            }
            if !project.isMember {
                Button { addingArea = true } label: { Label("Add Area", systemImage: "plus") }
                    .uiKitIdentifier("ProjectDetail.addArea")
            } else if project.areas.isEmpty {
                Text("No areas")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
        }
        .ripulThemedListRows()
    }

    private func areaLine(_ area: ProjectArea, in project: ProjectDefinition) -> String {
        let lead = area.leadChatId.map { "Led by \(title(ofChatId: $0, in: project))" } ?? "No lead chat"
        return "\(lead) · \(area.chats) \(area.chats == 1 ? "chat" : "chats")"
    }

    // Chats: one project each (decision 2). A chat opens; its area is changed or it is taken out from its menu.
    private func chatsSection(_ project: ProjectDefinition) -> some View {
        Section(themed: "Chats") {
            ForEach(project.chats) { chat in
                Button { ProjectChatTitles.open(chat.chatId) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(of: chat))
                            .font(.ripul(.body))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(1)
                        if let line = chatLine(chat, in: project) {
                            Text(line)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(.plain)
                .allowsHitTesting(opens(chat.chatId, in: project))
                .uiKitIdentifier("ProjectDetail.chat")
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !project.isMember {
                        Button { Task { await takeOut(chat) } } label: { Label("Take Out", systemImage: "minus.circle") }
                            .tint(Color.ripul(.warning))
                    }
                }
                .contextMenu {
                    if !project.isMember {
                        Button { Task { await setArea(nil, for: chat) } } label: { Label("No Area", systemImage: "circle.dashed") }
                        ForEach(project.areas) { area in
                            Button { Task { await setArea(area.id, for: chat) } } label: { Label(area.name, systemImage: "square.grid.2x2") }
                        }
                        Divider()
                        Button { Task { await takeOut(chat) } } label: { Label("Take Out of Project", systemImage: "minus.circle") }
                    }
                }
            }
            if chats != nil && !project.isMember {
                Button { addingChats = true } label: { Label("Add Chats", systemImage: "plus") }
                    .uiKitIdentifier("ProjectDetail.addChats")
            }
        }
        .ripulThemedListRows()
    }

    /// A chat's part in the project (its coordinator, an area's lead), its area, and the agent that started it when it
    /// joined that way: the project's agents and their roles (D13).
    private func chatLine(_ chat: ProjectChat, in project: ProjectDefinition) -> String? {
        let leads = project.areas.filter { $0.leadChatId == chat.chatId }.map(\.name)
        let role = chat.chatId == project.coordinatorChatId ? "Coordinator" : leads.isEmpty ? nil : "Leads \(leads.joined(separator: ", "))"
        let area = chat.areaId.flatMap { id in project.areas.first { $0.id == id }?.name }
        let starter = chat.startedBy.map { "Started by \(title(ofChatId: $0, in: project))" }
        let line = [role, area, starter].compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    // Agents its chats started outside it, with the reasons they gave: never quietly (Peter, 24 November 2026).
    @ViewBuilder
    private func outsideSection(_ project: ProjectDefinition) -> some View {
        if let outside = project.outsideStarts, !outside.isEmpty {
            Section {
                ForEach(outside) { start in
                    Button { ProjectChatTitles.open(start.chatId) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(titles[start.chatId] ?? "An agent's chat")
                                .font(.ripul(.body))
                                .foregroundStyle(.ripul(.text))
                                .lineLimit(1)
                            Text("\(title(ofChatId: start.parentChatId, in: project)): \(start.reason)")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .lineLimit(3)
                        }
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("ProjectDetail.startedOutside")
                }
            } header: {
                RipulSectionHeader { Text("Started outside") }
            } footer: {
                RipulSectionFooter { Text("Agents its chats started for side jobs, with the reasons they gave.") }
            }
            .ripulThemedListRows()
        }
    }

    // What the project has recorded.
    private func recordsSection(_ project: ProjectDefinition) -> some View {
        Section(themed: "Records") {
            NavigationLink {
                BugsProjectDetailHost(projectId: project.id)
            } label: {
                LabeledContent("Bugs", value: project.bugs.map(String.init) ?? "")
                    .font(.ripul(.body))
            }
            .uiKitIdentifier("ProjectDetail.bugs")
            NavigationLink {
                DecisionListView(projectId: project.id) { decision in
                    guard !project.isMember else { return }
                    if decision.sourceQuestionId != nil { PendingQuestionStore.shared.openSource(of: decision) }
                    else if let chatId = decision.sourceChatId { ProjectChatTitles.open(chatId) }
                }
                    .navigationTitle("Decisions")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent("Decisions", value: "\(project.decisions)")
                    .font(.ripul(.body))
            }
            .uiKitIdentifier("ProjectDetail.decisions")
            NavigationLink {
                QuestionListView(project: project.name, load: project.isMember ? { [projectId = project.id] filter, before in
                    await PendingQuestionStore.shared.projectQuestions(projectId, filter: filter, before: before)
                } : nil) { item in
                    // A member opens only a card waiting on them.
                    if !project.isMember || (item.isOpen && item.askedOfYou == true) { WaitingOnYouCentre.shared.openListed(item) }
                }
                    .navigationTitle("Questions")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent("Questions", value: "\(project.questions)")
                    .font(.ripul(.body))
            }
            .uiKitIdentifier("ProjectDetail.questions")
            // Its artefacts, drawn as the card's Artefacts tab draws them.
            NavigationLink {
                ScrollView {
                    ProjectArtefactsTab(projectId: project.id, isMember: project.isMember, source: chats,
                                        chatTitle: { [titles] id in titles[id] ?? chats?.listedTitle(id) }, refreshes: 0,
                                        changed: { Task { await load() } })
                        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(16)
                }
                .scrollEdgeEffectHidden(true, for: .all)
                .background(.ripul(.surfaceSunken))
                .navigationTitle("Artefacts")
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent("Artefacts", value: artefactCount.map(String.init) ?? "")
                    .font(.ripul(.body))
            }
            .uiKitIdentifier("ProjectDetail.artefacts")
        }
        .ripulThemedListRows()
    }

    private func takeOut(_ chat: ProjectChat) async {
        if case .failure(let error) = await PendingQuestionStore.shared.removeChat(chat.chatId, from: projectId) {
            problem = error.message
        } else {
            problem = nil
        }
        await load()
    }

    private func setArea(_ areaId: String?, for chat: ProjectChat) async {
        if case .failure(let error) = await PendingQuestionStore.shared.addChat(chat.chatId, to: projectId, areaId: areaId) {
            problem = error.message
        } else {
            problem = nil
        }
        await load()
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
struct ProjectBriefSheet: View {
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

    init(project: ProjectDefinition, done: @escaping (ProjectDefinition?) -> Void) {
        self.project = project
        self.done = done
        _name = State(initialValue: project.name)
        _goal = State(initialValue: project.goal ?? "")
        _words = State(initialValue: project.words ?? "")
        _doneWhen = State(initialValue: project.doneWhen ?? "")
        _rules = State(initialValue: project.rules.joined(separator: "\n"))
        _keepsStartedAgents = State(initialValue: project.keepsStartedAgents ?? false)
    }

    var body: some View {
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
struct ProjectAreaSheet: View {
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

    init(projectId: String, area: ProjectArea?, chats: [ProjectChat], titles: [String: String], done: @escaping (Bool) -> Void) {
        self.projectId = projectId
        self.area = area
        self.chats = chats
        self.titles = titles
        self.done = done
        _name = State(initialValue: area?.name ?? "")
        _lead = State(initialValue: area?.leadChatId ?? "")
    }

    var body: some View {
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
struct AddChatsSheet: View {
    let projectId: String
    let areas: [ProjectArea]
    let source: ProjectChatsSource
    let inProject: Set<String>
    let done: (Bool) -> Void
    @State private var picked: [String] = []
    @State private var areaId = ""
    @State private var saving = false
    @State private var failure: String?
    /// The list's callbacks behind one reference, so its rows are not drawn again on each of this sheet's renders.
    @State private var actions = RipulSessionsViewActions()

    var body: some View {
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
