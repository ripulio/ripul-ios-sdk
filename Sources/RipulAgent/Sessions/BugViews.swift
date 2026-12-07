#if os(iOS)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Reusable list of bugs (`BugsScreen` when `embedded == false`, or a project's Bugs tab when `embedded == true`).
@available(iOS 26.0, *)
public struct BugListView: View {
    public let projectId: String?
    public let embedded: Bool
    public let reloadToken: Int
    public let onOpenBug: (ProjectBug) -> Void
    public var onChanged: (() -> Void)? = nil

    @State private var page: BugListPage?
    @State private var loading = true
    @State private var failed = false
    @State private var statusFilter = "active"
    @State private var severityFilter: String? = nil
    @State private var selectedProject: String?
    @State private var search = ""
    @State private var creating = false
    @State private var generation = 0

    public init(projectId: String? = nil, embedded: Bool = false, reloadToken: Int = 0,
                onOpenBug: @escaping (ProjectBug) -> Void, onChanged: (() -> Void)? = nil) {
        self.projectId = projectId
        self.embedded = embedded
        self.reloadToken = reloadToken
        self.onOpenBug = onOpenBug
        self.onChanged = onChanged
        _selectedProject = State(initialValue: projectId)
    }

    private var activeFilter: BugFilter {
        BugFilter(project: projectId ?? selectedProject, status: statusFilter, severity: severityFilter, search: search)
    }

    public var body: some View {
        Group {
            if embedded {
                embeddedBody
            } else {
                standaloneBody
            }
        }
        .task(id: "\(activeFilter.hashValue)|\(reloadToken)") {
            await load()
        }
        .ripulSheet(isPresented: $creating, size: .form) {
            BugEditorSheet(projectId: projectId ?? (selectedProject == "none" ? nil : selectedProject)) { created in
                creating = false
                if let created {
                    Task { await load() }
                    onChanged?()
                    onOpenBug(created)
                }
            }
        }
        .uiKitIdentifier("BugListView")
    }

    private var standaloneBody: some View {
        List {
            Section {
                inlineSearch
                statusPills
                HStack(spacing: 12) {
                    if let projects = page?.projects, !projects.isEmpty, projectId == nil {
                        RipulMenu {
                            RipulPicker("Project", selection: $selectedProject) {
                                Text("All Projects").tag(String?.none)
                                Text("Standalone").tag(String?.some("none"))
                                ForEach(projects) { p in
                                    Text(p.name).tag(String?.some(p.id))
                                }
                            }
                        } label: {
                            Label(projectFilterLabel(projects), systemImage: "folder")
                                .font(.ripul(.subheadline, weight: selectedProject == nil ? nil : .semibold))
                                .foregroundStyle(selectedProject == nil ? .ripul(.textSecondary) : .ripul(.info))
                        }
                        .uiKitIdentifier("BugList.filter.project")
                    }
                    severityMenu
                    Spacer()
                }
            }
            .ripulThemedListRows()

            if failed {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("The bugs could not be read.", systemImage: "exclamationmark.triangle")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.warning))
                        Button("Try Again") { Task { await load() } }
                            .uiKitIdentifier("BugList.retry")
                    }
                }
                .ripulThemedListRows()
            } else if loading && page == nil {
                Section {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                .ripulThemedListRows()
            } else if let bugs = page?.bugs, bugs.isEmpty {
                Section {
                    Text(emptyText)
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                        .padding(.vertical, 8)
                }
                .ripulThemedListRows()
            } else if let bugs = page?.bugs {
                Section {
                    ForEach(bugs) { bug in
                        Button { onOpenBug(bug) } label: {
                            BugRow(bug: bug, showProject: projectId == nil)
                        }
                        .buttonStyle(.plain)
                        .uiKitIdentifier("BugList.row")
                    }
                }
                .ripulThemedListRows()
            }
        }
        .ripulThemedList()
        .ripulBottomBarScrollClearance(gap: 16)
        .refreshable { await load() }
        .dismissesKeyboardOnTapAway()
    }

    private var embeddedBody: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    inlineSearch
                    Button { creating = true } label: {
                        Label("New Bug", systemImage: "plus")
                            .font(.ripul(.subheadline, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("ProjectsHub.bugs.new")
                }
                statusPills
                HStack {
                    severityMenu
                    Spacer()
                }
            }
            .padding(14)

            Divider()

            if failed {
                ProjectNotice(text: "The bugs could not be read.") { Task { await load() } }
            } else if loading && page == nil {
                ProgressView().frame(maxWidth: .infinity).padding(16)
            } else if let bugs = page?.bugs, bugs.isEmpty {
                ProjectNotice(text: emptyText)
            } else if let bugs = page?.bugs {
                ForEach(bugs) { bug in
                    if bug.id != bugs.first?.id { Divider().padding(.leading, 16) }
                    Button { onOpenBug(bug) } label: {
                        BugRow(bug: bug, showProject: false)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("ProjectsHub.bug")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
        .uiKitIdentifier("ProjectsHub.bugs")
    }

    private var inlineSearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.ripulIcon(.subheadline))
                .foregroundStyle(.ripul(.textTertiary))
            TextField("Search B#, title, or fix", text: $search)
                .font(.ripul(.body))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .uiKitIdentifier("BugList.search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.ripul(.textTertiary))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var statusPills: some View {
        let counts = page?.counts
        let options: [(id: String, title: String)] = [
            ("active", counts.map { "Active (\($0.open + $0.inProgress + $0.fixed))" } ?? "Active"),
            ("open", counts.map { "Open (\($0.open))" } ?? "Open"),
            ("in_progress", counts.map { "In Progress (\($0.inProgress))" } ?? "In Progress"),
            ("fixed", counts.map { "Fixed (\($0.fixed))" } ?? "Fixed"),
            ("verified", counts.map { "Verified (\($0.verified))" } ?? "Verified"),
            ("all", counts.map { "All (\($0.total))" } ?? "All"),
        ]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(options, id: \.id) { opt in
                    let selected = statusFilter == opt.id
                    Button { statusFilter = opt.id } label: {
                        Text(opt.title)
                            .font(.ripul(.caption, weight: selected ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(selected ? Color.accentColor.opacity(0.16) : Color.ripul(.surfaceSunken), in: Capsule())
                            .foregroundStyle(selected ? Color.accentColor : Color.ripul(.textSecondary))
                    }
                    .buttonStyle(.plain)
                    .uiKitIdentifier("BugList.status.\(opt.id)")
                }
            }
        }
    }

    private var severityMenu: some View {
        RipulMenu {
            RipulPicker("Severity", selection: $severityFilter) {
                Text("Any Severity").tag(String?.none)
                ForEach(BugSeverity.allCases, id: \.self) { s in
                    Text(s.label).tag(String?.some(s.rawValue))
                }
            }
        } label: {
            Label(severityFilter.flatMap { BugSeverity(rawValue: $0)?.label } ?? "Any Severity", systemImage: "line.3.horizontal.decrease.circle")
                .font(.ripul(.subheadline, weight: severityFilter == nil ? nil : .semibold))
                .foregroundStyle(severityFilter == nil ? .ripul(.textSecondary) : .ripul(.info))
        }
        .uiKitIdentifier("BugList.filter.severity")
    }

    private func projectFilterLabel(_ projects: [BugProjectOption]) -> String {
        if selectedProject == "none" { return "Standalone" }
        if let selectedProject, let found = projects.first(where: { $0.id == selectedProject }) { return found.name }
        return "All Projects"
    }

    private var emptyText: String {
        if !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "No bugs match your search." }
        return statusFilter == "active" ? "No active bugs." : "No bugs found."
    }

    private func load() async {
        generation &+= 1
        let mine = generation
        loading = true
        let read = await PendingQuestionStore.shared.listBugs(activeFilter)
        guard mine == generation else { return }
        loading = false
        guard let read else { failed = true; return }
        failed = false
        page = read
    }
}

