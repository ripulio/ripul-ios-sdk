#if os(iOS)
import SwiftUI

// MARK: - Shared Project Picture Host Slot

/// Renders a project's live artefact thumbnail (when provided by the host) or its
/// tinted SF Symbol fallback inside any CMS primitive `hostSlot` (`"project.picture"`).
@available(iOS 26.0, *)
private struct ProjectCmsPictureSlot: View {
    let params: [String: CmsJSON]
    let source: ProjectChatsSource?

    var body: some View {
        let artefactId = params.string("artefactId") ?? ""
        let revision = Int(params.string("revision") ?? "") ?? 1
        let runtime = params.string("runtime").flatMap { $0.isEmpty ? nil : $0 }
        let large = params.string("large") == "true"
        let icon = params.string("icon").flatMap { $0.isEmpty ? nil : $0 } ?? ProjectSymbols.fallback
        let symbolSize = CGFloat(Double(params.string("symbolSize") ?? "") ?? (large ? 48 : 28))
        let radius = CGFloat(Double(params.string("radius") ?? "") ?? 14)

        if !artefactId.isEmpty, let draw = source?.picture {
            draw(ProjectPictureRequest(artefactId: artefactId, revision: revision, runtime: runtime, large: large))
                // scroll-ok: single bounded project thumbnail image frame
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            CmsRoundedSurface(color: Color.accentColor.opacity(0.14), cornerRadius: radius)
                .overlay {
                    Image(systemName: icon)
                        .font(.ripulIcon(size: symbolSize))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
        }
    }
}

// MARK: - Projects Hub (`projects` CMS page)

/// CMS-backed Projects hub powered by the `ripul-app` `projects` page. Mirrors
/// `ProjectsHubView` across list, small thumbnail, and large thumbnail layouts,
/// preserving context menus, drag-and-drop chat addition, and live artefact pictures.
@available(iOS 26.0, *)
public struct RipulCmsProjectsHubView: View {
    let reloadToken: Int
    let chats: ProjectChatsSource
    let open: (ProjectSummary) -> Void
    let openDetails: (ProjectSummary) -> Void

    @ObservedObject private var config = RipulFirstPartyCms.shared
    @AppStorage(RipulCmsProjects.layoutKey) private var layout: RipulCollectionLayout = .grid
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var projects: [ProjectSummary] = []
    @State private var loading = true
    @State private var failed = false
    @State private var choosingPicture: ProjectSummary?
    @State private var dropNotes: [String: RipulCmsProjectsHubHostDataBuilder.DropNote] = [:]

    public init(
        reloadToken: Int = 0,
        chats: ProjectChatsSource,
        open: @escaping (ProjectSummary) -> Void,
        openDetails: @escaping (ProjectSummary) -> Void
    ) {
        self.reloadToken = reloadToken
        self.chats = chats
        self.open = open
        self.openDetails = openDetails
    }

    public var body: some View {
        let listedTitles = chats.listedTitlesByCanonicalKey()
        let hostData = RipulCmsProjectsHubHostDataBuilder.build(.init(
            projects: projects,
            layoutMode: layout.rawValue,
            isWide: horizontalSizeClass == .regular,
            loading: loading,
            failed: failed,
            dropNotes: dropNotes,
            listedTitle: { listedTitles[PendingQuestionStore.canonical($0)] }
        ))

        if let siteKey = config.siteKey, !siteKey.isEmpty {
            CmsPageView(
                cmsId: RipulFirstPartyCms.ripulAppCmsId,
                pageSlug: "projects",
                clientConfig: config.clientConfig(),
                visitorSiteKey: siteKey,
                edgeSwipeEnabled: false,
                themeSource: .host,
                authReady: true,
                reloadSignal: reloadToken,
                hostData: hostData,
                hostActionHandler: { name, params in
                    handleHostAction(name, params: params)
                },
                hostSlots: [
                    "project.picture": { params in
                        AnyView(ProjectCmsPictureSlot(params: params, source: chats))
                    },
                ],
                onHostRefresh: {
                    await load()
                },
                scrollPerfPath: "projects",
                managesNavigationTitle: false
            )
            .background(Color.ripul(.surfaceSunken).ignoresSafeArea())
            .task(id: reloadToken) { await load() }
            .ripulSheet(item: $choosingPicture) { project in
                ProjectPictureSheet(project: project, source: chats) { changed in
                    choosingPicture = nil
                    if changed { Task { await load() } }
                }
            }
            .uiKitIdentifier("ProjectsHub.cms")
        } else {
            RipulCmsUnavailableView(
                title: "Projects unavailable",
                message: "Configure RIPUL_BUGS_SITE_KEY to load Ripul Projects.",
                systemImage: "briefcase"
            )
        }
    }

    private func load() async {
        let read = await PendingQuestionStore.shared.projects()
        loading = false
        guard let read else { failed = true; return }
        failed = false
        if read != projects { projects = read }
    }

