#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The Projects screen's views and a project's own page (Peter, 26 November 2026: "Rather than disclosures for projects I
/// want a drill down and full screen for a project also, can we have a similar list, thumbnail, large thumbnail view of
/// projects where the image is the image of the lead artefact for the project, or the user can set an icon from sf
/// symbols for the project image"). The screen itself is `ProjectsHubView` in ProjectScreens.swift, with the tabs a
/// project's page shows.

/// What a project's picture asks the host to draw: one of its artefacts' pictures, as the Artefacts screen draws it.
public struct ProjectPictureRequest: Hashable, Sendable {
    public let artefactId: String
    /// The revision its picture is taken of.
    public let revision: Int
    public let runtime: String?
    /// For a large card or a project's page: a sharper picture.
    public let large: Bool
}

/// A project's picture, filling the frame it is given: the SF Symbol its owner chose; else its artefact's picture, which
/// the host draws; else the Projects screen's own symbol.
@available(iOS 26.0, *)
struct ProjectPictureView: View {
    let project: ProjectSummary
    var large = false
    let source: ProjectChatsSource?
    var symbolSize: CGFloat = 28

    var body: some View {
        if let icon = project.icon {
            symbol(icon)
        } else if let picture = project.picture, picture.drawable, let draw = source?.picture {
            draw(ProjectPictureRequest(artefactId: picture.artefactId, revision: picture.revision, runtime: picture.runtime, large: large))
        } else {
            symbol(ProjectSymbols.fallback)
        }
    }

    private func symbol(_ name: String) -> some View {
        Rectangle()
            .fill(.tint.opacity(0.14))
            .overlay {
                Image(systemName: name)
                    .font(.ripulIcon(size: symbolSize))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
    }
}

/// What a project's tile and page say of it besides its name: its goal, its coordinator (D12), its team (D13) and its
/// counts.
@available(iOS 26.0, *)
struct ProjectLines: View {
    let project: ProjectSummary
    let chats: ProjectChatsSource
    /// How many lines of its goal show; nil for all of it.
    var goalLines: Int? = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let goal = project.goal {
                Text(goal)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(goalLines)
            }
            // Its coordinator, by the name this device's list gives it, else the server's.
            if let coordinator = project.coordinatorChatId {
                Label("Coordinator: \(chats.listedTitle(coordinator) ?? project.coordinatorTitle ?? "a chat of its own")",
                      systemImage: "person.crop.circle.badge.checkmark")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .uiKitIdentifier("ProjectsHub.project.coordinator")
            }
            // Its team: whose it is, for a member.
            if let team = project.teamName {
                Label(project.isMember ? "\(project.ownerName ?? "Someone")'s · \(team)" : "Shared with \(team)", systemImage: "person.2")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .uiKitIdentifier("ProjectsHub.project.team")
            }
            Text(Self.counts(project))
                .font(.ripul(.caption))
                .foregroundStyle(.ripul(.textSecondary))
        }
    }

    static func counts(_ project: ProjectSummary) -> String {
        var parts = ["\(project.decisions) decided", "\(project.chats) \(project.chats == 1 ? "chat" : "chats")"]
        if let bugs = project.openBugs, bugs > 0 { parts.append("\(bugs) open \(bugs == 1 ? "bug" : "bugs")") }
        if let open = project.openObservations, open > 0 { parts.append("\(open) open \(open == 1 ? "observation" : "observations")") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - The Projects screen's views

/// The account's projects in the view chosen in the top bar's switcher (`ProjectsHubView.layoutKey`): rows, small cards
/// two across on a phone, or large cards one across.
@available(iOS 26.0, *)
struct ProjectsCollection: View {
    let projects: [ProjectSummary]
    let chats: ProjectChatsSource
    let open: (ProjectSummary) -> Void
    let openBrief: (ProjectSummary) -> Void
    let choosePicture: (ProjectSummary) -> Void
    /// Chats were dropped on a project and joined it: its counts changed.
    let changed: () -> Void
    @AppStorage(ProjectsHubView.layoutKey) private var layout: RipulCollectionLayout = .grid
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if layout.showsPictures {
            let wide = horizontalSizeClass == .regular
            let spacing = layout.cardSpacing(wide: wide)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.cardMinimumWidth(wide: wide)), spacing: spacing.across, alignment: .top)],
                      alignment: .leading, spacing: spacing.down) {
                ForEach(projects) { tile($0) }
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(projects) { tile($0) }
            }
        }
    }

    private func tile(_ project: ProjectSummary) -> some View {
        ProjectTile(project: project, layout: layout, chats: chats, open: { open(project) }, openBrief: { openBrief(project) },
                    choosePicture: project.isMember ? nil : { choosePicture(project) }, chatsDropped: changed)
    }
}

