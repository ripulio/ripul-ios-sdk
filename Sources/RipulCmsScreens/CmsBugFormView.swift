import SwiftUI
import RipulAgentCore
import RipulCmsUI
#if os(iOS)
import PhotosUI
import RipulThemeKit
import UniformTypeIdentifiers

/// Preserves saved bug confirmation state when rows recycle offscreen inside `NativeChatList`.
@MainActor
final class BugFormDraftCache {
    static let shared = BugFormDraftCache()
    private var savedBugs: [String: ProjectBug] = [:]

    func saved(for key: String) -> ProjectBug? {
        savedBugs[key]
    }

    func setSaved(_ bug: ProjectBug?, for key: String) {
        if let bug {
            savedBugs[key] = bug
        } else {
            savedBugs.removeValue(forKey: key)
        }
    }
}

/// Interactive inline bug report & edit form used both in chat `cms-block` cards
/// (`NativeMarkdownCmsBlockView`) and on CMS site pages (`CmsBugFormBlockView`).
@available(iOS 26.0, *)
struct CmsBugFormView: View {
    let form: CmsChatBugFormBlock
    var cacheKey: String? = nil
    var showCardHeader: Bool = false
    var isDesignMode: Bool = false

    @State private var projects: [ProjectSummary] = []
    @State private var areas: [ProjectArea] = []
    @State private var releaseSuggestions: [String] = []
    @State private var platformSuggestions: [String] = BugPlatformPresets.standard
    @State private var componentSuggestions: [String] = []
    @State private var reporterSuggestions: [String] = []
    @State private var labelSuggestions: [String] = []
    @State private var loadedBug: ProjectBug?
    @State private var existingAttachments: [BugAttachment] = []
    @State private var loadingInitial: Bool

    @State private var bugTitle: String
    @State private var description: String
    @State private var kind: BugKind
    @State private var severity: BugSeverity
    @State private var priority: BugPriority?
    @State private var status: BugStatus
    @State private var projectId: String?
    @State private var areaId: String?
    @State private var targetRelease: String
    @State private var platform: String
    @State private var component: String
    @State private var reportedBy: String
    @State private var repoKey: String
    @State private var labels: [String]
    @State private var files: [String]
    @State private var fixedIn: String
    @State private var resolution: String
    @State private var showMoreOptions = false

    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var pickingFiles = false
    @State private var stagedAttachments: [BugStagedAttachment] = []
    @State private var uploadProgress: String?

    @State private var saving = false
    @State private var failure: String?
    @State private var lookAlikes: [ProjectBug] = []
    @State private var savedBug: ProjectBug?
    @State private var openedBug: ProjectBug?

    init(form: CmsChatBugFormBlock, cacheKey: String? = nil, showCardHeader: Bool = false, isDesignMode: Bool = false) {
        self.form = form
        self.cacheKey = cacheKey
        self.showCardHeader = showCardHeader
        self.isDesignMode = isDesignMode

        let cachedSaved = cacheKey.flatMap { BugFormDraftCache.shared.saved(for: $0) }
        _savedBug = State(initialValue: cachedSaved)
        _loadedBug = State(initialValue: cachedSaved)
        _loadingInitial = State(initialValue: form.bugId != nil && cachedSaved == nil)
        _bugTitle = State(initialValue: form.bugTitle ?? "")
        _description = State(initialValue: form.description ?? "")
        _kind = State(initialValue: form.kind.flatMap(BugKind.init(rawValue:)) ?? .bug)
        _severity = State(initialValue: form.severity.flatMap(BugSeverity.init(rawValue:)) ?? .medium)
        _priority = State(initialValue: form.priority.flatMap(BugPriority.init(rawValue:)))
        _status = State(initialValue: form.status.flatMap(BugStatus.init(rawValue:)) ?? .open)
        _targetRelease = State(initialValue: form.targetRelease ?? "")
        _platform = State(initialValue: form.platform ?? "")
        _component = State(initialValue: form.component ?? "")
        _reportedBy = State(initialValue: form.reportedBy ?? "")
        _repoKey = State(initialValue: form.repoKey ?? "")
        _labels = State(initialValue: form.labels ?? [])
        _files = State(initialValue: form.files ?? [])
        _fixedIn = State(initialValue: form.fixedIn ?? "")
        _resolution = State(initialValue: form.resolution ?? "")
        let hasMore = !(form.targetRelease ?? "").isEmpty
            || !(form.platform ?? "").isEmpty
            || !(form.component ?? "").isEmpty
            || !(form.reportedBy ?? "").isEmpty
            || !(form.repoKey ?? "").isEmpty
            || !(form.labels ?? []).isEmpty
            || !(form.files ?? []).isEmpty
            || !(form.fixedIn ?? "").isEmpty
            || !(form.resolution ?? "").isEmpty
        _showMoreOptions = State(initialValue: hasMore || form.bugId != nil)
    }