    private func handleHostAction(_ name: String, params: [String: CmsJSON]) {
        switch name {
        case "projects.open":
            guard let id = params.string("id"), let project = projects.first(where: { $0.id == id }) else { return }
            open(project)
        case "projects.openBrief":
            guard let id = params.string("id"), let project = projects.first(where: { $0.id == id }) else { return }
            openDetails(project)
        case "projects.changePicture":
            guard let id = params.string("id"), let project = projects.first(where: { $0.id == id }), !project.isMember else { return }
            choosingPicture = project
        case "projects.dropChat":
            guard let id = params.string("id"),
                  let payload = params.string("payload"), !payload.isEmpty,
                  let project = projects.first(where: { $0.id == id }), !project.isMember else { return }
            Task { await addDropped(payload, to: project) }
        case "projects.retry":
            Task { await load() }
        default:
            break
        }
    }

    private func addDropped(_ payload: String, to project: ProjectSummary) async {
        let rowIds = SessionFamilies.draggedSessionIds(payload)
        let sessions = chats.model.unifiedSessionsUnobserved
        let dropped = rowIds.compactMap { id in sessions.first { $0.id == id } }
        guard !dropped.isEmpty else { return }
        let members = Set((await PendingQuestionStore.shared.projectDefinition(project.id)?.chats ?? [])
            .map { UnifiedSession.canonicalKey($0.chatId) })
        var added: [String] = []
        var bringsFamily = false
        var failure: String?
        for session in dropped {
            let chatId = session.projectChatId
            guard !members.contains(UnifiedSession.canonicalKey(chatId)) else { continue }
            let family = chats.family(of: [chatId])
            switch await PendingQuestionStore.shared.addChat(chatId, to: project.id, areaId: nil, family: family, title: session.title) {
            case .success:
                added.append(session.title)
                if !family.isEmpty { bringsFamily = true }
            case .failure(let error):
                failure = error.message
            }
        }
        let nextNote: RipulCmsProjectsHubHostDataBuilder.DropNote
        if let failure {
            nextNote = .init(text: failure, failed: true)
        } else if added.isEmpty {
            nextNote = .init(text: dropped.count == 1 ? "That chat is already in this project." : "Those chats are already in this project.", failed: false)
        } else {
            let what = added.count == 1 ? "Added “\(added[0])”" : "Added \(added.count) chats"
            nextNote = .init(text: what + (bringsFamily ? ", with the chats it started." : "."), failed: false)
        }
        withAnimation(.snappy) { dropNotes[project.id] = nextNote }
        if !added.isEmpty { await load() }
        if !nextNote.failed {
            try? await Task.sleep(for: .seconds(4))
            if dropNotes[project.id] == nextNote {
                withAnimation(.snappy) { dropNotes[project.id] = nil }
            }
        }
    }
}

// MARK: - Project Page (`project_page` CMS page)

/// CMS-backed full project page powered by the `ripul-app` `project_page` page.
/// Renders the project banner, lines, horizontal capsule `pageTabs`, and generic
/// Chats / Artefacts / Progress sections while mounting genuinely live host
/// surfaces (Agents session list, shared Artefacts thumbnails, interactive
/// observations, and embedded CMS Bugs / Questions / Decisions tabs) via `hostSlot`.
@available(iOS 26.0, *)
public struct RipulCmsProjectPageView: View {
    @State private var project: ProjectSummary
    let chats: ProjectChatsSource
    let openBrief: () -> Void
    let onOpenBugId: ((String) -> Void)?

    @ObservedObject private var config = RipulFirstPartyCms.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openURL) private var openURL

    @State private var activeTab: ProjectTab = .chats
    @State private var refreshes = 0
    @State private var choosingPicture = false
    @State private var sheetBugId: SheetBugId?

    // Chats tab state
    @State private var definition: ProjectDefinition?
    @State private var chatsFailed = false
    @State private var addingChats = false
    @State private var sessionActions = RipulSessionsViewActions()
    @State private var takeOutFailure: String?
    @State private var startingCoordinator = false
    @State private var coordinatorFailure: String?

    // Artefacts tab state
    @State private var artefactRecords: [ProjectRecord]?
    @State private var artefactsTotal = 0
    @State private var artefactsFailed = false
    @State private var addingArtefact = false
    @State private var artefactsProblem: String?

    // Progress tab state
    @State private var progress: ProjectProgress?
    @State private var observations: [AgentBridge.RepoObservation]?
    @State private var progressFailed = false
    @State private var openObservationId: String?
    @State private var allMilestones = false
    @State private var allObservations = false
    @State private var allBuilds = false

    private struct SheetBugId: Identifiable { let id: String }

    public init(
        project: ProjectSummary,
        chats: ProjectChatsSource,
        openBrief: @escaping () -> Void,
        onOpenBugId: ((String) -> Void)? = nil
    ) {
        _project = State(initialValue: project)
        self.chats = chats
        self.openBrief = openBrief
        self.onOpenBugId = onOpenBugId
    }

    private var effectiveMember: Bool { project.isMember || definition?.isMember == true }