/// One row in a bug list.
@available(iOS 26.0, *)
public struct BugRow: View {
    public let bug: ProjectBug
    public var showProject = true

    public init(bug: ProjectBug, showProject: Bool = true) {
        self.bug = bug
        self.showProject = showProject
    }

    private var subtitle: String {
        var bits: [String] = []
        if showProject {
            bits.append(bug.projectName ?? "Standalone")
        }
        if let area = bug.areaName { bits.append(area) }
        if let assignee = bug.assigneeName { bits.append("assigned to \(assignee)") }
        if bug.reopenCount > 0 { bits.append("reopened ×\(bug.reopenCount)") }
        if bug.commentCount > 0 { bits.append("\(bug.commentCount) \(bug.commentCount == 1 ? "comment" : "comments")") }
        if bug.attachmentsTotal > 0 { bits.append("\(bug.attachmentsTotal) \(bug.attachmentsTotal == 1 ? "attachment" : "attachments")") }
        bits.append(ObservationRow.age(Date(timeIntervalSince1970: bug.updatedAt / 1000)))
        return bits.joined(separator: " · ")
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(bug.severity.color)
                .frame(width: 9, height: 9)
                .accessibilityLabel("\(bug.severity.label) severity")
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(bug.keyLabel)
                        .font(.ripul(.caption, weight: .semibold, family: .code))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.ripul(.surfaceSunken), in: Capsule())
                        .foregroundStyle(.ripul(.textSecondary))
                    Text(bug.title)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                        .strikethrough(bug.status == .verified || bug.status == .wontFix || bug.status == .duplicate)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Text(bug.status.label)
                        .font(.ripul(.caption, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(bug.status.color.opacity(0.14), in: Capsule())
                        .foregroundStyle(bug.status.color)
                }
                Text(subtitle)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(2)
            }
        }
        .opacity(bug.status.isClosed ? 0.65 : 1)
        .padding(.vertical, 2)
    }
}