/// A project on the Projects screen: a row with a small picture, or a card under its picture. It opens the project's
/// page; its menu opens its brief and changes its picture; a chat row dropped on it joins the project with its family
/// (D9; Peter, 24 November 2026: "drag and drop a chat row onto a project").
@available(iOS 26.0, *)
private struct ProjectTile: View {
    let project: ProjectSummary
    let layout: RipulCollectionLayout
    let chats: ProjectChatsSource
    let open: () -> Void
    let openBrief: () -> Void
    /// Its owner's; nil for a member of its team.
    let choosePicture: (() -> Void)?
    let chatsDropped: () -> Void
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// A chat row from the session list is over the tile.
    @State private var dropTargeted = false
    /// What the last drop did, or why it did not.
    @State private var dropNote: (text: String, failed: Bool)?

    private var wide: Bool { horizontalSizeClass == .regular }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: layout.showsPictures ? 14 : 16, style: .continuous) }

    var body: some View {
        Button(action: open) {
            if layout.showsPictures { card } else { row }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the project.")
        .contextMenu {
            Button("Open", systemImage: "arrow.up.forward.square", action: open)
            Button("Brief and Areas", systemImage: "info.circle", action: openBrief)
            if let choosePicture {
                Button("Change Picture…", systemImage: "photo", action: choosePicture)
            }
        }
        .overlay {
            if dropTargeted {
                shape.strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if let dropNote {
                Label(dropNote.text, systemImage: dropNote.failed ? "exclamationmark.triangle" : "checkmark.circle")
                    .font(.ripul(.caption))
                    .foregroundStyle(dropNote.failed ? .ripul(.warning) : .ripul(.success))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ripul(.surface), in: Capsule())
                    .padding(8)
                    .transition(.opacity)
                    .uiKitIdentifier("ProjectsHub.project.dropNote")
            }
        }
        .onDrop(of: project.isMember ? [] : Self.chatDropTypes, isTargeted: $dropTargeted) { providers in
            guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let payload = object as? NSString else { return }
                let text = payload as String
                Task { @MainActor in await addDropped(text) }
            }
            return true
        }
        .animation(.snappy, value: dropTargeted)
        .uiKitIdentifier("ProjectsHub.project")
    }

    /// A row: its picture small, its name, goal and counts.
    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            ProjectPictureView(project: project, source: chats, symbolSize: 22)
                .frame(width: 56, height: 56)
                // scroll-ok: single 56pt row thumbnail image frame
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name)
                    .font(.ripul(.headline))
                    .foregroundStyle(.ripul(.text))
                ProjectLines(project: project, chats: chats)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.ripulIcon(.subheadline, weight: .semibold))
                .foregroundStyle(.ripul(.textTertiary))
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ripul(.surface), in: shape)
        .contentShape(shape)
    }

    /// A card: its picture, then its name and, large, its goal and counts.
    private var card: some View {
        let large = layout == .large
        return VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(RipulCollectionLayout.pictureAspect(wide: wide), contentMode: .fit)
                .overlay { ProjectPictureView(project: project, large: large, source: chats, symbolSize: large ? 48 : 30) }
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.ripul(.text).opacity(0.08), lineWidth: 1) }
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(large ? .ripul(.headline) : .ripul(.footnote, weight: .medium))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(1)
                if large {
                    ProjectLines(project: project, chats: chats)
                } else {
                    Text(ProjectLines.counts(project))
                        .font(.ripul(.caption2))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
    }

    /// What a dragged session row carries (`SessionFamilies.dragPayload`): its text, named by every type it may come as.
    private static let chatDropTypes: [UTType] = [.utf8PlainText, .plainText, .text]

    /// Put the chats a dropped row carries in this project, each with its family (D9). One already in it is left as it
    /// is; one in another project moves, as a chat is in one project at a time (D2).
    private func addDropped(_ payload: String) async {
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
        withAnimation(.snappy) {
            if let failure {
                dropNote = (failure, true)
            } else if added.isEmpty {
                dropNote = (dropped.count == 1 ? "That chat is already in this project." : "Those chats are already in this project.", false)
            } else {
                let what = added.count == 1 ? "Added “\(added[0])”" : "Added \(added.count) chats"
                dropNote = (what + (bringsFamily ? ", with the chats it started." : "."), false)
            }
        }
        if !added.isEmpty { chatsDropped() }
        // A success says so for a moment; a failure stays until the next drop.
        if failure == nil {
            let shown = dropNote?.text
            try? await Task.sleep(for: .seconds(4))
            if dropNote?.text == shown { withAnimation(.snappy) { dropNote = nil } }
        }
    }
}