    private var allowedStatuses: [BugStatus] {
        guard let loadedBug else { return BugStatus.allCases }
        return BugStatus.allowedTransitions(for: loadedBug)
    }

    private var isEditing: Bool {
        loadedBug != nil || form.bugId != nil
    }

    private var allowAttachments: Bool {
        form.allowAttachments ?? true
    }

    var body: some View {
        Group {
            if let savedBug {
                confirmedCard(savedBug)
            } else {
                formBody
            }
        }
        .task(id: form.bugId ?? "new") {
            await loadInitialData()
        }
        .onChange(of: projectId) { oldId, nextId in
            if oldId != nextId, loadedBug?.projectId != nextId {
                areaId = nil
            }
            Task {
                await loadAreas(for: nextId)
                await loadMetadataSuggestions(for: nextId)
            }
        }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            pickedPhotos = []
            Task {
                let loaded = await BugMediaPickerLoader.load(photos: items)
                stagedAttachments.append(contentsOf: loaded.items)
                if let err = loaded.errors.first {
                    failure = err
                }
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
                    if let err = loaded.errors.first {
                        failure = err
                    }
                }
            }
        }
        .onDisappear {
            for item in stagedAttachments { item.cleanupTempFile() }
        }
        .ripulSheet(item: $openedBug) { bug in
            NavigationStack {
                RipulCmsBugDetailView(bugId: bug.id)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { openedBug = nil }
                        }
                    }
            }
        }
    }

    private var formBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showCardHeader {
                VStack(alignment: .leading, spacing: 2) {
                    Label(form.title ?? (isEditing ? "Edit Bug" : "File a Bug"), systemImage: "ladybug")
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    if let subtitle = form.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }

            if loadingInitial {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading \(form.bugId ?? "bug")…")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                .padding(.vertical, 6)
            } else {
                BugKindSegmentedPicker(selection: $kind, disabled: saving || isDesignMode)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Title")
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    TextField("Summarize the issue…", text: $bugTitle, axis: .vertical)
                        .font(.ripul(.headline, weight: .semibold))
                        .lineLimit(1...3)
                        .disabled(saving || isDesignMode)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .uiKitIdentifier("CmsBugForm.title")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Description")
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    RipulMarkdownEditor(
                        text: $description,
                        placeholder: "Steps to reproduce, expected vs actual…",
                        minHeight: 110,
                        maxHeight: 260,
                        maxCharacters: 8000,
                        compact: true,
                        showTemplates: false,
                        isDisabled: saving || isDesignMode,
                        identifier: "CmsBugForm.description"
                    )
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if isEditing, allowedStatuses.count > 1 {
                            RipulMenu {
                                RipulPicker("Status", selection: $status) {
                                    ForEach(allowedStatuses, id: \.self) { st in
                                        Label(st.label, systemImage: st.icon).tag(st)
                                    }
                                }
                            } label: {
                                pickerPill(title: "Status", value: status.label, tint: status.color)
                            }
                            .disabled(saving || isDesignMode)
                        }

                        RipulMenu {
                            RipulPicker("Severity", selection: $severity) {
                                ForEach(BugSeverity.allCases, id: \.self) { sev in
                                    Text(sev.label).tag(sev)
                                }
                            }
                        } label: {
                            pickerPill(title: "Severity", value: severity.label, tint: severity.color)
                        }
                        .disabled(saving || isDesignMode)

                        RipulMenu {
                            RipulPicker("Priority", selection: $priority) {
                                Text("No Priority").tag(BugPriority?.none)
                                ForEach(BugPriority.allCases, id: \.self) { prio in
                                    Text(prio.label).tag(BugPriority?.some(prio))
                                }
                            }
                        } label: {
                            pickerPill(
                                title: "Priority",
                                value: priority?.label ?? "Priority",
                                tint: priority?.color ?? .ripul(.textSecondary)
                            )
                        }
                        .disabled(saving || isDesignMode)

                        if (!isEditing || loadedBug?.canTriage == true), !projects.isEmpty {
                            RipulMenu {
                                RipulPicker("Project", selection: $projectId) {
                                    Text("Standalone").tag(String?.none)
                                    ForEach(projects) { p in
                                        Text(p.name).tag(String?.some(p.id))
                                    }
                                }
                            } label: {
                                let name = projects.first(where: { $0.id == projectId })?.name ?? "Standalone"
                                pickerPill(title: "Project", value: name, tint: .ripul(.info))
                            }
                            .disabled(saving || isDesignMode)
                        }

                        if !areas.isEmpty {
                            RipulMenu {
                                RipulPicker("Area", selection: $areaId) {
                                    Text("None").tag(String?.none)
                                    ForEach(areas) { a in
                                        Text(a.name).tag(String?.some(a.id))
                                    }
                                }
                            } label: {
                                let areaName = areas.first(where: { $0.id == areaId })?.name ?? "None"
                                pickerPill(title: "Area", value: areaName, tint: .ripul(.textSecondary))
                            }
                            .disabled(saving || isDesignMode)
                        }
                    }
                }

                Button {
                    showMoreOptions.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text(showMoreOptions ? "Hide Details" : "Reported By, Release, Platform & Labels")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.textSecondary))
                        Image(systemName: showMoreOptions ? "chevron.up" : "chevron.down")
                            .font(.ripulIcon(size: 10, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                        Spacer()
                    }
                    .padding(.vertical, 2)
                }
                .buttonStyle(.plain)

                if showMoreOptions {
                    VStack(alignment: .leading, spacing: 10) {
                        BugLabeledTextField(
                            label: "Reported By",
                            placeholder: "e.g. George, Peter, Eden, customer",
                            text: $reportedBy,
                            icon: "person",
                            disabled: saving || isDesignMode,
                            suggestions: reporterSuggestions,
                            suggestionTint: Color.ripul(.textSecondary),
                            identifier: "CmsBugForm.reportedBy"
                        )

                        BugLabeledTextField(
                            label: "Target Release",
                            placeholder: "e.g. 3.1, 3.2",
                            text: $targetRelease,
                            icon: "shippingbox",
                            autocapitalization: .never,
                            disableAutocorrection: true,
                            disabled: saving || isDesignMode,
                            suggestions: releaseSuggestions,
                            suggestionTint: Color.accentColor,
                            identifier: "CmsBugForm.targetRelease"
                        )

                        BugLabeledTextField(
                            label: "Platform",
                            placeholder: "e.g. iOS, Android, Web",
                            text: $platform,
                            icon: "desktopcomputer",
                            disableAutocorrection: true,
                            disabled: saving || isDesignMode,
                            suggestions: platformSuggestions,
                            suggestionTint: Color.ripul(.info),
                            identifier: "CmsBugForm.platform"
                        )

                        BugLabeledTextField(
                            label: "Component",
                            placeholder: "e.g. Payroll, Calendar",
                            text: $component,
                            icon: "puzzlepiece",
                            disabled: saving || isDesignMode,
                            suggestions: componentSuggestions,
                            suggestionTint: Color.ripul(.textSecondary),
                            identifier: "CmsBugForm.component"
                        )

                        if !isEditing || loadedBug?.canTriage == true {
                            BugTagChipEditor(
                                label: "Labels",
                                placeholder: "Add label…",
                                items: $labels,
                                suggestions: labelSuggestions,
                                maxItems: 10,
                                maxLength: 40,
                                lowercase: true,
                                monospace: false,
                                icon: "tag",
                                disabled: saving || isDesignMode,
                                identifier: "CmsBugForm.labels"
                            )

                            BugLabeledTextField(
                                label: "Repository",
                                placeholder: "e.g. github.com/ripulio/ripul",
                                text: $repoKey,
                                icon: "chevron.left.forwardslash.chevron.right",
                                monospace: true,
                                autocapitalization: .never,
                                disableAutocorrection: true,
                                disabled: saving || isDesignMode,
                                identifier: "CmsBugForm.repoKey"
                            )

                            BugTagChipEditor(
                                label: "Linked Files",
                                placeholder: "Add file path…",
                                items: $files,
                                maxItems: 10,
                                maxLength: 300,
                                lowercase: false,
                                monospace: true,
                                icon: "doc.text",
                                disabled: saving || isDesignMode,
                                identifier: "CmsBugForm.files"
                            )
                        }

                        if isEditing, loadedBug?.canTriage == true {
                            BugLabeledTextField(
                                label: "Fixed In",
                                placeholder: "Commit SHA, PR, or build",
                                text: $fixedIn,
                                icon: "number",
                                monospace: true,
                                autocapitalization: .never,
                                disableAutocorrection: true,
                                disabled: saving || isDesignMode,
                                identifier: "CmsBugForm.fixedIn"
                            )
                            BugLabeledTextField(
                                label: "Resolution",
                                placeholder: "Short root cause & fix summary",
                                text: $resolution,
                                icon: "checkmark.circle",
                                disabled: saving || isDesignMode,
                                identifier: "CmsBugForm.resolution"
                            )
                        }
                    }
                }

                if allowAttachments {
                    HStack(spacing: 12) {
                        PhotosPicker(
                            selection: $pickedPhotos,
                            maxSelectionCount: 10,
                            matching: .any(of: [.images, .videos]),
                            photoLibrary: .shared()
                        ) {
                            Label("Photos / Videos", systemImage: "photo.on.rectangle.angled")
                                .font(.ripul(.caption, weight: .semibold))
                        }
                        .disabled(saving || isDesignMode)

                        Button {
                            pickingFiles = true
                        } label: {
                            Label("Files", systemImage: "folder")
                                .font(.ripul(.caption, weight: .semibold))
                        }
                        .disabled(saving || isDesignMode)

                        Spacer()
                        if !existingAttachments.isEmpty {
                            Text("\(existingAttachments.count) saved")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                    }

                    if !stagedAttachments.isEmpty {
                        BugStagedStrip(items: stagedAttachments) { id in
                            if let idx = stagedAttachments.firstIndex(where: { $0.id == id }) {
                                stagedAttachments[idx].cleanupTempFile()
                                stagedAttachments.remove(at: idx)
                            }
                        }
                    }
                }

                if !lookAlikes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Similar active bugs:")
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.warning))
                        ForEach(lookAlikes) { match in
                            Text("\(match.keyLabel): \(match.title)")
                                .font(.ripul(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                        }
                        Button("File Anyway") {
                            Task { await submit(force: true) }
                        }
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(.warning))
                        .disabled(saving)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.ripul(.warning).opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if let failure, lookAlikes.isEmpty {
                    Text(failure)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.danger))
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await submit(force: false) }
                    } label: {
                        HStack(spacing: 6) {
                            if saving { ProgressView().controlSize(.small) }
                            Text(saving ? (uploadProgress ?? "Saving…") : submitButtonTitle)
                                .font(.ripul(.subheadline, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .ripulProminentButtonStyle()
                    .disabled(saving || isDesignMode || bugTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .uiKitIdentifier("CmsBugForm.submit")
                }
            }
        }
    }

    private func confirmedCard(_ bug: ProjectBug) -> some View {
        let attCount = max(bug.attachmentsTotal, existingAttachments.count)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.ripul(.success))
                Text("\(bug.keyLabel) · \(bug.title)")
                    .font(.ripul(.subheadline, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Text(bug.resolvedKind.shortLabel)
                        .font(.ripul(.caption, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(bug.resolvedKind.color.opacity(0.14), in: Capsule())
                        .foregroundStyle(bug.resolvedKind.color)
                    Text(bug.status.label)
                        .font(.ripul(.caption, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(bug.status.color.opacity(0.14), in: Capsule())
                        .foregroundStyle(bug.status.color)
                    Text(bug.severity.label)
                        .font(.ripul(.caption, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(bug.severity.color.opacity(0.14), in: Capsule())
                        .foregroundStyle(bug.severity.color)
                    if let rel = bug.targetRelease {
                        Text(rel)
                            .font(.ripul(.caption, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ripul(.surface), in: Capsule())
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    if let plat = bug.platform {
                        Text(plat)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    if let reporter = bug.reportedBy, !reporter.isEmpty {
                        Text("Reported by \(reporter)")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    if let projectName = bug.projectName {
                        Text(projectName)
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                    if attCount > 0 {
                        Text("· \(attCount) \(attCount == 1 ? "attachment" : "attachments")")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.textSecondary))
                    }
                }
            }
            HStack(spacing: 12) {
                Button("Open \(bug.keyLabel)") {
                    openedBug = bug
                }
                .font(.ripul(.caption, weight: .semibold))
                Button("Edit") {
                    savedBug = nil
                    if let cacheKey { BugFormDraftCache.shared.setSaved(nil, for: cacheKey) }
                }
                .font(.ripul(.caption, weight: .semibold))
                if form.bugId == nil {
                    Button("File Another") {
                        resetForAnother()
                    }
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ripul(.surfaceSunken), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .uiKitIdentifier("CmsBugForm.confirmed")
    }

    private func pickerPill(title: String, value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.ripul(.caption, weight: .semibold))
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.ripulIcon(size: 10))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12), in: Capsule())
        .accessibilityLabel("\(title): \(value)")
    }

    private var submitButtonTitle: String {
        if let custom = form.submitLabel, !custom.isEmpty { return custom }
        if isEditing {
            if let num = loadedBug?.keyLabel { return "Save \(num)" }
            return "Save Changes"
        }
        return "File Bug"
    }

    private func loadInitialData() async {
        async let fetchedProjects = PendingQuestionStore.shared.projects()
        if let list = await fetchedProjects {
            projects = list
            if loadedBug == nil, let rawProj = form.project {
                projectId = matchProjectSelection(list, raw: rawProj)
            }
        }
        await loadAreas(for: projectId)
        await loadMetadataSuggestions(for: projectId)

        guard let targetRef = form.bugId, savedBug == nil else {
            loadingInitial = false
            return
        }
        let resolvedId: String?
        let stripped = targetRef.trimmingCharacters(in: .whitespacesAndNewlines)
        if stripped.uppercased().hasPrefix("B"), let num = Int(stripped.dropFirst()), num > 0 {
            let page = await PendingQuestionStore.shared.listBugs(
                BugFilter(project: projectId, status: "all")
            )
            let match = page?.bugs.first(where: { $0.number == num })
            resolvedId = match?.id
        } else {
            resolvedId = stripped
        }

        if let resolvedId, let detail = await PendingQuestionStore.shared.bugDetail(resolvedId) {
            let existing = detail.bug
            loadedBug = existing
            existingAttachments = detail.attachments
            if form.bugTitle == nil { bugTitle = existing.title }
            if form.description == nil { description = existing.description }
            if form.kind == nil { kind = existing.resolvedKind }
            if form.severity == nil { severity = existing.severity }
            if form.priority == nil { priority = existing.priority }
            if form.status == nil { status = existing.status }
            projectId = existing.projectId
            areaId = existing.areaId
            if form.targetRelease == nil { targetRelease = existing.targetRelease ?? "" }
            if form.platform == nil { platform = existing.platform ?? "" }
            if form.component == nil { component = existing.component ?? "" }
            if form.reportedBy == nil { reportedBy = existing.reportedBy ?? "" }
            if form.repoKey == nil { repoKey = existing.repoKey ?? "" }
            if form.labels == nil { labels = existing.labels ?? [] }
            if form.files == nil { files = existing.files ?? [] }
            if form.fixedIn == nil { fixedIn = existing.fixedIn ?? "" }
            if form.resolution == nil { resolution = existing.resolution ?? "" }
        } else if loadedBug == nil {
            failure = "Could not load \(targetRef)."
        }
        loadingInitial = false
    }

    private func loadMetadataSuggestions(for id: String?) async {
        let meta = await PendingQuestionStore.shared.bugMetadataSuggestions(projectId: id)
        releaseSuggestions = meta.releases
        platformSuggestions = meta.platforms
        componentSuggestions = meta.components
        reporterSuggestions = meta.reporters
        labelSuggestions = meta.labels
    }

    private func loadAreas(for id: String?) async {
        guard let id else { areas = []; return }
        let list = await PendingQuestionStore.shared.projectDefinition(id)?.areas ?? []
        areas = list
        if areaId == nil, let rawArea = form.area {
            areaId = list.first(where: { $0.id == rawArea || $0.name.lowercased() == rawArea.lowercased() })?.id
        }
    }

    private func matchProjectSelection(_ list: [ProjectSummary], raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "none" || trimmed.lowercased() == "standalone" {
            return nil
        }
        return list.first(where: { $0.id == trimmed || $0.name.lowercased() == trimmed.lowercased() })?.id
    }

    private func submit(force: Bool) async {
        let cleanTitle = bugTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, !isDesignMode else { return }

        saving = true
        failure = nil
        lookAlikes = []
        uploadProgress = nil

        let cleanDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRelease = targetRelease.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPlatform = platform.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanComponent = component.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanReportedBy = reportedBy.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRepo = repoKey.trimmingCharacters(in: .whitespacesAndNewlines)

        var targetBug: ProjectBug?
        if let existing = loadedBug {
            let statusChanged = status != existing.status && allowedStatuses.contains(status)
            let projectChanged = existing.canTriage && projectId != existing.projectId
            let patch = BugPatch(
                projectId: projectChanged ? (projectId ?? "") : nil,
                title: cleanTitle,
                description: cleanDesc,
                kind: kind,
                status: statusChanged ? status : nil,
                severity: severity,
                priority: priority?.rawValue ?? "",
                targetRelease: cleanRelease,
                platform: cleanPlatform,
                component: cleanComponent,
                reportedBy: cleanReportedBy,
                repoKey: existing.canTriage ? cleanRepo : nil,
                areaId: existing.canTriage ? (areaId ?? "") : nil,
                files: existing.canTriage ? files : nil,
                labels: existing.canTriage ? labels : nil,
                fixedIn: existing.canTriage && !fixedIn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? fixedIn.trimmingCharacters(in: .whitespacesAndNewlines) : nil,
                resolution: existing.canTriage && !resolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? resolution.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            )
            let res = await PendingQuestionStore.shared.updateBug(existing.id, patch)
            switch res {
            case .success(let updated):
                targetBug = updated
                loadedBug = updated
            case .failure(let err):
                saving = false
                failure = err.message
                return
            }
        } else {
            let input = BugCreateInput(
                title: cleanTitle,
                description: cleanDesc.isEmpty ? nil : cleanDesc,
                kind: kind,
                severity: severity,
                priority: priority,
                targetRelease: cleanRelease.isEmpty ? nil : cleanRelease,
                platform: cleanPlatform.isEmpty ? nil : cleanPlatform,
                component: cleanComponent.isEmpty ? nil : cleanComponent,
                reportedBy: cleanReportedBy.isEmpty ? nil : cleanReportedBy,
                repoKey: cleanRepo.isEmpty ? nil : cleanRepo,
                projectId: projectId,
                areaId: areaId,
                files: files.isEmpty ? nil : files,
                labels: labels.isEmpty ? nil : labels,
                force: force ? true : nil
            )
            let res = await PendingQuestionStore.shared.createBug(input)
            switch res {
            case .success(let created):
                targetBug = created
                loadedBug = created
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

        guard let bug = targetBug else { saving = false; return }

        if !stagedAttachments.isEmpty {
            let result = await BugMediaPickerLoader.upload(stagedAttachments, to: bug.id) { idx, total in
                Task { @MainActor in
                    uploadProgress = "Uploading \(idx) of \(total)…"
                }
            }
            existingAttachments.append(contentsOf: result.uploaded)
            let count = result.uploaded.count
            if count > 0 {
                let uploadedPrefix = Array(stagedAttachments.prefix(count))
                for item in uploadedPrefix { item.cleanupTempFile() }
                stagedAttachments.removeFirst(min(count, stagedAttachments.count))
            }
            uploadProgress = nil
            if let errMsg = result.failedMessage {
                saving = false
                failure = "\(bug.keyLabel) saved, but attachment upload failed: \(errMsg)"
                return
            }
        }

        saving = false
        savedBug = bug
        if let cacheKey { BugFormDraftCache.shared.setSaved(bug, for: cacheKey) }
    }

    private func resetForAnother() {
        for item in stagedAttachments { item.cleanupTempFile() }
        stagedAttachments = []
        loadedBug = nil
        existingAttachments = []
        savedBug = nil
        bugTitle = ""
        description = ""
        labels = []
        files = []
        fixedIn = ""
        resolution = ""
        failure = nil
        lookAlikes = []
        if let cacheKey { BugFormDraftCache.shared.setSaved(nil, for: cacheKey) }
    }
}

/// CMS site page block wrapper for `type: "bugForm"`.
@available(iOS 26.0, *)
package struct CmsBugFormBlockView: View {
    package let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime

    private var formSpec: CmsChatBugFormBlock {
        let p = block.props
        let rawLabels = p.string("labels")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return CmsChatBugFormBlock(
            title: nonEmpty(p.string("title")),
            subtitle: nonEmpty(p.string("subtitle")),
            bugId: nonEmpty(p.string("bugId")),
            bugTitle: nonEmpty(p.string("bugTitle")),
            description: nonEmpty(p.string("description")),
            kind: nonEmpty(p.string("kind")),
            severity: nonEmpty(p.string("severity")),
            priority: nonEmpty(p.string("priority")),
            status: nonEmpty(p.string("status")),
            project: nonEmpty(p.string("project")),
            area: nonEmpty(p.string("area")),
            targetRelease: nonEmpty(p.string("targetRelease")),
            platform: nonEmpty(p.string("platform")),
            component: nonEmpty(p.string("component")),
            reportedBy: nonEmpty(p.string("reportedBy")),
            repoKey: nonEmpty(p.string("repoKey")),
            labels: rawLabels?.isEmpty == false ? rawLabels : nil,
            files: nil,
            fixedIn: nonEmpty(p.string("fixedIn")),
            resolution: nonEmpty(p.string("resolution")),
            submitLabel: nonEmpty(p.string("submitLabel")),
            allowAttachments: p.bool("allowAttachments")
        )
    }

    package var body: some View {
        CmsBugFormView(
            form: formSpec,
            cacheKey: "site:\(block.id)",
            showCardHeader: true,
            isDesignMode: runtime.isDesignMode
        )
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    package init(block: CmsBlock) {
        self.block = block
    }
}
#else
struct CmsBugFormView: View {
    let form: CmsChatBugFormBlock
    var cacheKey: String? = nil
    var showCardHeader: Bool = false
    var isDesignMode: Bool = false

    var body: some View {
        Text(form.title ?? (form.bugId == nil ? "File a Bug" : "Edit Bug"))
    }
}
#endif