/// Full detail, workflow actions, and chronological comment thread for a bug.
@available(iOS 26.0, *)
public struct BugDetailView: View {
    public let bugId: String
    public var onDeleted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.ripulBottomBarFrame) private var bottomBarFrame
    @State private var detailMaxY: CGFloat = 0
    @State private var bug: ProjectBug?
    @State private var comments: [BugComment] = []
    @State private var attachments: [BugAttachment] = []
    @State private var loading = true
    @State private var failed = false
    @State private var commentText = ""
    @State private var postingComment = false
    @State private var actionError: String?
    @State private var editing = false
    @State private var markingFixed = false
    @State private var confirmingDelete = false
    @State private var viewingAttachment: BugAttachment?
    @State private var pickedEvidence: [PhotosPickerItem] = []
    @State private var pickingEvidenceFiles = false
    @State private var uploadingEvidence = false
    @State private var composerPhotos: [PhotosPickerItem] = []
    @State private var composerStaged: [BugStagedAttachment] = []
    @State private var uploadProgress: String?
    @State private var selectedTab: BugDetailTab = .details
    @State private var followUpDraft = ""
    @State private var savingFollowUp = false
    @State private var followUpSavedNotice = false
    @State private var resolutionFixedInDraft = ""
    @State private var resolutionNoteDraft = ""
    @State private var savingResolution = false
    @State private var resolutionSavedNotice = false
    @State private var filingFollowUp = false
    @State private var filedFollowUpBug: ProjectBug?
    @State private var openedFollowUpBug: ProjectBug?

    public init(bugId: String, onDeleted: (() -> Void)? = nil) {
        self.bugId = bugId
        self.onDeleted = onDeleted
    }

    public var body: some View {
        Group {
            if let bug {
                detailScroll(bug)
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.ripul(.surfaceSunken))
            } else {
                VStack(spacing: 12) {
                    Text(failed ? "Could not load bug." : "Bug not found.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                    Button("Try Again") { Task { await load() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.ripul(.surfaceSunken))
            }
        }
        .navigationTitle(bug?.keyLabel ?? "Bug")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let bug {
                ToolbarItem(placement: .primaryAction) {
                    RipulMenu {
                        if bug.canEdit {
                            Button("Edit", systemImage: "pencil") { editing = true }
                        }
                        if bug.canTriage {
                            if bug.status != .wontFix {
                                Button("Won't Fix", systemImage: "minus.circle") {
                                    Task { await transition(to: .wontFix) }
                                }
                            }
                            if bug.status != .duplicate {
                                Button("Mark Duplicate", systemImage: "doc.on.doc") {
                                    Task { await transition(to: .duplicate) }
                                }
                            }
                            Divider()
                            Button("Delete Bug", systemImage: "trash", role: .destructive) {
                                confirmingDelete = true
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Bug Actions")
                    .uiKitIdentifier("BugDetail.menu")
                }
            }
        }
        .task(id: bugId) { await load() }
        .ripulSheet(isPresented: $editing, size: .form) {
            if let bug {
                BugEditorSheet(existing: bug) { updated in
                    editing = false
                    if let updated {
                        self.bug = updated
                        Task { await load() }
                    }
                }
            }
        }
        .ripulSheet(isPresented: $markingFixed, size: .form) {
            if let bug {
                MarkFixedSheet(bug: bug) { updated in
                    markingFixed = false
                    if let updated {
                        self.bug = updated
                        Task { await load() }
                    }
                }
            }
        }
        .alert("Delete \(bug?.keyLabel ?? "Bug")?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { Task { await performDelete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the bug and its comments permanently.")
        }
        .ripulSheet(item: $viewingAttachment) { attachment in
            BugAttachmentViewerSheet(attachment: attachment) {
                attachments.removeAll { $0.id == attachment.id }
            }
        }
        .ripulSheet(isPresented: $filingFollowUp, size: .form) {
            if let bug {
                BugEditorSheet(
                    projectId: bug.projectId,
                    areaId: bug.areaId,
                    initialTitle: "Follow-up to \(bug.keyLabel): ",
                    initialDescription: "Follow-up to \(bug.keyLabel) (\(bug.title)).\n\n"
                ) { created in
                    filingFollowUp = false
                    if let created {
                        filedFollowUpBug = created
                    }
                }
            }
        }
        .ripulSheet(item: $openedFollowUpBug) { followUp in
            NavigationStack {
                BugDetailView(bugId: followUp.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { openedFollowUpBug = nil }
                        }
                    }
            }
        }
        .fileImporter(
            isPresented: $pickingEvidenceFiles,
            allowedContentTypes: [.image, .movie, .video, .mpeg4Movie, .quickTimeMovie],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                Task { await addEvidence(fromURLs: urls) }
            }
        }
        .onChange(of: pickedEvidence) { _, items in
            guard !items.isEmpty else { return }
            pickedEvidence = []
            Task { await addEvidence(fromPhotos: items) }
        }
        .onChange(of: composerPhotos) { _, items in
            guard !items.isEmpty else { return }
            composerPhotos = []
            Task { await stageComposerPhotos(items) }
        }
        .onDisappear {
            for item in composerStaged { item.cleanupTempFile() }
        }
        .uiKitIdentifier("BugDetailView")
    }

    private func detailScroll(_ bug: ProjectBug) -> some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $selectedTab) {
                ForEach(BugDetailTab.allCases, id: \.self) { tab in
                    Text(tab.label).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
            .uiKitIdentifier("BugDetail.tabs")

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    headerCard(bug)
                    if let actionError {
                        Text(actionError)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.danger))
                            .padding(.horizontal, 4)
                    }
                    switch selectedTab {
                    case .details:
                        detailsTab(bug)
                    case .evidence:
                        evidenceTab(bug)
                    case .comments:
                        commentsCard
                    case .resolution:
                        resolutionTab(bug)
                    case .followUp:
                        followUpTab(bug)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 16 + (selectedTab == .comments ? 0 : BugDetailLayout.commentBarBottomClearance(detailMaxY: detailMaxY, bottomBarFrame: bottomBarFrame, gap: 16)))
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectHidden(true, for: .all)
            .refreshable { await load() }
        }
        .background(.ripul(.surfaceSunken))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selectedTab == .comments {
                commentBar
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { detailMaxY = $0 }
        .dismissesKeyboardOnTapAway()
    }

    private func headerCard(_ bug: ProjectBug) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(bug.keyLabel)
                    .font(.ripul(.caption, weight: .bold, family: .code))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.ripul(.surfaceSunken), in: Capsule())
                Label(bug.status.label, systemImage: bug.status.icon)
                    .font(.ripul(.caption, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(bug.status.color.opacity(0.14), in: Capsule())
                    .foregroundStyle(bug.status.color)
                Label(bug.severity.label, systemImage: "exclamationmark.circle.fill")
                    .font(.ripul(.caption, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(bug.severity.color.opacity(0.14), in: Capsule())
                    .foregroundStyle(bug.severity.color)
                if bug.reopenCount > 0 {
                    Text("Reopened ×\(bug.reopenCount)")
                        .font(.ripul(.caption, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.ripul(.warning).opacity(0.14), in: Capsule())
                        .foregroundStyle(.ripul(.warning))
                }
                Spacer()
            }

            Text(bug.title)
                .font(.ripul(.title3, weight: .bold))
                .foregroundStyle(.ripul(.text))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text(bug.projectName ?? "Standalone")
                if let area = bug.areaName {
                    Text("·")
                    Text(area)
                }
                Text("·")
                Text("Filed by \(bug.reportedByName)")
                if let chatId = bug.reportedByChatId, !bug.isMember {
                    Button { ProjectChatTitles.open(chatId) } label: {
                        Text("Open Chat")
                            .foregroundStyle(.ripul(.info))
                    }
                    .buttonStyle(.plain)
                }
            }
            .font(.ripul(.caption))
            .foregroundStyle(.ripul(.textSecondary))

            if let assignee = bug.assigneeName {
                Text("Assigned to \(assignee)")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            if let verifiedBy = bug.verifiedByName {
                Text("Verified by \(verifiedBy)")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.success))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func actionsBar(_ bug: ProjectBug) -> some View {
        HStack(spacing: 10) {
            if bug.canTriage && bug.status == .open {
                actionPill("Start Work", icon: "wrench.and.screwdriver", color: .ripul(.info)) {
                    Task { await transition(to: .inProgress) }
                }
            }
            if bug.canTriage && (bug.status == .open || bug.status == .inProgress) {
                actionPill("Mark Fixed…", icon: "checkmark.circle", color: .ripul(.warning)) {
                    markingFixed = true
                }
            }
            if bug.canVerify && bug.status == .fixed {
                actionPill("Verify Fix", icon: "checkmark.seal.fill", color: .ripul(.success)) {
                    Task { await transition(to: .verified) }
                }
            }
            if bug.canVerify && (bug.status == .fixed || bug.status.isClosed) {
                actionPill("Reopen", icon: "arrow.uturn.backward.circle", color: .ripul(.danger)) {
                    Task { await transition(to: .open) }
                }
            }
            Spacer()
        }
    }

    private func actionPill(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.ripul(.subheadline, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(color.opacity(0.14), in: Capsule())
                .foregroundStyle(color)
        }
        .buttonStyle(.plain)
        .uiKitIdentifier("BugDetail.action.\(title)")
    }

    private func detailsTab(_ bug: ProjectBug) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Description")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    Spacer()
                    if bug.canEdit {
                        Button("Edit") { editing = true }
                            .font(.ripul(.caption, weight: .semibold))
                            .uiKitIdentifier("BugDetail.editDetails")
                    }
                }
                if bug.description.isEmpty {
                    Text("No description yet.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                } else {
                    NativeChatMarkdownBody(content: bug.description)
                        .equatable()
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("Metadata")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))
                LabeledContent("Project", value: bug.projectName ?? "Standalone")
                    .font(.ripul(.subheadline))
                if let area = bug.areaName {
                    LabeledContent("Area", value: area)
                        .font(.ripul(.subheadline))
                }
                LabeledContent("Filed by", value: bug.reportedByName)
                    .font(.ripul(.subheadline))
                if let assignee = bug.assigneeName {
                    LabeledContent("Assignee", value: assignee)
                        .font(.ripul(.subheadline))
                }
                LabeledContent("Created", value: ObservationRow.age(Date(timeIntervalSince1970: bug.createdAt / 1000)))
                    .font(.ripul(.subheadline))
                LabeledContent("Updated", value: ObservationRow.age(Date(timeIntervalSince1970: bug.updatedAt / 1000)))
                    .font(.ripul(.subheadline))
                if let chatId = bug.reportedByChatId, !bug.isMember {
                    Button {
                        ProjectChatTitles.open(chatId)
                    } label: {
                        Label("Open Source Chat", systemImage: "bubble.left.and.bubble.right")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.info))
                    }
                    .buttonStyle(.plain)
                }
                if let labels = bug.labels, !labels.isEmpty {
                    Divider()
                    HStack(spacing: 6) {
                        ForEach(labels, id: \.self) { label in
                            Text(label)
                                .font(.ripul(.caption))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(.ripul(.surfaceSunken), in: Capsule())
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                }
                if let files = bug.files, !files.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Files")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                        ForEach(files, id: \.self) { file in
                            Text(file)
                                .font(.ripul(.caption, family: .code))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }
                    .textSelection(.enabled)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func evidenceTab(_ bug: ProjectBug) -> some View {
        let topLevel = attachments.filter { $0.commentId == nil }
        let fromComments = attachments.filter { $0.commentId != nil }
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Evidence (\(topLevel.count))")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    Spacer()
                    if uploadingEvidence {
                        ProgressView()
                            .controlSize(.small)
                        if let uploadProgress {
                            Text(uploadProgress)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    } else {
                        PhotosPicker(
                            selection: $pickedEvidence,
                            maxSelectionCount: 10,
                            matching: .any(of: [.images, .videos]),
                            photoLibrary: .shared()
                        ) {
                            Label("Photos", systemImage: "photo.on.rectangle.angled")
                                .font(.ripul(.caption, weight: .semibold))
                        }
                        .disabled(uploadingEvidence)
                        .uiKitIdentifier("BugDetail.addPhotos")

                        Button {
                            pickingEvidenceFiles = true
                        } label: {
                            Label("Files", systemImage: "folder")
                                .font(.ripul(.caption, weight: .semibold))
                        }
                        .disabled(uploadingEvidence)
                        .uiKitIdentifier("BugDetail.addFiles")
                    }
                }

                if topLevel.isEmpty {
                    Text("Attach screenshots or screen recordings.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                } else {
                    BugAttachmentStrip(attachments: topLevel, tileSize: 96) { attachment in
                        viewingAttachment = attachment
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if !fromComments.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("From Comments (\(fromComments.count))")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    BugAttachmentStrip(attachments: fromComments, tileSize: 84) { attachment in
                        viewingAttachment = attachment
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    private func resolutionTab(_ bug: ProjectBug) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if bug.canTriage {
                HStack(spacing: 10) {
                    if bug.status == .open {
                        actionPill("Start Work", icon: "wrench.and.screwdriver", color: .ripul(.info)) {
                            Task { await transition(to: .inProgress) }
                        }
                    }
                    if bug.status == .open || bug.status == .inProgress {
                        actionPill("Mark Fixed…", icon: "checkmark.circle", color: .ripul(.warning)) {
                            markingFixed = true
                        }
                    }
                    if bug.status != .wontFix {
                        actionPill("Won't Fix", icon: "minus.circle", color: .ripul(.textSecondary)) {
                            Task { await transition(to: .wontFix) }
                        }
                    }
                    Spacer()
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Resolution Details")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))

                if let fixedBy = bug.fixedByName {
                    let fixedWhen = bug.fixedAt.map { " · " + ObservationRow.age(Date(timeIntervalSince1970: $0 / 1000)) } ?? ""
                    LabeledContent("Fixed by", value: "\(fixedBy)\(fixedWhen)")
                        .font(.ripul(.subheadline))
                }
                if let duplicateOf = bug.duplicateOf {
                    LabeledContent("Duplicate of", value: duplicateOf)
                        .font(.ripul(.subheadline))
                }

                if bug.canTriage {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Fixed in (commit SHA, PR, or build)", text: $resolutionFixedInDraft)
                            .font(.ripul(.subheadline, family: .code))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .uiKitIdentifier("BugDetail.resolution.fixedIn")

                        TextField("Resolution summary (root cause & fix)", text: $resolutionNoteDraft, axis: .vertical)
                            .font(.ripul(.subheadline))
                            .lineLimit(3...8)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .uiKitIdentifier("BugDetail.resolution.summary")

                        HStack(spacing: 10) {
                            Button {
                                Task { await saveResolutionDetails() }
                            } label: {
                                if savingResolution {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text("Save Resolution")
                                        .font(.ripul(.caption, weight: .semibold))
                                }
                            }
                            .ripulProminentButtonStyle()
                            .disabled(savingResolution)
                            .uiKitIdentifier("BugDetail.resolution.save")

                            if resolutionSavedNotice {
                                Text("Saved")
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(.success))
                            }
                            Spacer()
                        }
                    }
                } else {
                    if let fixedIn = bug.fixedIn {
                        LabeledContent("Fixed In", value: fixedIn)
                            .font(.ripul(.subheadline))
                    }
                    if let resolution = bug.resolution, !resolution.isEmpty {
                        NativeChatMarkdownBody(content: resolution)
                            .equatable()
                            .fixedSize(horizontal: false, vertical: true)
                    } else if bug.fixedIn == nil {
                        Text("No resolution recorded yet.")
                            .font(.ripul(.subheadline))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func followUpTab(_ bug: ProjectBug) -> some View {
        let statusEvents = comments.filter(\.isStatusChange)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Verification & Reopen")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))

                if let verifiedBy = bug.verifiedByName {
                    let when = bug.verifiedAt.map { " · " + ObservationRow.age(Date(timeIntervalSince1970: $0 / 1000)) } ?? ""
                    Label("Verified by \(verifiedBy)\(when)", systemImage: "checkmark.seal.fill")
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.success))
                } else if bug.status == .fixed {
                    Text("Ready for verification.")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.warning))
                } else {
                    Text("Not yet ready to verify (currently \(bug.status.label)).")
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                }

                if bug.reopenCount > 0 {
                    Text("Reopened \(bug.reopenCount) \(bug.reopenCount == 1 ? "time" : "times")")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.warning))
                }

                HStack(spacing: 10) {
                    if bug.canVerify && bug.status == .fixed {
                        actionPill("Verify Fix", icon: "checkmark.seal.fill", color: .ripul(.success)) {
                            Task { await transition(to: .verified) }
                        }
                    }
                    if bug.canVerify && (bug.status == .fixed || bug.status.isClosed) {
                        actionPill("Reopen", icon: "arrow.uturn.backward.circle", color: .ripul(.danger)) {
                            Task { await transition(to: .open) }
                        }
                    }
                    Spacer()
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("Follow-up Notes")
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.textSecondary))

                TextField("Add follow-up checks, next steps, or verification notes…", text: $followUpDraft, axis: .vertical)
                    .font(.ripul(.subheadline))
                    .lineLimit(3...8)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .uiKitIdentifier("BugDetail.followUp.notes")

                HStack(spacing: 10) {
                    Button {
                        Task { await saveFollowUpNotes() }
                    } label: {
                        if savingFollowUp {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Save Notes")
                                .font(.ripul(.caption, weight: .semibold))
                        }
                    }
                    .ripulProminentButtonStyle()
                    .disabled(savingFollowUp)
                    .uiKitIdentifier("BugDetail.followUp.save")

                    if followUpSavedNotice {
                        Text("Saved")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.success))
                    }
                    Spacer()
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Linked Follow-up")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    Spacer()
                    Button {
                        filingFollowUp = true
                    } label: {
                        Label("File Follow-up Bug", systemImage: "plus.circle")
                            .font(.ripul(.caption, weight: .semibold))
                    }
                    .uiKitIdentifier("BugDetail.followUp.newBug")
                }

                if let filedFollowUpBug {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.ripul(.success))
                        Text("Filed \(filedFollowUpBug.keyLabel): \(filedFollowUpBug.title)")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(1)
                        Spacer()
                        Button("Open") { openedFollowUpBug = filedFollowUpBug }
                            .font(.ripul(.caption, weight: .semibold))
                    }
                } else {
                    Text("Need a separate task or regression tracked after \(bug.keyLabel)? File a linked follow-up bug in the same project.")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }

                if !statusEvents.isEmpty {
                    Divider()
                    Text("Status History")
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    ForEach(statusEvents) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(event.authorName)
                                .font(.ripul(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.text))
                            Text(event.body)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                            Spacer()
                            Text(ObservationRow.age(Date(timeIntervalSince1970: event.createdAt / 1000)))
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textTertiary))
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var commentsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Activity & Comments (\(comments.count))")
                .font(.ripul(.caption, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
            if comments.isEmpty {
                Text("No comments yet.")
                    .font(.ripul(.subheadline))
                    .foregroundStyle(.ripul(.textSecondary))
            } else {
                ForEach(comments) { c in
                    let commentAttachments = attachments.filter { $0.commentId == c.id }
                    if c.id != comments.first?.id { Divider() }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(c.authorName)
                                .font(.ripul(.caption, weight: .semibold))
                                .foregroundStyle(.ripul(.text))
                            if c.isAgent {
                                Text("Agent")
                                    .font(.ripul(.caption2, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.ripul(.info).opacity(0.14), in: Capsule())
                                    .foregroundStyle(.ripul(.info))
                            }
                            Spacer()
                            Text(ObservationRow.age(Date(timeIntervalSince1970: c.createdAt / 1000)))
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textTertiary))
                        }
                        if c.isStatusChange {
                            Text(c.body)
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .italic()
                        } else {
                            NativeChatMarkdownBody(content: c.body)
                                .equatable()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !commentAttachments.isEmpty {
                            BugAttachmentStrip(attachments: commentAttachments, tileSize: 68) { attachment in
                                viewingAttachment = attachment
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var canSendComment: Bool {
        !commentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !composerStaged.isEmpty
    }

    private var commentBarBottomClearance: CGFloat {
        BugDetailLayout.commentBarBottomClearance(detailMaxY: detailMaxY, bottomBarFrame: bottomBarFrame)
    }

    private var commentBar: some View {
        Group {
            if commentBarBottomClearance > 0 {
                commentBarContent
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ripul(.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(.ripul(.separator), lineWidth: 1)
                    )
                    .frame(maxWidth: 860)
                    .padding(.horizontal, 12)
                    .padding(.bottom, commentBarBottomClearance)
            } else {
                commentBarContent
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .top) { Divider() }
                    .background(.ripul(.surface))
            }
        }
    }

    private var commentBarContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !composerStaged.isEmpty {
                BugStagedStrip(items: composerStaged) { id in
                    if let idx = composerStaged.firstIndex(where: { $0.id == id }) {
                        composerStaged[idx].cleanupTempFile()
                        composerStaged.remove(at: idx)
                    }
                }
            }
            if postingComment, let uploadProgress {
                Text(uploadProgress)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            HStack(spacing: 8) {
                PhotosPicker(
                    selection: $composerPhotos,
                    maxSelectionCount: 10,
                    matching: .any(of: [.images, .videos]),
                    photoLibrary: .shared()
                ) {
                    Image(systemName: "photo.badge.plus")
                        .font(.ripulIcon(size: 22))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 34, height: 34)
                }
                .disabled(postingComment)
                .accessibilityLabel("Attach Photos or Videos")
                .uiKitIdentifier("BugDetail.attachCommentMedia")

                TextField("Add a comment…", text: $commentText, axis: .vertical)
                    .font(.ripul(.body))
                    .lineLimit(1...4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .uiKitIdentifier("BugDetail.commentField")
                Button {
                    Task { await postComment() }
                } label: {
                    if postingComment {
                        ProgressView()
                            .frame(width: 34, height: 34)
                    } else {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.ripulIcon(size: 28))
                            .foregroundStyle(canSendComment ? Color.accentColor : Color.ripul(.textTertiary))
                    }
                }
                .disabled(postingComment || !canSendComment)
                .accessibilityLabel("Send Comment")
                .uiKitIdentifier("BugDetail.sendComment")
            }
        }
    }

    private func load() async {
        loading = true
        let read = await PendingQuestionStore.shared.bugDetail(bugId)
        loading = false
        guard let read else { failed = true; return }
        failed = false
        bug = read.bug
        comments = read.comments
        attachments = read.attachments
        followUpDraft = read.bug.followUp ?? ""
        resolutionFixedInDraft = read.bug.fixedIn ?? ""
        resolutionNoteDraft = read.bug.resolution ?? ""
    }

    private func saveFollowUpNotes() async {
        savingFollowUp = true
        followUpSavedNotice = false
        actionError = nil
        let clean = followUpDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let res = await PendingQuestionStore.shared.updateBug(bugId, BugPatch(followUp: clean))
        savingFollowUp = false
        switch res {
        case .success(let updated):
            bug = updated
            followUpDraft = updated.followUp ?? ""
            followUpSavedNotice = true
        case .failure(let err):
            actionError = err.message
        }
    }

    private func saveResolutionDetails() async {
        savingResolution = true
        resolutionSavedNotice = false
        actionError = nil
        let cleanFixedIn = resolutionFixedInDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRes = resolutionNoteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let res = await PendingQuestionStore.shared.updateBug(
            bugId,
            BugPatch(fixedIn: cleanFixedIn, resolution: cleanRes)
        )
        savingResolution = false
        switch res {
        case .success(let updated):
            bug = updated
            resolutionFixedInDraft = updated.fixedIn ?? ""
            resolutionNoteDraft = updated.resolution ?? ""
            resolutionSavedNotice = true
        case .failure(let err):
            actionError = err.message
        }
    }

    private func transition(to status: BugStatus) async {
        actionError = nil
        let res = await PendingQuestionStore.shared.updateBug(bugId, BugPatch(status: status))
        switch res {
        case .success(let updated):
            bug = updated
            await load()
        case .failure(let err):
            actionError = err.message
        }
    }

    private func postComment() async {
        let trimmed = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !composerStaged.isEmpty else { return }
        postingComment = true
        actionError = nil
        uploadProgress = nil

        var targetCommentId: String?
        if !trimmed.isEmpty {
            let res = await PendingQuestionStore.shared.addBugComment(bugId, body: trimmed)
            switch res {
            case .success(let comment):
                commentText = ""
                comments.append(comment)
                targetCommentId = comment.id
            case .failure(let err):
                postingComment = false
                actionError = err.message
                return
            }
        }

        if !composerStaged.isEmpty {
            let staged = composerStaged
            let result = await BugMediaPickerLoader.upload(staged, to: bugId, commentId: targetCommentId) { idx, total in
                Task { @MainActor in
                    uploadProgress = "Uploading \(idx) of \(total)…"
                }
            }
            attachments.append(contentsOf: result.uploaded)
            let uploadedCount = result.uploaded.count
            if uploadedCount > 0 {
                let uploadedPrefix = Array(composerStaged.prefix(uploadedCount))
                for item in uploadedPrefix { item.cleanupTempFile() }
                composerStaged.removeFirst(min(uploadedCount, composerStaged.count))
            }
            if let errMsg = result.failedMessage {
                actionError = errMsg
            }
        }
        uploadProgress = nil
        postingComment = false
    }

    private func addEvidence(fromPhotos items: [PhotosPickerItem]) async {
        uploadingEvidence = true
        actionError = nil
        uploadProgress = "Preparing…"
        let loaded = await BugMediaPickerLoader.load(photos: items)
        if !loaded.errors.isEmpty && loaded.items.isEmpty {
            uploadingEvidence = false
            uploadProgress = nil
            actionError = loaded.errors.first
            return
        }
        let uploadResult = await BugMediaPickerLoader.upload(loaded.items, to: bugId) { idx, total in
            Task { @MainActor in
                uploadProgress = "\(idx)/\(total)"
            }
        }
        for item in loaded.items { item.cleanupTempFile() }
        attachments.append(contentsOf: uploadResult.uploaded)
        uploadingEvidence = false
        uploadProgress = nil
        if let errMsg = uploadResult.failedMessage ?? loaded.errors.first {
            actionError = errMsg
        }
    }

    private func addEvidence(fromURLs urls: [URL]) async {
        uploadingEvidence = true
        actionError = nil
        uploadProgress = "Preparing…"
        let loaded = await BugMediaPickerLoader.load(fileURLs: urls)
        if !loaded.errors.isEmpty && loaded.items.isEmpty {
            uploadingEvidence = false
            uploadProgress = nil
            actionError = loaded.errors.first
            return
        }
        let uploadResult = await BugMediaPickerLoader.upload(loaded.items, to: bugId) { idx, total in
            Task { @MainActor in
                uploadProgress = "\(idx)/\(total)"
            }
        }
        for item in loaded.items { item.cleanupTempFile() }
        attachments.append(contentsOf: uploadResult.uploaded)
        uploadingEvidence = false
        uploadProgress = nil
        if let errMsg = uploadResult.failedMessage ?? loaded.errors.first {
            actionError = errMsg
        }
    }

    private func stageComposerPhotos(_ items: [PhotosPickerItem]) async {
        actionError = nil
        let loaded = await BugMediaPickerLoader.load(photos: items)
        composerStaged.append(contentsOf: loaded.items)
        if let firstErr = loaded.errors.first {
            actionError = firstErr
        }
    }

    private func performDelete() async {
        let res = await PendingQuestionStore.shared.deleteBug(bugId)
        switch res {
        case .success:
            onDeleted?()
            dismiss()
        case .failure(let err):
            actionError = err.message
        }
    }
}

/// Sheet for filing a new bug or editing an existing one.
@available(iOS 26.0, *)
public struct BugEditorSheet: View {
    private let existing: ProjectBug?
    private let initialProjectId: String?
    private let done: (ProjectBug?) -> Void

    @State private var title: String
    @State private var description: String
    @State private var severity: BugSeverity
    @State private var projectId: String?
    @State private var areaId: String?
    @State private var labelsText: String
    @State private var projects: [ProjectSummary] = []
    @State private var areas: [ProjectArea] = []
    @State private var saving = false
    @State private var failure: String?
    @State private var lookAlikes: [ProjectBug] = []
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var pickingFiles = false
    @State private var stagedAttachments: [BugStagedAttachment] = []
    @State private var uploadProgress: String?
    @State private var createdBug: ProjectBug?

    public init(
        projectId: String? = nil,
        areaId: String? = nil,
        initialTitle: String = "",
        initialDescription: String = "",
        done: @escaping (ProjectBug?) -> Void
    ) {
        self.existing = nil
        self.initialProjectId = projectId
        self.done = done
        _title = State(initialValue: initialTitle)
        _description = State(initialValue: initialDescription)
        _severity = State(initialValue: .medium)
        _projectId = State(initialValue: projectId)
        _areaId = State(initialValue: areaId)
        _labelsText = State(initialValue: "")
    }

    public init(existing: ProjectBug, done: @escaping (ProjectBug?) -> Void) {
        self.existing = existing
        self.initialProjectId = existing.projectId
        self.done = done
        _title = State(initialValue: existing.title)
        _description = State(initialValue: existing.description)
        _severity = State(initialValue: existing.severity)
        _projectId = State(initialValue: existing.projectId)
        _areaId = State(initialValue: existing.areaId)
        _labelsText = State(initialValue: (existing.labels ?? []).joined(separator: ", "))
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Summary") {
                    TextField("What is broken?", text: $title)
                        .font(.ripul(.body))
                        .uiKitIdentifier("BugEditor.title")
                    RipulPicker("Severity", selection: $severity) {
                        ForEach(BugSeverity.allCases, id: \.self) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    .uiKitIdentifier("BugEditor.severity")
                }
                .ripulThemedListRows()

                Section(themed: "Details") {
                    TextField("Steps to reproduce, expected vs actual (Markdown)", text: $description, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(3...10)
                        .uiKitIdentifier("BugEditor.description")
                    if existing == nil || existing?.canTriage == true {
                        TextField("Labels (comma-separated)", text: $labelsText)
                            .font(.ripul(.body))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .uiKitIdentifier("BugEditor.labels")
                    }
                }
                .ripulThemedListRows()

                if existing == nil && !projects.isEmpty {
                    Section(themed: "Project") {
                        RipulPicker("Project", selection: $projectId) {
                            Text("Standalone").tag(String?.none)
                            ForEach(projects) { p in
                                Text(p.name).tag(String?.some(p.id))
                            }
                        }
                        if !areas.isEmpty {
                            RipulPicker("Area", selection: $areaId) {
                                Text("None").tag(String?.none)
                                ForEach(areas) { a in
                                    Text(a.name).tag(String?.some(a.id))
                                }
                            }
                        }
                    }
                    .ripulThemedListRows()
                } else if !areas.isEmpty && existing?.canTriage == true {
                    Section(themed: "Area") {
                        RipulPicker("Area", selection: $areaId) {
                            Text("None").tag(String?.none)
                            ForEach(areas) { a in
                                Text(a.name).tag(String?.some(a.id))
                            }
                        }
                    }
                    .ripulThemedListRows()
                }

                if existing == nil {
                    Section(themed: "Evidence (Photos & Videos)") {
                        HStack(spacing: 16) {
                            PhotosPicker(
                                selection: $pickedPhotos,
                                maxSelectionCount: 10,
                                matching: .any(of: [.images, .videos]),
                                photoLibrary: .shared()
                            ) {
                                Label("Add Photos / Videos", systemImage: "photo.on.rectangle.angled")
                            }
                            .disabled(saving)
                            .uiKitIdentifier("BugEditor.addPhotos")

                            Spacer()

                            Button {
                                pickingFiles = true
                            } label: {
                                Label("Files", systemImage: "folder")
                            }
                            .disabled(saving)
                            .uiKitIdentifier("BugEditor.addFiles")
                        }
                        if !stagedAttachments.isEmpty {
                            BugStagedStrip(items: stagedAttachments) { id in
                                if let idx = stagedAttachments.firstIndex(where: { $0.id == id }) {
                                    stagedAttachments[idx].cleanupTempFile()
                                    stagedAttachments.remove(at: idx)
                                }
                            }
                        }
                        if let uploadProgress {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(uploadProgress)
                                    .font(.ripul(.caption))
                                    .foregroundStyle(.ripul(.textSecondary))
                            }
                        }
                    }
                    .ripulThemedListRows()
                }

                if !lookAlikes.isEmpty {
                    Section(themed: "Similar Active Bugs") {
                        ForEach(lookAlikes) { match in
                            BugRow(bug: match, showProject: false)
                        }
                        Button("File Anyway") { save(force: true) }
                            .foregroundStyle(.ripul(.warning))
                            .disabled(saving)
                            .uiKitIdentifier("BugEditor.fileAnyway")
                    }
                    .ripulThemedListRows()
                }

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
            .navigationTitle(existing == nil ? "New Bug" : "Edit \(existing!.keyLabel)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(createdBug == nil ? "Cancel" : "Done") {
                        for item in stagedAttachments { item.cleanupTempFile() }
                        done(createdBug)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? (createdBug == nil ? "File" : "Retry Upload") : "Save") { save(force: false) }
                        .disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .uiKitIdentifier("BugEditor.save")
                }
            }
            .fileImporter(
                isPresented: $pickingFiles,
                allowedContentTypes: [.image, .movie, .video, .mpeg4Movie, .quickTimeMovie],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result, !urls.isEmpty {
                    Task {
                        let loaded = await BugMediaPickerLoader.load(fileURLs: urls)
                        stagedAttachments.append(contentsOf: loaded.items)
                        if let firstErr = loaded.errors.first {
                            failure = firstErr
                        }
                    }
                }
            }
            .onChange(of: pickedPhotos) { _, items in
                guard !items.isEmpty else { return }
                pickedPhotos = []
                Task {
                    let loaded = await BugMediaPickerLoader.load(photos: items)
                    stagedAttachments.append(contentsOf: loaded.items)
                    if let firstErr = loaded.errors.first {
                        failure = firstErr
                    }
                }
            }
            .task {
                if let list = await PendingQuestionStore.shared.projects() {
                    projects = list
                }
                await loadAreas(for: projectId)
            }
            .onChange(of: projectId) { _, newId in
                areaId = nil
                Task { await loadAreas(for: newId) }
            }
        }
        .dismissesKeyboardOnTapAway()
    }

    private func loadAreas(for id: String?) async {
        guard let id else { areas = []; return }
        areas = await PendingQuestionStore.shared.projectDefinition(id)?.areas ?? []
    }

    private func save(force: Bool) {
        saving = true
        failure = nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = labelsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty }
        Task {
            if let existing {
                let patch = existing.canTriage
                    ? BugPatch(title: cleanTitle, description: cleanDesc, severity: severity, areaId: areaId ?? "", labels: labels)
                    : BugPatch(title: cleanTitle, description: cleanDesc, severity: severity)
                let res = await PendingQuestionStore.shared.updateBug(existing.id, patch)
                saving = false
                switch res {
                case .success(let updated): done(updated)
                case .failure(let err): failure = err.message
                }
            } else {
                let targetBug: ProjectBug
                if let alreadyCreated = createdBug {
                    targetBug = alreadyCreated
                } else {
                    let input = BugCreateInput(
                        title: cleanTitle,
                        description: cleanDesc.isEmpty ? nil : cleanDesc,
                        severity: severity,
                        projectId: projectId,
                        areaId: areaId,
                        labels: labels.isEmpty ? nil : labels,
                        force: force ? true : nil
                    )
                    let res = await PendingQuestionStore.shared.createBug(input)
                    switch res {
                    case .success(let created):
                        targetBug = created
                        createdBug = created
                    case .failure(.lookAlike(let matches, let msg)):
                        saving = false
                        lookAlikes = matches
                        failure = msg
                        return
                    case .failure(.message(let msg)):
                        saving = false
                        failure = msg
                        return
                    }
                }

                if !stagedAttachments.isEmpty {
                    let result = await BugMediaPickerLoader.upload(stagedAttachments, to: targetBug.id) { idx, total in
                        Task { @MainActor in
                            uploadProgress = "Uploading \(idx) of \(total)…"
                        }
                    }
                    let uploadedCount = result.uploaded.count
                    if uploadedCount > 0 {
                        let uploadedPrefix = Array(stagedAttachments.prefix(uploadedCount))
                        for item in uploadedPrefix { item.cleanupTempFile() }
                        stagedAttachments.removeFirst(min(uploadedCount, stagedAttachments.count))
                    }
                    uploadProgress = nil
                    if let errMsg = result.failedMessage {
                        saving = false
                        failure = "\(targetBug.keyLabel) filed, but attachment upload failed: \(errMsg)"
                        return
                    }
                }
                saving = false
                done(targetBug)
            }
        }
    }
}