// MARK: - A project's page

/// A project's own page, opened from the Projects screen (Peter, 26 November 2026: "a drill down and full screen for a
/// project"): its picture, name, goal and counts, then its tabs (chats, questions, decisions, artefacts, progress) across
/// the whole page. Its brief and areas (`ProjectDetailView`) open from the bar, and its owner changes its picture from
/// the bar or by tapping it.
@available(iOS 26.0, *)
public struct ProjectPageView: View {
    @State private var project: ProjectSummary
    let chats: ProjectChatsSource
    let openBrief: () -> Void
    let onOpenBug: ((ProjectBug) -> Void)?
    /// Moved by a pull, so its tab reads again.
    @State private var refreshes = 0
    @State private var choosingPicture = false
    @State private var sheetBug: ProjectBug?
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var memory: ProjectsScreenMemory { .shared }

    public init(project: ProjectSummary, chats: ProjectChatsSource, openBrief: @escaping () -> Void,
                onOpenBug: ((ProjectBug) -> Void)? = nil) {
        _project = State(initialValue: project)
        self.chats = chats
        self.openBrief = openBrief
        self.onOpenBug = onOpenBug
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                header
                tabBar
                tabContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(16)
            // A wide window keeps the page to a readable width.
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .scrollEdgeEffectHidden(true, for: .all)
        .background(.ripul(.surfaceSunken))
        .navigationTitle(project.name)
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
        .refreshable {
            await reload()
            refreshes += 1
        }
        .ripulSheet(isPresented: $choosingPicture) {
            ProjectPictureSheet(project: project, source: chats) { changed in
                choosingPicture = false
                if changed { Task { await reload() } }
            }
        }
        .ripulSheet(item: $sheetBug, size: .form) { bug in
            NavigationStack {
                BugDetailView(bugId: bug.id) { Task { await reload(); refreshes += 1 } }
            }
        }
        .uiKitIdentifier("ProjectPage")
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ProjectTab.allCases, id: \.self) { item in
                    let selected = tab.wrappedValue == item
                    let title: String = {
                        if item == .bugs, let count = project.openBugs, count > 0 {
                            return "\(item.label) (\(count))"
                        }
                        return item.label
                    }()
                    Button {
                        tab.wrappedValue = item
                    } label: {
                        Text(title)
                            .font(.ripul(.subheadline, weight: selected ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(selected ? Color.accentColor.opacity(0.16) : Color.ripul(.surface), in: Capsule())
                            .foregroundStyle(selected ? Color.accentColor : Color.ripul(.textSecondary))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .uiKitIdentifier("ProjectsHub.tabs")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { choosingPicture = true } label: {
                ProjectPictureView(project: project, large: true, source: chats, symbolSize: 56)
                    .frame(maxWidth: .infinity)
                    .frame(height: horizontalSizeClass == .regular ? 220 : 170)
                    // scroll-ok: single banner image frame
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.ripul(.text).opacity(0.08), lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .disabled(project.isMember)
            .accessibilityLabel("Picture")
            .accessibilityHint(project.isMember ? "" : "Changes the project's picture.")
            .uiKitIdentifier("ProjectPage.header.picture")
            Text(project.name)
                .font(.ripul(.title2, weight: .bold))
                .foregroundStyle(.ripul(.text))
            ProjectLines(project: project, chats: chats, goalLines: nil)
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab.wrappedValue {
        case .chats:
            ProjectChatsTab(projectId: project.id, isMember: project.isMember, source: chats, refreshes: refreshes,
                            changed: { Task { await reload() } })
        case .bugs:
            BugListView(projectId: project.id, embedded: true, reloadToken: refreshes,
                        onOpenBug: { bug in
                            if let onOpenBug { onOpenBug(bug) } else { sheetBug = bug }
                        },
                        onChanged: { Task { await reload() } })
        case .questions:
            ProjectQuestionsTab(projectId: project.id, projectName: project.name, isMember: project.isMember,
                                refreshes: refreshes, changed: { Task { await reload() } })
        case .decisions:
            ProjectDecisionsTab(projectId: project.id, canOpenChats: !project.isMember, refreshes: refreshes)
        case .artefacts:
            ProjectArtefactsTab(projectId: project.id, isMember: project.isMember, source: chats,
                                chatTitle: chats.listedTitle, refreshes: refreshes, changed: { Task { await reload() } })
        case .progress:
            ProjectProgressTab(projectId: project.id, isMember: project.isMember, source: chats, refreshes: refreshes,
                               changed: { Task { await reload() } })
        }
    }

    private var tab: Binding<ProjectTab> {
        Binding(get: { memory.tabs[project.id] ?? .chats }, set: { memory.tabs[project.id] = $0 })
    }

    /// The project as the list reads it now: its counts and picture.
    private func reload() async {
        guard let read = await PendingQuestionStore.shared.projects(),
              let fresh = read.first(where: { $0.id == project.id }) else { return }
        if fresh != project { project = fresh }
    }
}

// MARK: - Choosing a project's picture

/// A project's picture, chosen by its owner (Peter, 26 November 2026): its newest artefact, which it starts with, one of
/// its artefacts as its lead, or an SF Symbol, found by a search that also takes any symbol by its name.
@available(iOS 26.0, *)
struct ProjectPictureSheet: View {
    let project: ProjectSummary
    let source: ProjectChatsSource?
    /// Whether the picture changed.
    let done: (Bool) -> Void
    @State private var artefacts: [ProjectRecord]?
    /// The offered symbols this system draws.
    @State private var symbols: [String] = []
    @State private var search = ""
    @State private var saving = false
    @State private var problem: String?

    /// The artefact its owner chose as its lead, if any.
    private var lead: String? { project.icon == nil && project.picture?.chosen == true ? project.picture?.artefactId : nil }

    var body: some View {
        NavigationStack {
            List {
                artefactSection
                symbolSection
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
            .searchable(text: $search, prompt: "Search symbols")
            .navigationTitle("Picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { done(false) }
                        .uiKitIdentifier("ProjectPicture.cancel")
                }
            }
            .task {
                async let read = PendingQuestionStore.shared.projectArtefacts(project.id)
                async let drawn = Task.detached(priority: .userInitiated) {
                    ProjectSymbols.all.filter { UIImage(systemName: $0) != nil }
                }.value
                let (records, offered) = await (read, drawn)
                symbols = offered
                artefacts = (records?.artefacts ?? []).filter { !($0.detail?["runtime"] ?? "").hasPrefix("browser-extension") }
            }
        }
        .uiKitIdentifier("ProjectPicture")
    }

    private var artefactSection: some View {
        Section {
            choice(title: "Newest Artefact", line: "Follows the project's newest artefact.", chosen: project.icon == nil && lead == nil,
                   identifier: "ProjectPicture.newest") {
                save(ProjectPatch(icon: "", leadArtefactId: ""))
            } picture: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.ripulIcon(size: 20))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.tint.opacity(0.14))
            }
            if let artefacts {
                ForEach(artefacts, id: \.id) { record in
                    choice(title: record.title, line: nil, chosen: lead == record.id, identifier: "ProjectPicture.artefact") {
                        save(ProjectPatch(leadArtefactId: record.id))
                    } picture: {
                        if let draw = source?.picture {
                            draw(ProjectPictureRequest(artefactId: record.id, revision: record.detail?["revision"].flatMap(Int.init) ?? 1,
                                                       runtime: record.detail?["runtime"], large: false))
                        } else {
                            Image(systemName: "square.stack.3d.up")
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }
            }
        } header: {
            RipulSectionHeader { Text("Artefact") }
        } footer: {
            RipulSectionFooter { Text("Its picture is the top of the artefact's page, as the Artefacts screen shows it.") }
        }
        .ripulThemedListRows()
    }

    private var symbolSection: some View {
        let shown = ProjectSymbols.matching(search, in: symbols) { UIImage(systemName: $0) != nil }
        return Section {
            if shown.isEmpty, !symbols.isEmpty {
                Text("No symbol matches. Type a symbol's own name, such as “hammer.fill”.")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                ForEach(shown, id: \.self) { name in
                    Button { save(ProjectPatch(icon: name)) } label: { symbolTile(name, chosen: project.icon == name) }
                        .buttonStyle(.plain)
                        .disabled(saving)
                        .accessibilityLabel(name)
                        .accessibilityAddTraits(project.icon == name ? .isSelected : [])
                        .uiKitIdentifier("ProjectPicture.symbol")
                }
            }
            .padding(.vertical, 6)
        } header: {
            RipulSectionHeader { Text("Symbol") }
        }
        .ripulThemedListRows()
    }

    @ViewBuilder
    private func symbolTile(_ name: String, chosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if chosen {
            Image(systemName: name)
                .font(.ripulIcon(size: 22))
                .foregroundStyle(.tint)
                .frame(width: 52, height: 52)
                .background(.tint.opacity(0.22), in: shape)
                .overlay { shape.strokeBorder(.tint, lineWidth: 2) }
        } else {
            Image(systemName: name)
                .font(.ripulIcon(size: 22))
                .foregroundStyle(.ripul(.text))
                .frame(width: 52, height: 52)
                .background(.ripul(.surfaceSunken), in: shape)
        }
    }

    private func choice<Picture: View>(title: String, line: String?, chosen: Bool, identifier: String, action: @escaping () -> Void,
                                       @ViewBuilder picture: () -> Picture) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                picture()
                    .frame(width: 44, height: 44)
                    // scroll-ok: single 44pt sheet choice thumbnail
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.ripul(.body))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(1)
                    if let line {
                        Text(line)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
                Spacer(minLength: 0)
                if chosen {
                    Image(systemName: "checkmark")
                        .font(.ripulIcon(.body, weight: .semibold))
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(saving)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .uiKitIdentifier(identifier)
    }

    private func save(_ patch: ProjectPatch) {
        guard !saving else { return }
        saving = true
        Task {
            let result = await PendingQuestionStore.shared.updateProject(project.id, patch)
            saving = false
            switch result {
            case .success:
                done(true)
            case .failure(let error):
                problem = error.message
            }
        }
    }
}
#endif