    public var body: some View {
        // Subscribe to session-list membership changes only while on the Chats tab so
        // remote chat arrivals never re-evaluate ProjectPage while scrolling Decisions/Bugs/etc.
        let _ = activeTab == .chats ? chats.model.unifiedSessionIdsRevision : 0
        let listedTitles = chats.listedTitlesByCanonicalKey()
        let lookupListedTitle: (String) -> String? = { listedTitles[PendingQuestionStore.canonical($0)] }
        let defChatTitles: [String: String] = Dictionary(
            (definition?.chats ?? []).compactMap { chat in chat.title.map { (chat.chatId, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let lookupChatTitle: (String) -> String? = { lookupListedTitle($0) ?? defChatTitles[$0] }
        let member = effectiveMember
        let lookupCanOpen: (String) -> Bool = { !member || lookupListedTitle($0) != nil }
        let missingChats: [ProjectChat] = {
            guard activeTab == .chats, let def = definition, chats.model.hasSettledChats else { return [] }
            return ProjectChatsSource.notListed(def.chats, listedCanonicalKeys: listedTitles, tabs: chats.bridge.tabsUnobserved)
        }()
        let outsideRows: [RipulCmsProjectPageHostDataBuilder.OutsideStartRow] = (definition?.outsideStarts ?? []).map { start in
            let title = lookupChatTitle(start.chatId) ?? start.title ?? "An agent's chat"
            let parent = lookupChatTitle(start.parentChatId) ?? start.parentTitle
            let subtitle = parent.map { "Started by \($0): \(start.reason)" } ?? start.reason
            return .init(id: start.id, chatId: start.chatId, title: title, subtitle: subtitle)
        }
        let obsFallbackRows: [RipulCmsProjectPageHostDataBuilder.ObservationFallbackRow]? = observations?.map { obs in
            var bits = [obs.category, obs.kindLabel]
            bits.insert(obs.repoKey.split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? obs.repoKey, at: 0)
            if obs.status != "open" { bits.append(obs.statusLabel) }
            if !obs.sightings.isEmpty { bits.append("seen \(obs.sightings.count + 1)×") }
            if let created = obs.createdAt { bits.append(RipulCmsProjects.relativeAge(created)) }
            return .init(id: obs.id, severity: obs.severity, title: obs.title, facts: bits.joined(separator: " · "))
        }
        let coordinatorCanOpen = definition?.coordinatorChatId.map(lookupCanOpen) == true
        let hostData = RipulCmsProjectPageHostDataBuilder.build(.init(
            project: project,
            isWide: horizontalSizeClass == .regular,
            listedTitle: lookupListedTitle,
            definition: definition,
            chatsFailed: chatsFailed,
            startingCoordinator: startingCoordinator,
            coordinatorFailure: coordinatorFailure,
            takeOutFailure: takeOutFailure,
            coordinatorCanOpen: coordinatorCanOpen,
            notListedChats: member ? [] : missingChats.map { .init(id: $0.chatId, title: $0.title ?? "A chat") },
            notSharedCount: member ? missingChats.count : 0,
            outsideStarts: outsideRows,
            artefacts: artefactRecords,
            artefactsTotal: artefactsTotal,
            artefactsFailed: artefactsFailed,
            artefactsProblem: artefactsProblem,
            artefactsHasHostList: chats.artefacts != nil,
            progress: progress,
            observations: obsFallbackRows,
            progressFailed: progressFailed,
            allMilestones: allMilestones,
            allObservations: allObservations,
            allBuilds: allBuilds,
            canOpenChat: lookupCanOpen
        ))

        Group {
            if let siteKey = config.siteKey, !siteKey.isEmpty {
                CmsPageView(
                    cmsId: RipulFirstPartyCms.ripulAppCmsId,
                    pageSlug: "project_page",
                    clientConfig: config.clientConfig(),
                    visitorSiteKey: siteKey,
                    edgeSwipeEnabled: false,
                    themeSource: .host,
                    authReady: true,
                    reloadSignal: refreshes,
                    hostData: hostData,
                    hostActionHandler: { name, params in
                        handleHostAction(name, params: params)
                    },
                    hostSlots: [
                        "project.picture": { params in
                            AnyView(ProjectCmsPictureSlot(params: params, source: chats))
                        },
                        "project.chatsList": { _ in
                            AnyView(chatsListSlotView)
                        },
                        "project.bugsTab": { _ in
                            AnyView(RipulCmsBugsListView(
                                projectId: project.id,
                                embedded: true,
                                reloadToken: refreshes,
                                onOpenBugId: { id in
                                    if let onOpenBugId { onOpenBugId(id) } else { sheetBugId = SheetBugId(id: id) }
                                }
                            ))
                        },
                        "project.questionsTab": { _ in
                            AnyView(RipulCmsQuestionsListView(
                                showFilterBar: false,
                                project: project.name,
                                isMember: project.isMember,
                                embedded: true,
                                reloadToken: refreshes,
                                load: project.isMember ? { [projectId = project.id] filter, before in
                                    await PendingQuestionStore.shared.projectQuestions(projectId, filter: filter, before: before)
                                } : nil,
                                onChanged: { Task { await reloadSummary() } },
                                select: { WaitingOnYouCentre.shared.openListed($0) }
                            )
                            .uiKitIdentifier("ProjectsHub.questions"))
                        },
                        "project.decisionsTab": { _ in
                            AnyView(RipulCmsDecisionsListView(
                                projectId: project.id,
                                canOpenChats: !project.isMember,
                                embedded: true,
                                reloadToken: refreshes
                            ) { decision in
                                if decision.sourceQuestionId != nil { PendingQuestionStore.shared.openSource(of: decision) }
                                else if let chatId = decision.sourceChatId { ProjectChatTitles.open(chatId) }
                            }
                            .uiKitIdentifier("ProjectsHub.decisions"))
                        },
                        "project.artefactsTab": { _ in
                            AnyView(artefactsHostSlotView)
                        },
                        "project.progressObservations": { _ in
                            AnyView(progressObservationsSlotView)
                        },
                    ],
                    onHostRefresh: {
                        await reloadAll()
                    },
                    scrollPerfPath: "project_page",
                    managesNavigationTitle: false,
                    hidesTopEdgeEffect: false
                )
            } else {
                RipulCmsUnavailableView(
                    title: "Project unavailable",
                    message: "Configure RIPUL_BUGS_SITE_KEY to load Ripul Projects.",
                    systemImage: "briefcase"
                )
            }
        }
        .background(Color.ripul(.surfaceSunken).ignoresSafeArea())
        .navigationTitle(project.name)
        .toolbar { ScreenHelpToolbar(key: "projects") }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if !project.isMember {
                ToolbarItem(placement: .primaryAction) {
                    Button { choosingPicture = true } label: { Image(systemName: "photo") }
                        .accessibilityLabel("Change Picture")
                        .uiKitIdentifier("ProjectPage.picture")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: openBrief) { Image(systemName: "info.circle") }
                    .accessibilityLabel("Brief and Areas")
                    .uiKitIdentifier("ProjectPage.brief")
            }
        }
        .task(id: project.id) {
            await loadChats()
        }
        .ripulSheet(isPresented: $choosingPicture) {
            ProjectPictureSheet(project: project, source: chats) { changed in
                choosingPicture = false
                if changed { Task { await reloadSummary() } }
            }
        }
        .ripulSheet(isPresented: $addingChats) {
            AddChatsSheet(
                projectId: project.id,
                areas: definition?.areas ?? [],
                source: chats,
                inProject: Set(definition?.chats.map(\.chatId) ?? [])
            ) { added in
                addingChats = false
                if added {
                    Task {
                        await loadChats()
                        await reloadSummary()
                    }
                }
            }
        }
        .ripulSheet(isPresented: $addingArtefact, size: .form) {
            AddArtefactSheet(projectId: project.id, inProject: Set((artefactRecords ?? []).map(\.id))) { added in
                addingArtefact = false
                if added {
                    artefactsProblem = nil
                    Task {
                        await loadArtefacts()
                        await reloadSummary()
                    }
                }
            }
        }
        .ripulSheet(item: $sheetBugId, size: .form) { item in
            NavigationStack {
                RipulCmsBugDetailView(bugId: item.id) {
                    Task {
                        await reloadSummary()
                        refreshes += 1
                    }
                }
            }
        }
        .uiKitIdentifier("ProjectPage.cms")
    }

    // MARK: Host Slot Views

    @ViewBuilder
    private var chatsListSlotView: some View {
        if let def = definition, !def.chats.isEmpty {
            let open = chats.open
            let member = effectiveMember
            let _ = sessionActions.update(
                onSelectSession: { _ in },
                onPickUnifiedSession: { session in open(session.id, session.machineId) },
                rowMenuAction: { session in member ? nil : takeOutAction(session, in: def) }
            )
            RipulSessionsView(
                bridge: chats.bridge,
                cache: chats.cache,
                tokenProvider: chats.tokenProvider,
                actions: sessionActions,
                model: chats.model,
                presentation: .only(chatIds: Set(def.chats.map(\.chatId)))
            )
            .equatable()
        }
    }

    @ViewBuilder
    private var artefactsHostSlotView: some View {
        if let records = artefactRecords, !records.isEmpty, let list = chats.artefacts {
            let member = project.isMember
            let items = records.map { rec in
                ProjectArtefact(
                    id: rec.id,
                    title: rec.title,
                    runtime: rec.detail?["runtime"],
                    revision: rec.detail?["revision"].flatMap(Int.init) ?? 1,
                    line: RipulCmsProjects.recordLine(rec, chatTitle: { chats.listedTitle($0) })
                )
            }
            list(ProjectArtefactsContent(
                items: items,
                takeOut: member ? nil : { unlinkArtefact($0) },
                usePicture: member ? nil : { useArtefactPicture($0) }
            ))
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var progressObservationsSlotView: some View {
        if let list = observations, !list.isEmpty {
            let shown = allObservations ? list : Array(list.prefix(RipulCmsProjectPageHostDataBuilder.progressPreviewLimit))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { observation in
                    ObservationRow(
                        observation: observation,
                        thisChatId: nil,
                        isOpen: Binding(
                            get: { openObservationId == observation.id },
                            set: { openObservationId = $0 ? observation.id : nil }
                        ),
                        onPatch: { patchObservation(observation.id, $0) },
                        onDelete: { deleteObservation(observation.id) },
                        onOpenChat: project.isMember ? nil : { chats.open($0, nil) },
                        showRepository: true,
                        readOnly: project.isMember
                    )
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .uiKitIdentifier("ProjectsHub.progress.observation")
                }
            }
        }
    }

    // MARK: Actions & Loading

    private func handleHostAction(_ name: String, params: [String: CmsJSON]) {
        switch name {
        case "project.selectTab":
            guard let raw = params.string("tab"), let next = ProjectTab(rawValue: raw) else { return }
            activeTab = next
            ProjectsScreenMemory.shared.tabs[project.id] = next
            switch next {
            case .chats:
                if definition == nil { Task { await loadChats() } }
            case .artefacts:
                if artefactRecords == nil { Task { await loadArtefacts() } }
            case .progress:
                if progress == nil || observations == nil { Task { await loadProgress() } }
            default:
                break
            }
        case "project.changePicture":
            if !project.isMember { choosingPicture = true }
        case "project.openChat":
            guard let chatId = params.string("chatId"), !chatId.isEmpty, canOpenChat(chatId) else { return }
            chats.open(chatId, nil)
        case "project.startCoordinator":
            guard !effectiveMember, let def = definition else { return }
            startCoordinator(def)
        case "project.addChats":
            if !effectiveMember, definition != nil { addingChats = true }
        case "project.retryChats":
            Task { await loadChats() }
        case "project.addArtefact":
            if !project.isMember { addingArtefact = true }
        case "project.createTriageBoard":
            Task { await createTriageBoard() }
        case "project.openArtefact":
            guard let id = params.string("id"), !id.isEmpty else { return }
            openArtefactPage(id)
        case "project.takeOutArtefact":
            guard !project.isMember, let id = params.string("id"), !id.isEmpty else { return }
            unlinkArtefact(id)
        case "project.retryArtefacts":
            Task { await loadArtefacts() }
        case "project.retryProgress":
            Task { await loadProgress() }
        case "project.showAllMilestones":
            withAnimation(.snappy) { allMilestones = true }
        case "project.showAllObservations":
            withAnimation(.snappy) { allObservations = true }
        case "project.showAllBuilds":
            withAnimation(.snappy) { allBuilds = true }
        default:
            break
        }
    }

    private func chatTitle(_ chatId: String) -> String? {
        chats.listedTitle(chatId) ?? definition?.chats.first(where: { $0.chatId == chatId })?.title
    }

    private func canOpenChat(_ chatId: String) -> Bool {
        !effectiveMember || chats.listedTitle(chatId) != nil
    }

    private func takeOutAction(_ session: UnifiedSession, in project: ProjectDefinition) -> RipulRowMenuAction? {
        let keys = Set((session.attentionKeys + [session.projectChatId]).map(UnifiedSession.canonicalKey))
        guard let chat = project.chats.first(where: { keys.contains(UnifiedSession.canonicalKey($0.chatId)) }) else { return nil }
        return RipulRowMenuAction(title: "Take Out of \(project.name)", systemImage: "minus.circle", destructive: true) {
            Task { await takeOutChat(chat.chatId) }
        }
    }

    private func takeOutChat(_ chatId: String) async {
        if case .failure(let error) = await PendingQuestionStore.shared.removeChat(chatId, from: project.id) {
            takeOutFailure = error.message
            return
        }
        takeOutFailure = nil
        await loadChats()
        await reloadSummary()
    }

    private func createTriageBoard() async {
        switch await PendingQuestionStore.shared.createProjectTriageBoard(project.id) {
        case .success(let newId):
            artefactsProblem = nil
            await loadArtefacts()
            await reloadSummary()
            openArtefactPage(newId)
        case .failure(let error):
            artefactsProblem = error.message
        }
    }

    private func startCoordinator(_ def: ProjectDefinition) {
        guard !startingCoordinator else { return }
        startingCoordinator = true
        coordinatorFailure = nil
        Task {
            let started = await ProjectCoordinator.start(
                projectId: def.id,
                projectName: def.name,
                chatIds: def.chats.map(\.chatId),
                source: chats
            )
            startingCoordinator = false
            if case .failure(let error) = started { coordinatorFailure = error.message }
            await loadChats()
            await reloadSummary()
        }
    }

    private func unlinkArtefact(_ id: String) {
        Task {
            if case .failure(let error) = await PendingQuestionStore.shared.unlinkArtefact(id, from: project.id) {
                artefactsProblem = error.message
                return
            }
            artefactsProblem = nil
            await loadArtefacts()
            await reloadSummary()
        }
    }

    private func useArtefactPicture(_ id: String) {
        Task {
            if case .failure(let error) = await PendingQuestionStore.shared.updateProject(project.id, ProjectPatch(leadArtefactId: id)) {
                artefactsProblem = error.message
                return
            }
            artefactsProblem = nil
            await reloadSummary()
        }
    }

    private func openArtefactPage(_ id: String) {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        guard let url = URL(string: "\(AgentConfiguration.defaultBaseURL.absoluteString)/popup#/artefacts/\(encoded)") else { return }
        if !RipulSecureConnection.open(url) { openURL(url) }
    }

    private func patchObservation(_ id: String, _ body: [String: Any]) {
        Task {
            await chats.bridge.patchObservation(chatId: nil, id: id, patch: body)
            await loadProgress()
            await reloadSummary()
        }
    }

    private func deleteObservation(_ id: String) {
        Task {
            await chats.bridge.deleteObservation(id: id)
            openObservationId = nil
            await loadProgress()
            await reloadSummary()
        }
    }

    private func reloadSummary() async {
        guard let read = await PendingQuestionStore.shared.projects(),
              let fresh = read.first(where: { $0.id == project.id }) else { return }
        if fresh != project { project = fresh }
    }

    private func reloadAll() async {
        await reloadSummary()
        refreshes += 1
        switch activeTab {
        case .chats: await loadChats()
        case .artefacts: await loadArtefacts()
        case .progress: await loadProgress()
        default: break
        }
    }

    private func loadChats() async {
        guard let read = await PendingQuestionStore.shared.projectDefinition(project.id) else {
            chatsFailed = definition == nil
            return
        }
        chatsFailed = false
        if read != definition { definition = read }
        guard !read.isMember else { return }
        await giveNames(read)
        if await bringFamilies(read) {
            if let again = await PendingQuestionStore.shared.projectDefinition(project.id), again != definition {
                definition = again
            }
            await reloadSummary()
        }
    }

    private func giveNames(_ def: ProjectDefinition) async {
        guard chats.model.hasSettledChats, !ProjectsScreenMemory.shared.namesGiven.contains(def.id) else { return }
        ProjectsScreenMemory.shared.namesGiven.insert(def.id)
        var known: [(String, String?)] = def.chats.map { ($0.chatId, $0.title) }
        for start in def.outsideStarts ?? [] {
            known.append((start.chatId, start.title))
            known.append((start.parentChatId, start.parentTitle))
        }
        var seen = Set<String>()
        let names = known.compactMap { chatId, kept -> ProjectChatName? in
            guard seen.insert(chatId).inserted,
                  let listed = chats.listedTitle(chatId)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !listed.isEmpty, listed != kept else { return nil }
            return ProjectChatName(chatId: chatId, title: listed)
        }
        _ = await PendingQuestionStore.shared.nameChats(names, in: def.id)
    }

    private func bringFamilies(_ def: ProjectDefinition) async -> Bool {
        guard chats.model.hasSettledChats else { return false }
        let members = Set(def.chats.map { UnifiedSession.canonicalKey($0.chatId) })
        let memory = ProjectsScreenMemory.shared
        let pending = def.chats.filter { !memory.familiesBrought.contains($0.chatId) }
        guard !pending.isEmpty else { return false }
        let index = chats.familyIndex()
        let titles = chats.listedTitlesByCanonicalKey()
        var joined = 0
        for chat in pending {
            memory.familiesBrought.insert(chat.chatId)
            guard !index.isEmpty else { continue }
            let missing = index.family(of: [chat.chatId]).filter { !members.contains(UnifiedSession.canonicalKey($0.chatId)) }
            guard !missing.isEmpty else { continue }
            joined += await PendingQuestionStore.shared.bringFamily(
                of: chat.chatId,
                in: project.id,
                family: missing,
                title: titles[PendingQuestionStore.canonical(chat.chatId)]
            ) ?? 0
        }
        return joined > 0
    }

    private func loadArtefacts() async {
        guard let read = await PendingQuestionStore.shared.projectArtefacts(project.id) else {
            artefactsFailed = artefactRecords == nil
            return
        }
        artefactsFailed = false
        if read.artefacts != artefactRecords { artefactRecords = read.artefacts }
        artefactsTotal = read.total
    }

    private func loadProgress() async {
        let bridge = chats.bridge
        async let readMilestones = PendingQuestionStore.shared.projectProgress(project.id)
        async let readObservations = bridge.listObservations(project: project.id)
        let (newMilestones, newObservations) = await (readMilestones, readObservations)
        guard let newMilestones, let newObservations else {
            progressFailed = progress == nil || observations == nil
            return
        }
        progressFailed = false
        if newMilestones != progress { progress = newMilestones }
        if newObservations != observations { observations = newObservations }
    }
}

// MARK: - Project Detail / Brief & Areas (`project_detail` CMS page — zero hostSlots)

/// CMS-backed Brief & Areas screen powered 100% by generic CMS primitives and
/// grouped `section` blocks on the `ripul-app` `project_detail` page (zero `hostSlot`s).
@available(iOS 26.0, *)
public struct RipulCmsProjectDetailView: View {
    let projectId: String
    let bridge: AgentBridge?
    let chats: ProjectChatsSource?

    @ObservedObject private var config = RipulFirstPartyCms.shared

    @State private var project: ProjectDefinition?
    @State private var failed = false
    @State private var titles: [String: String] = [:]
    @State private var editingBrief = false
    @State private var editingArea: ProjectArea?
    @State private var addingArea = false
    @State private var addingChats = false
    @State private var problem: String?
    @State private var startingCoordinator = false
    @State private var coordinatorFailure: String?
    @State private var teams: [ProjectTeamChoice]?
    @State private var pickingTeam = false
    @State private var sharingWith: ProjectTeamChoice?
    @State private var pickingAreaForChat: ProjectChat?
    @State private var artefactCount: Int?
    @State private var allChats = false
    @State private var pushedRecord: RecordDestination?

    private enum RecordDestination: String, Identifiable, Hashable {
        case bugs, decisions, questions, artefacts
        var id: String { rawValue }
    }

    public init(projectId: String, bridge: AgentBridge?, chats: ProjectChatsSource? = nil) {
        self.projectId = projectId
        self.bridge = bridge
        self.chats = chats
    }

    public var body: some View {
        let listedTitles = chats?.listedTitlesByCanonicalKey() ?? [:]
        let hostData = RipulCmsProjectDetailHostDataBuilder.build(.init(
            project: project,
            failed: failed,
            problem: problem,
            startingCoordinator: startingCoordinator,
            coordinatorFailure: coordinatorFailure,
            hasChatSource: chats != nil,
            teams: teams,
            artefactCount: artefactCount,
            allChats: allChats,
            chatTitle: { titles[$0] ?? listedTitles[PendingQuestionStore.canonical($0)] },
            canOpenChat: { chatId in
                guard let project else { return false }
                return !project.isMember || titles[chatId] != nil || listedTitles[PendingQuestionStore.canonical(chatId)] != nil
            }
        ))

        Group {
            if let siteKey = config.siteKey, !siteKey.isEmpty {
                CmsPageView(
                    cmsId: RipulFirstPartyCms.ripulAppCmsId,
                    pageSlug: "project_detail",
                    clientConfig: config.clientConfig(),
                    visitorSiteKey: siteKey,
                    edgeSwipeEnabled: false,
                    themeSource: .host,
                    authReady: true,
                    hostData: hostData,
                    hostActionHandler: { name, params in
                        handleHostAction(name, params: params)
                    },
                    onHostRefresh: {
                        await load()
                    },
                    scrollPerfPath: "project_detail",
                    managesNavigationTitle: false,
                    hidesTopEdgeEffect: false
                )
            } else {
                RipulCmsUnavailableView(
                    title: "Project details unavailable",
                    message: "Configure RIPUL_BUGS_SITE_KEY to load Ripul Projects.",
                    systemImage: "briefcase"
                )
            }
        }
        .background(Color.ripul(.surfaceSunken).ignoresSafeArea())
        .navigationTitle(project?.name ?? "Project")
        .toolbar { ScreenHelpToolbar(key: "projects") }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if project?.isMember != true {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editingBrief = true }
                        .disabled(project == nil)
                        .uiKitIdentifier("ProjectDetail.edit")
                }
            }
        }
        .ripulConfirmationDialog("Share with Team", isPresented: $pickingTeam, titleVisibility: .visible) {
            Button("Only You") { Task { await setTeam(nil) } }
            ForEach(teams ?? []) { team in
                Button(team.teamName) {
                    if team.teamId != project?.teamId { sharingWith = team }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .ripulConfirmationDialog(
            "Share \(project?.name ?? "the project") with \(sharingWith?.teamName ?? "the team")?",
            isPresented: Binding(get: { sharingWith != nil }, set: { if !$0 { sharingWith = nil } }),
            titleVisibility: .visible
        ) {
            Button("Share with \(sharingWith?.teamName ?? "the Team")") {
                if let team = sharingWith { Task { await setTeam(team.teamId) } }
                sharingWith = nil
            }
            Button("Cancel", role: .cancel) { sharingWith = nil }
        } message: {
            Text("Its members will read its decisions, questions, milestones, observations and artefacts. They see a chat only when it is shared with them.")
        }
        .ripulConfirmationDialog(
            "Assign Area",
            isPresented: Binding(get: { pickingAreaForChat != nil }, set: { if !$0 { pickingAreaForChat = nil } }),
            titleVisibility: .visible
        ) {
            Button("No Area") {
                if let chat = pickingAreaForChat { Task { await setArea(nil, for: chat) } }
                pickingAreaForChat = nil
            }
            ForEach(project?.areas ?? []) { area in
                Button(area.name) {
                    if let chat = pickingAreaForChat { Task { await setArea(area.id, for: chat) } }
                    pickingAreaForChat = nil
                }
            }
            Button("Cancel", role: .cancel) { pickingAreaForChat = nil }
        }
        .navigationDestination(item: $pushedRecord) { dest in
            recordDestinationView(dest)
        }
        .task(id: projectId) {
            titles = bridge.map(ProjectChatTitles.read) ?? [:]
            await load()
        }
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
                AddChatsSheet(
                    projectId: projectId,
                    areas: project?.areas ?? [],
                    source: chats,
                    inProject: Set(project?.chats.map(\.chatId) ?? [])
                ) { changed in
                    addingChats = false
                    if changed { Task { await load() } }
                }
            }
        }
        .uiKitIdentifier("ProjectDetail.cms")
    }

    @ViewBuilder
    private func recordDestinationView(_ dest: RecordDestination) -> some View {
        if let project {
            switch dest {
            case .bugs:
                RipulCmsBugsListView(projectId: project.id)
                    .navigationTitle("Bugs")
                    .toolbar { ScreenHelpToolbar(key: "bugs") }
                    .navigationBarTitleDisplayMode(.inline)
            case .decisions:
                DecisionListView(projectId: project.id, canOpenChats: !project.isMember) { decision in
                    guard !project.isMember else { return }
                    if decision.sourceQuestionId != nil { PendingQuestionStore.shared.openSource(of: decision) }
                    else if let chatId = decision.sourceChatId { ProjectChatTitles.open(chatId) }
                }
                .navigationTitle("Decisions")
                .toolbar { ScreenHelpToolbar(key: "projects") }
                .navigationBarTitleDisplayMode(.inline)
            case .questions:
                QuestionListView(project: project.name, isMember: project.isMember, load: project.isMember ? { [projectId = project.id] filter, before in
                    await PendingQuestionStore.shared.projectQuestions(projectId, filter: filter, before: before)
                } : nil) { item in
                    if !project.isMember || (item.isOpen && item.askedOfYou == true) { WaitingOnYouCentre.shared.openListed(item) }
                }
                .navigationTitle("Questions")
                .toolbar { ScreenHelpToolbar(key: "questions") }
                .navigationBarTitleDisplayMode(.inline)
            case .artefacts:
                ScrollView {
                    ProjectArtefactsTab(
                        projectId: project.id,
                        isMember: project.isMember,
                        source: chats,
                        chatTitle: { [titles] id in titles[id] ?? chats?.listedTitle(id) },
                        refreshes: 0,
                        changed: { Task { await load() } }
                    )
                    .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(16)
                }
                .scrollEdgeEffectHidden(true, for: .all)
                .background(.ripul(.surfaceSunken))
                .navigationTitle("Artefacts")
                .toolbar { ScreenHelpToolbar(key: "artefacts") }
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    private func handleHostAction(_ name: String, params: [String: CmsJSON]) {
        switch name {
        case "projectDetail.retry":
            Task { await load() }
        case "projectDetail.openCoordinator":
            guard let project, let chatId = project.coordinatorChatId,
                  !project.isMember || titles[chatId] != nil || chats?.listedTitle(chatId) != nil else { return }
            ProjectChatTitles.open(chatId)
        case "projectDetail.startCoordinator":
            guard let project, !project.isMember, let source = chats else { return }
            startCoordinator(project, source: source)
        case "projectDetail.chooseTeam":
            if project?.isMember != true, !(teams?.isEmpty ?? true) { pickingTeam = true }
        case "projectDetail.editArea":
            guard let project, !project.isMember,
                  let id = params.string("id"),
                  let area = project.areas.first(where: { $0.id == id }) else { return }
            editingArea = area
        case "projectDetail.addArea":
            if project?.isMember != true { addingArea = true }
        case "projectDetail.openChat":
            guard let chatId = params.string("id") ?? params.string("chatId"), !chatId.isEmpty else { return }
            if let project, project.isMember, titles[chatId] == nil, chats?.listedTitle(chatId) == nil { return }
            ProjectChatTitles.open(chatId)
        case "projectDetail.chooseChatArea":
            guard let project, !project.isMember,
                  let id = params.string("id"),
                  let chat = project.chats.first(where: { $0.chatId == id }) else { return }
            pickingAreaForChat = chat
        case "projectDetail.takeOutChat":
            guard let project, !project.isMember,
                  let id = params.string("id"),
                  let chat = project.chats.first(where: { $0.chatId == id }) else { return }
            Task { await takeOut(chat) }
        case "projectDetail.addChats":
            if chats != nil, project?.isMember != true { addingChats = true }
        case "projectDetail.showAllChats":
            withAnimation(.snappy) { allChats = true }
        case "projectDetail.openRecord":
            guard let raw = params.string("id"), let dest = RecordDestination(rawValue: raw) else { return }
            pushedRecord = dest
        default:
            break
        }
    }

    private func load() async {
        guard let read = await PendingQuestionStore.shared.projectDefinition(projectId) else {
            failed = project == nil
            return
        }
        failed = false
        if read != project { project = read }
        if !read.isMember, teams == nil { teams = await PendingQuestionStore.shared.myTeams() }
        if let count = await PendingQuestionStore.shared.projectArtefacts(projectId)?.total, count != artefactCount {
            artefactCount = count
        }
        if let chats {
            var known = titles
            for id in read.chats.map(\.chatId) + (read.outsideStarts ?? []).map(\.chatId) where known[id] == nil {
                if let listed = chats.listedTitle(id) { known[id] = listed }
            }
            if known != titles { titles = known }
        }
    }

    private func setTeam(_ teamId: String?) async {
        switch await PendingQuestionStore.shared.updateProject(projectId, ProjectPatch(teamId: teamId ?? "")) {
        case .success(let saved):
            problem = nil
            if saved != project { project = saved }
        case .failure(let error):
            problem = error.message
        }
    }

    private func startCoordinator(_ project: ProjectDefinition, source: ProjectChatsSource) {
        guard !startingCoordinator else { return }
        startingCoordinator = true
        coordinatorFailure = nil
        Task {
            let started = await ProjectCoordinator.start(
                projectId: project.id,
                projectName: project.name,
                chatIds: project.chats.map(\.chatId),
                source: source
            )
            startingCoordinator = false
            if case .failure(let error) = started { coordinatorFailure = error.message }
            await load()
        }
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
#endif