/// Sheet to mark a bug fixed with optional commit/build and resolution notes.
@available(iOS 26.0, *)
struct MarkFixedSheet: View {
    let bug: ProjectBug
    let done: (ProjectBug?) -> Void

    @State private var fixedIn = ""
    @State private var resolution = ""
    @State private var comment = ""
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section(themed: "Fix Details") {
                    TextField("Commit, PR, or build (optional)", text: $fixedIn)
                        .font(.ripul(.body))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .uiKitIdentifier("MarkFixed.fixedIn")
                    TextField("Short resolution summary (optional)", text: $resolution)
                        .font(.ripul(.body))
                        .uiKitIdentifier("MarkFixed.resolution")
                    TextField("Verification notes for testers (optional)", text: $comment, axis: .vertical)
                        .font(.ripul(.body))
                        .lineLimit(2...5)
                        .uiKitIdentifier("MarkFixed.comment")
                }
                .ripulThemedListRows()
                if let failure {
                    Section {
                        Text(failure).font(.ripul(.subheadline)).foregroundStyle(.ripul(.danger))
                    }
                    .ripulThemedListRows()
                }
            }
            .ripulThemedList()
            .navigationTitle("Mark \(bug.keyLabel) Fixed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Mark Fixed") { save() }
                        .disabled(saving)
                        .uiKitIdentifier("MarkFixed.save")
                }
            }
        }
        .dismissesKeyboardOnTapAway()
    }

    private func save() {
        saving = true
        failure = nil
        let fi = fixedIn.trimmingCharacters(in: .whitespacesAndNewlines)
        let resText = resolution.trimmingCharacters(in: .whitespacesAndNewlines)
        let cmt = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let patch = BugPatch(
                status: .fixed,
                fixedIn: fi.isEmpty ? nil : fi,
                resolution: resText.isEmpty ? nil : resText,
                comment: cmt.isEmpty ? nil : cmt
            )
            let result = await PendingQuestionStore.shared.updateBug(bug.id, patch)
            saving = false
            switch result {
            case .success(let updated): done(updated)
            case .failure(let err): failure = err.message
            }
        }
    }
}

/// Pushed from `ProjectDetailView`'s Records section inside its existing `NavigationStack`.
@available(iOS 26.0, *)
struct BugsProjectDetailHost: View {
    let projectId: String
    @State private var openedBug: ProjectBug?
    @State private var creating = false
    @State private var reload = 0

    var body: some View {
        BugListView(projectId: projectId, reloadToken: reload, onOpenBug: { openedBug = $0 })
            .navigationTitle("Bugs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { creating = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("New Bug")
                        .uiKitIdentifier("ProjectDetail.bugs.new")
                }
            }
            .navigationDestination(item: $openedBug) { bug in
                BugDetailView(bugId: bug.id) { reload += 1 }
            }
            .ripulSheet(isPresented: $creating, size: .form) {
                BugEditorSheet(projectId: projectId) { created in
                    creating = false
                    if let created {
                        reload += 1
                        openedBug = created
                    }
                }
            }
    }
}
#endif
