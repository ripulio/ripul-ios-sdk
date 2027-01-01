import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Generic Batch Row Rules & Execution Helpers

/// One conditional mutation rule inside a `richList` `batchActions[].forEachRow` list.
/// Mirrors `CmsSwipe` row action rules (`when` + `run` + `inputs`).
struct CmsRichListBatchRowRule: Equatable {
    var when: CmsRowCondition?
    var run: String
    var inputs: [String: CmsJSON]

    init?(_ json: CmsJSON) {
        guard let o = json.objectValue,
              let run = o.string("run")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !run.isEmpty
        else { return nil }
        self.when = o["when"].flatMap(CmsRowCondition.init)
        self.run = run
        self.inputs = o.object("inputs") ?? [:]
    }

    func matches(_ row: [String: CmsJSON]) -> Bool {
        guard let when else { return true }
        return when.holds(row)
    }
}

/// Shared batch action specification parsed by `CmsRichListSpec` on both `main` and `feat/wac-next-flows`.
struct CmsRichListBatchActionSpec: Equatable, Identifiable {
    var id: String
    var label: String
    var compactLabel: String?
    var icon: String
    var tone: String?
    var whenColumn: String?
    var disabledColumn: String?
    var iconOnlyWhenTight: Bool
    var confirm: String?
    var confirmLabel: String?
    var progressLabel: String?
    var itemSingular: String?
    var itemPlural: String?
    var action: CmsCardAction?
    var forEachRow: [CmsRichListBatchRowRule]

    init?(_ json: CmsJSON, index: Int) {
        guard let o = json.objectValue,
              let label = o.string("label").flatMap({ $0.isEmpty ? nil : $0 }),
              let icon = o.string("icon").flatMap({ $0.isEmpty ? nil : $0 })
        else { return nil }
        let action = CmsCardAction(o["action"])
        let rules = (o["forEachRow"]?.arrayValue ?? []).compactMap(CmsRichListBatchRowRule.init)
        guard action != nil || !rules.isEmpty else { return nil }
        self.id = o.string("id").flatMap({ $0.isEmpty ? nil : $0 }) ?? "batch-\(index)"
        self.label = label
        self.compactLabel = o.string("compactLabel").flatMap({ $0.isEmpty ? nil : $0 })
        self.icon = icon
        self.tone = o.string("tone").flatMap({ $0.isEmpty ? nil : $0 })
        self.whenColumn = o.string("whenColumn").flatMap({ $0.isEmpty ? nil : $0 })
        self.disabledColumn = o.string("disabledColumn").flatMap({ $0.isEmpty ? nil : $0 })
        self.iconOnlyWhenTight = o.bool("iconOnlyWhenTight") ?? false
        self.confirm = o.string("confirm").flatMap({ $0.isEmpty ? nil : $0 })
        self.confirmLabel = o.string("confirmLabel").flatMap({ $0.isEmpty ? nil : $0 })
        self.progressLabel = o.string("progressLabel").flatMap({ $0.isEmpty ? nil : $0 })
        self.itemSingular = o.string("itemSingular").flatMap({ $0.isEmpty ? nil : $0 })
        self.itemPlural = o.string("itemPlural").flatMap({ $0.isEmpty ? nil : $0 })
        self.action = action
        self.forEachRow = rules
    }
}

/// Viewport-pinned floating batch bar published by a `scroll: "page"` `richList`
/// onto `CmsRuntime` so `CmsPageView` renders it above the bottom tab bar and
/// temporarily hides any page-level floating action button while selecting.
public struct CmsFloatingBatchBar: Identifiable {
    public struct ActionItem: Identifiable {
        public let id: String
        public let label: String
        public let compactLabel: String?
        public let icon: String
        public let destructive: Bool
        public let disabled: Bool
        public let tint: Color
        public let run: @MainActor () -> Void

        public init(
            id: String,
            label: String,
            compactLabel: String? = nil,
            icon: String,
            destructive: Bool = false,
            disabled: Bool = false,
            tint: Color,
            run: @escaping @MainActor () -> Void
        ) {
            self.id = id
            self.label = label
            self.compactLabel = compactLabel
            self.icon = icon
            self.destructive = destructive
            self.disabled = disabled
            self.tint = tint
            self.run = run
        }
    }

    public let id: String
    public let selectedCount: Int
    public let progressText: String?
    public let actions: [ActionItem]

    public init(id: String, selectedCount: Int, progressText: String?, actions: [ActionItem]) {
        self.id = id
        self.selectedCount = selectedCount
        self.progressText = progressText
        self.actions = actions
    }
}

/// Pure, testable planning and sequential execution engine for `forEachRow` batch actions.
enum CmsRichListBatchExecutor {
    struct PlannedStep: Equatable {
        enum Target: Equatable {
            case offlineDiscard(UUID)
            case mutation(slug: String, params: [String: CmsJSON])
        }

        let dedupKey: String
        let target: Target
        var rowIds: [String]
    }

    struct BatchResult: Equatable {
        let succeededRowIds: Set<String>
        let failedRowIds: Set<String>
        let totalOps: Int
        let succeededOps: Int
        let firstError: String?

        var allSucceeded: Bool { failedRowIds.isEmpty && succeededOps == totalOps }
    }

    /// Returns the queued offline outbox item UUID when `row` is an unsynced optimistic row.
    static func offlineQueueId(for row: [String: CmsJSON]) -> UUID? {
        guard row["_offline_pending"] == .bool(true),
              let raw = row["_offline_queue_id"]?.stringValue,
              let uuid = UUID(uuidString: raw)
        else { return nil }
        return uuid
    }

    /// Evaluates whether a row is eligible for selection given `selectableColumn` and `selectableWhen` (OR array).
    static func isRowSelectable(
        _ row: [String: CmsJSON],
        rowKindColumn: String?,
        selectableColumn: String?,
        selectableWhen: [CmsRowCondition]
    ) -> Bool {
        let kind = CmsRichListRow.string(row, rowKindColumn)
        if kind == "fold" || kind == "footer" { return false }
        if let col = selectableColumn, !CmsRichListRow.bool(row, col) { return false }
        if !selectableWhen.isEmpty && !selectableWhen.contains(where: { $0.holds(row) }) {
            return false
        }
        return true
    }

    /// Parses either a single `CmsRowCondition` object or an array of `CmsRowCondition` objects.
    static func parseConditions(_ json: CmsJSON?) -> [CmsRowCondition] {
        guard let json else { return [] }
        if case .array(let list) = json {
            return list.compactMap(CmsRowCondition.init)
        }
        return CmsRowCondition(json).map { [$0] } ?? []
    }

    /// Formats batch labels, confirmation copy, and progress strings with `{count}`, `{items}`, `{done}`, `{total}`.
    static func formatText(
        _ template: String,
        count: Int,
        singular: String? = nil,
        plural: String? = nil,
        done: Int? = nil,
        total: Int? = nil,
        extra: [String: CmsJSON]? = nil
    ) -> String {
        let noun = count == 1 ? (singular ?? "item") : (plural ?? "items")
        var row = extra ?? [:]
        row["count"] = .string(String(count))
        row["items"] = .string(noun)
        if let done { row["done"] = .string(String(done)) }
        if let total { row["total"] = .string(String(total)) }
        return CmsRichListRow.fillTemplate(template, row: row)
    }

    /// Plans deduplicated sequential steps for `entries`.
    /// - Offline-queued optimistic rows become `.offlineDiscard(uuid)` steps.
    /// - Synced rows match the first `when`-passing rule in `rules` and deduplicate by `(run, stableHash(params))`
    ///   so multi-day records sharing one underlying entity ID (e.g. a 5-day holiday booking) execute once.
    static func planSteps(
        entries: [(id: String, row: [String: CmsJSON])],
        rules: [CmsRichListBatchRowRule]
    ) -> [PlannedStep] {
        var offlineIndexByKey: [String: Int] = [:]
        var offlineSteps: [PlannedStep] = []
        var mutationIndexByKey: [String: Int] = [:]
        var mutationSteps: [PlannedStep] = []

        for entry in entries {
            if let uuid = offlineQueueId(for: entry.row) {
                let key = "offline:\(uuid.uuidString)"
                if let idx = offlineIndexByKey[key] {
                    offlineSteps[idx].rowIds.append(entry.id)
                } else {
                    offlineIndexByKey[key] = offlineSteps.count
                    offlineSteps.append(PlannedStep(dedupKey: key, target: .offlineDiscard(uuid), rowIds: [entry.id]))
                }
                continue
            }
            guard let rule = rules.first(where: { $0.matches(entry.row) }) else { continue }
            let params = CmsCards.inputs(rule.inputs, row: entry.row)
            let key = "mut:\(rule.run)#\(CmsRuntime.stableHash(params))"
            if let idx = mutationIndexByKey[key] {
                mutationSteps[idx].rowIds.append(entry.id)
            } else {
                mutationIndexByKey[key] = mutationSteps.count
                mutationSteps.append(PlannedStep(dedupKey: key, target: .mutation(slug: rule.run, params: params), rowIds: [entry.id]))
            }
        }
        // Discard queued offline entries first so an outbox drain triggered during
        // subsequent network mutations can never upload an item the user deleted.
        return offlineSteps + mutationSteps
    }

    /// Runs planned batch steps sequentially through `runtime`, deferring query invalidation
    /// until all steps complete so the list refreshes cleanly once at the end.
    @MainActor
    static func execute(
        entries: [(id: String, row: [String: CmsJSON])],
        rules: [CmsRichListBatchRowRule],
        querySlug: String,
        runtime: CmsRuntime,
        onProgress: @MainActor (_ done: Int, _ total: Int) -> Void
    ) async -> BatchResult {
        let steps = planSteps(entries: entries, rules: rules)
        guard !steps.isEmpty else {
            return BatchResult(succeededRowIds: [], failedRowIds: [], totalOps: 0, succeededOps: 0, firstError: nil)
        }

        var succeededRowIds = Set<String>()
        var failedRowIds = Set<String>()
        var invalidatedQueries = Set<String>()
        if !querySlug.isEmpty { invalidatedQueries.insert(querySlug) }
        var succeededOps = 0
        var firstError: String?

        for (index, step) in steps.enumerated() {
            onProgress(index + 1, steps.count)
            switch step.target {
            case .offlineDiscard(let uuid):
                runtime.discardOfflineOutboxItem(uuid)
                succeededOps += 1
                succeededRowIds.formUnion(step.rowIds)
            case .mutation(let slug, let params):
                let result = await runtime.runMutationDeferringInvalidation(slug, params: params)
                switch result.outcome {
                case .done:
                    succeededOps += 1
                    succeededRowIds.formUnion(step.rowIds)
                    invalidatedQueries.formUnion(result.invalidated)
                case .failed(let message):
                    failedRowIds.formUnion(step.rowIds)
                    if firstError == nil { firstError = message }
                }
            }
        }

        if succeededOps > 0 {
            for q in invalidatedQueries {
                runtime.invalidate(q)
            }
        }

        return BatchResult(
            succeededRowIds: succeededRowIds,
            failedRowIds: failedRowIds,
            totalOps: steps.count,
            succeededOps: succeededOps,
            firstError: firstError
        )
    }
}

// MARK: - Local Multi-Select Header Bar & Viewport Floating Batch Bar

struct CmsRichListSelectHeaderBar: View {
    let isSelecting: Bool
    let selectedCount: Int
    let selectableCount: Int
    let isRunning: Bool
    let selectLabel: String
    let doneLabel: String
    let theme: CmsPortalTheme
    let onEnter: () -> Void
    let onToggleAll: () -> Void
    let onDone: () -> Void

    private var allSelected: Bool {
        selectableCount > 0 && selectedCount >= selectableCount
    }

    var body: some View {
        HStack(spacing: 12) {
            if isSelecting {
                Button {
                    onToggleAll()
                } label: {
                    Text(allSelected ? "Deselect all" : "Select all")
                        .font(theme.isHostTheme ? .ripul(.subheadline, weight: .semibold) : theme.font(.subheadline, weight: .semibold))
                        .foregroundStyle(theme.primary)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRunning)

                Spacer(minLength: 8)

                Text("\(selectedCount) selected")
                    .font(theme.isHostTheme ? .ripul(.subheadline, weight: .semibold) : theme.font(.subheadline, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(theme.textSecondary)

                Spacer(minLength: 8)

                Button {
                    onDone()
                } label: {
                    Text(doneLabel)
                        .font(theme.isHostTheme ? .ripul(.subheadline, weight: .bold) : theme.font(.subheadline, weight: .bold))
                        .foregroundStyle(theme.primary)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isRunning)
            } else {
                // Where "Select all" will be, and never under the round button a page may have at its other end.
                Button {
                    onEnter()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle")
                            .font(.subheadline.weight(.semibold))
                        Text(selectLabel)
                            .font(theme.isHostTheme ? .ripul(.subheadline, weight: .semibold) : theme.font(.subheadline, weight: .semibold))
                    }
                    .foregroundStyle(theme.primary)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(theme.primary.opacity(0.1), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 6)
    }
}

/// Floating pill overlay rendered by `CmsPageView` when a `scroll: "page"` `richList`
/// has active selections or an in-flight batch operation.
struct CmsFloatingBatchBarOverlay: View {
    let bar: CmsFloatingBatchBar
    let theme: CmsPortalTheme

    var body: some View {
        HStack(spacing: 10) {
            if let progress = bar.progressText {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .ripulEvenIcon()
                    Text(progress)
                        .font(theme.font(.subheadline, weight: .semibold))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(theme.divider, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
            } else {
                ForEach(bar.actions) { act in
                    let symbol = CmsNavIcon.symbol(for: act.icon) ?? act.icon
                    Button {
                        guard !act.disabled else { return }
                        act.run()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: symbol)
                                .font(.subheadline.weight(.semibold))
                                .ripulEvenIcon()
                            Text(act.label)
                                .font(theme.font(.subheadline, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                        .background(act.tint, in: Capsule())
                        .contentShape(Capsule())
                        .shadow(color: act.tint.opacity(0.32), radius: 10, y: 4)
                    }
                    .buttonStyle(.plain)
                    .opacity(act.disabled ? 0.5 : 1)
                    .disabled(act.disabled)
                }
            }
        }
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Isolated observer mounted on `CmsPageView` so showing/updating the floating batch
/// bar never invalidates the page scroll container.
struct CmsFloatingBatchBarHost: View {
    @ObservedObject var runtime: CmsRuntime
    @Environment(\.ripulBottomBarFrame) private var bottomBarFrame

    var body: some View {
        let barLift: CGFloat = bottomBarFrame.map { max(0, $0.height + 16) } ?? 0
        Group {
            if let bar = runtime.floatingBatchBar {
                CmsFloatingBatchBarOverlay(bar: bar, theme: runtime.theme)
                    .padding(.bottom, 16 + barLift)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: runtime.floatingBatchBar?.id)
        .animation(.easeInOut(duration: 0.22), value: runtime.floatingBatchBar?.selectedCount)
    }
}

/// Isolated observer hiding the page's floating action button while a floating batch
/// bar is active so the two overlays never overlap.
struct CmsFloatingButtonVisibilityGate<Content: View>: View {
    @ObservedObject var runtime: CmsRuntime
    @ViewBuilder let content: () -> Content

    var body: some View {
        if runtime.floatingBatchBar == nil {
            content()
        }
    }
}

/// Per-block state controller for self-contained (`mode: "local"`) multi-select,
/// bulk action confirmation/execution, and offline-queued single-row swipe discard.
@MainActor
final class CmsRichListLocalBulkState: ObservableObject {
    struct PendingConfirm: Identifiable, CmsAsks {
        let id = UUID()
        let action: CmsRichListBatchActionSpec
        let entries: [(id: String, row: [String: CmsJSON])]
        var title: String? { nil }
        let message: String
        let label: String
        let destructive: Bool
        let querySlug: String
        let runtime: CmsRuntime
    }

    struct PendingOfflineDiscard: Identifiable {
        let id = UUID()
        let queueId: UUID
        let label: String
        let message: String
        let runtime: CmsRuntime
    }

    @Published var isSelecting: Bool = false
    @Published var selectedIds: Set<String> = []
    @Published var selectionVersion: Int = 0
    @Published var isRunning: Bool = false
    @Published var progressText: String? = nil
    @Published var pendingConfirm: PendingConfirm? = nil
    @Published var pendingOfflineDiscard: PendingOfflineDiscard? = nil
    @Published var failureMessage: String? = nil

    private var lastLongPressEnterAt: Date?

    func enter(preselecting id: String? = nil, fromLongPress: Bool = false) {
        if !isSelecting {
            isSelecting = true
            selectedIds = []
        }
        if let id {
            selectedIds.insert(id)
        }
        if fromLongPress {
            lastLongPressEnterAt = Date()
        }
        selectionVersion &+= 1
    }

    func exit(runtime: CmsRuntime, blockId: String) {
        isSelecting = false
        selectedIds.removeAll()
        progressText = nil
        selectionVersion &+= 1
        if runtime.floatingBatchBar?.id == blockId {
            runtime.floatingBatchBar = nil
        }
    }

    func toggle(_ id: String) {
        guard !isRunning else { return }
        // Ignore the finger-lift tap right after long-press entered selection mode.
        if let t = lastLongPressEnterAt, Date().timeIntervalSince(t) < 0.35 {
            lastLongPressEnterAt = nil
            return
        }
        lastLongPressEnterAt = nil
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
        selectionVersion &+= 1
    }

    func toggleAll(selectableIds: [String]) {
        guard !isRunning else { return }
        if !selectableIds.isEmpty && selectedIds.count >= selectableIds.count {
            selectedIds.removeAll()
        } else {
            selectedIds = Set(selectableIds)
        }
        selectionVersion &+= 1
    }

    func prune(validSelectableIds: Set<String>, runtime: CmsRuntime, blockId: String) {
        guard !isRunning else { return }
        let pruned = selectedIds.intersection(validSelectableIds)
        if pruned != selectedIds {
            selectedIds = pruned
            selectionVersion &+= 1
        }
        if validSelectableIds.isEmpty && isSelecting {
            exit(runtime: runtime, blockId: blockId)
        }
    }

    func requestOfflineDiscard(queueId: UUID, label: String, confirmMessage: String?, runtime: CmsRuntime) {
        pendingOfflineDiscard = PendingOfflineDiscard(
            queueId: queueId,
            label: label.isEmpty ? "Delete" : label,
            message: confirmMessage ?? "Delete this pending offline entry?",
            runtime: runtime
        )
    }

    func confirmOfflineDiscard() {
        guard let item = pendingOfflineDiscard else { return }
        pendingOfflineDiscard = nil
        item.runtime.discardOfflineOutboxItem(item.queueId)
        item.runtime.showNotice("Offline entry deleted")
    }

    func syncFloatingBar(
        blockId: String,
        shouldPublish: Bool,
        selectedEntries: [(id: String, row: [String: CmsJSON])],
        batchActions: [CmsRichListBatchActionSpec],
        stateRow: [String: CmsJSON]?,
        querySlug: String,
        theme: CmsPortalTheme,
        runtime: CmsRuntime,
        performSingle: @escaping (CmsCardAction, String, Bool, [String: CmsJSON]) -> Void
    ) {
        guard shouldPublish, (isSelecting && !selectedEntries.isEmpty) || isRunning else {
            if runtime.floatingBatchBar?.id == blockId {
                runtime.floatingBatchBar = nil
            }
            return
        }
        let visible = batchActions.filter { act in
            guard let col = act.whenColumn else { return true }
            return stateRow.map { CmsRichListRow.bool($0, col) } ?? false
        }
        guard !visible.isEmpty else {
            if runtime.floatingBatchBar?.id == blockId {
                runtime.floatingBatchBar = nil
            }
            return
        }
        let count = selectedEntries.count
        var contextRow = stateRow ?? [:]
        contextRow["count"] = .string(String(count))
        let items: [CmsFloatingBatchBar.ActionItem] = visible.map { act in
            let disabled = isRunning || (act.disabledColumn.flatMap { col in stateRow.map { CmsRichListRow.bool($0, col) } } ?? false)
            let label = CmsRichListBatchExecutor.formatText(
                act.label,
                count: count,
                singular: act.itemSingular,
                plural: act.itemPlural,
                extra: stateRow
            )
            let destructive = act.tone == "danger" || act.tone == "error"
            let tint = CmsRichListRow.resolveColor(act.tone, theme: theme, fallback: destructive ? theme.error : theme.primary)
            return CmsFloatingBatchBar.ActionItem(
                id: act.id,
                label: label,
                compactLabel: act.compactLabel,
                icon: act.icon,
                destructive: destructive,
                disabled: disabled,
                tint: tint
            ) { [weak self] in
                guard let self else { return }
                if !act.forEachRow.isEmpty {
                    self.triggerForEachRow(
                        action: act,
                        entries: selectedEntries,
                        stateRow: stateRow,
                        querySlug: querySlug,
                        runtime: runtime,
                        blockId: blockId
                    )
                } else if let singleAction = act.action {
                    performSingle(singleAction, label, destructive, contextRow)
                }
            }
        }
        runtime.floatingBatchBar = CmsFloatingBatchBar(
            id: blockId,
            selectedCount: count,
            progressText: progressText,
            actions: items
        )
    }

    func triggerForEachRow(
        action: CmsRichListBatchActionSpec,
        entries: [(id: String, row: [String: CmsJSON])],
        stateRow: [String: CmsJSON]?,
        querySlug: String,
        runtime: CmsRuntime,
        blockId: String
    ) {
        guard !isRunning, !entries.isEmpty else { return }
        let count = entries.count
        let destructive = action.tone == "danger" || action.tone == "error"
        if let confirmTemplate = action.confirm {
            let confirmLabel = CmsRichListBatchExecutor.formatText(
                action.confirmLabel ?? action.label,
                count: count,
                singular: action.itemSingular,
                plural: action.itemPlural,
                extra: stateRow
            )
            let message = CmsRichListBatchExecutor.formatText(
                confirmTemplate,
                count: count,
                singular: action.itemSingular,
                plural: action.itemPlural,
                extra: stateRow
            )
            pendingConfirm = PendingConfirm(
                action: action,
                entries: entries,
                message: message,
                label: confirmLabel,
                destructive: destructive,
                querySlug: querySlug,
                runtime: runtime
            )
        } else {
            runForEachRow(action: action, entries: entries, stateRow: stateRow, querySlug: querySlug, runtime: runtime, blockId: blockId)
        }
    }

    func runConfirmed(blockId: String, stateRow: [String: CmsJSON]?) {
        guard let confirm = pendingConfirm else { return }
        pendingConfirm = nil
        runForEachRow(
            action: confirm.action,
            entries: confirm.entries,
            stateRow: stateRow,
            querySlug: confirm.querySlug,
            runtime: confirm.runtime,
            blockId: blockId
        )
    }

    private func runForEachRow(
        action: CmsRichListBatchActionSpec,
        entries: [(id: String, row: [String: CmsJSON])],
        stateRow: [String: CmsJSON]?,
        querySlug: String,
        runtime: CmsRuntime,
        blockId: String
    ) {
        guard !isRunning else { return }
        isRunning = true
        let progTemplate = action.progressLabel ?? "Running {done} of {total}…"
        progressText = CmsRichListBatchExecutor.formatText(
            progTemplate,
            count: entries.count,
            singular: action.itemSingular,
            plural: action.itemPlural,
            done: 1,
            total: entries.count,
            extra: stateRow
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await CmsRichListBatchExecutor.execute(
                entries: entries,
                rules: action.forEachRow,
                querySlug: querySlug,
                runtime: runtime
            ) { [weak self] done, total in
                guard let self else { return }
                let text = CmsRichListBatchExecutor.formatText(
                    progTemplate,
                    count: total,
                    singular: action.itemSingular,
                    plural: action.itemPlural,
                    done: done,
                    total: total,
                    extra: stateRow
                )
                self.progressText = text
                if let bar = runtime.floatingBatchBar, bar.id == blockId {
                    runtime.floatingBatchBar = CmsFloatingBatchBar(
                        id: bar.id,
                        selectedCount: bar.selectedCount,
                        progressText: text,
                        actions: bar.actions
                    )
                }
            }
            self.isRunning = false
            self.progressText = nil
            if result.allSucceeded {
                let count = result.succeededRowIds.count
                let noun = count == 1 ? (action.itemSingular ?? "item") : (action.itemPlural ?? "items")
                self.exit(runtime: runtime, blockId: blockId)
                let verb = (action.tone == "danger" || action.tone == "error") ? "Deleted" : "Updated"
                runtime.showNotice("\(verb) \(count) \(noun)")
            } else {
                self.selectedIds.subtract(result.succeededRowIds)
                self.selectionVersion &+= 1
                if result.succeededOps > 0 {
                    let detail = result.firstError.map { " (\($0))" } ?? ""
                    self.failureMessage = "Completed \(result.succeededOps) of \(result.totalOps)\(detail)"
                } else {
                    self.failureMessage = result.firstError ?? "Bulk action failed."
                }
            }
        }
    }
}

/// Presents bulk-action confirmation, offline swipe-delete confirmation, and partial-failure alerts.
struct CmsRichListBulkAlertModifier: ViewModifier {
    @ObservedObject var bulk: CmsRichListLocalBulkState
    let blockId: String
    let stateRow: [String: CmsJSON]?

    func body(content: Content) -> some View {
        content
            .ripulAlert(
                bulk.pendingConfirm?.heading ?? "",
                isPresented: Binding(
                    get: { bulk.pendingConfirm != nil },
                    set: { if !$0 { bulk.pendingConfirm = nil } }
                ),
                presenting: bulk.pendingConfirm
            ) { confirm in
                Button("Cancel", role: .cancel) { bulk.pendingConfirm = nil }
                Button(confirm.label, role: confirm.destructive ? .destructive : nil) {
                    bulk.runConfirmed(blockId: blockId, stateRow: stateRow)
                }
            } message: { confirm in
                if let detail = confirm.detail { Text(detail) }
            }
            .ripulAlert(
                bulk.pendingOfflineDiscard?.label ?? "Delete",
                isPresented: Binding(
                    get: { bulk.pendingOfflineDiscard != nil },
                    set: { if !$0 { bulk.pendingOfflineDiscard = nil } }
                ),
                presenting: bulk.pendingOfflineDiscard
            ) { item in
                Button("Cancel", role: .cancel) { bulk.pendingOfflineDiscard = nil }
                Button(item.label, role: .destructive) { bulk.confirmOfflineDiscard() }
            } message: { item in
                Text(item.message)
            }
            .ripulAlert(
                "Couldn’t finish bulk action",
                isPresented: Binding(
                    get: { bulk.failureMessage != nil },
                    set: { if !$0 { bulk.failureMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) { bulk.failureMessage = nil }
            } message: {
                Text(bulk.failureMessage ?? "")
            }
    }
}

/// Wraps a card row to render leading multi-select checkboxes, subtle selection outline,
/// disabled inner hit-testing while selecting, and optional long-press-to-select entry.
struct CmsSelectableCardRowWrapper<Content: View>: View {
    let isSelecting: Bool
    let canSelect: Bool
    let isSelected: Bool
    let longPressEnabled: Bool
    let cornerRadius: CGFloat
    let theme: CmsPortalTheme
    let onToggle: () -> Void
    let onLongPressSelect: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            if isSelecting && canSelect {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(isSelected ? theme.primary : theme.textSecondary.opacity(0.55))
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
            }

            content()
                .allowsHitTesting(!isSelecting)
                .overlay {
                    if isSelecting && canSelect && isSelected {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(theme.primary, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                .opacity(isSelecting && !canSelect ? 0.45 : 1)
        }
        .contentShape(Rectangle())
        .modifier(CmsSelectableRowInteractionModifier(
            isSelecting: isSelecting,
            canSelect: canSelect,
            longPressEnabled: longPressEnabled,
            onToggle: onToggle,
            onLongPressSelect: onLongPressSelect
        ))
        .accessibilityAddTraits(isSelecting && canSelect && isSelected ? .isSelected : [])
    }
}

private struct CmsSelectableRowInteractionModifier: ViewModifier {
    let isSelecting: Bool
    let canSelect: Bool
    let longPressEnabled: Bool
    let onToggle: () -> Void
    let onLongPressSelect: () -> Void

    func body(content: Content) -> some View {
        if isSelecting && canSelect {
            content.onTapGesture { onToggle() }
        } else if !isSelecting && canSelect && longPressEnabled {
            content.simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45)
                    .onEnded { _ in
                        #if canImport(UIKit)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        #endif
                        onLongPressSelect()
                    }
            )
        } else {
            content
        }
    }
}

// MARK: - Horizontal-Locked Card Swipe Reveal (for `scroll: "page"` + `surface: "cards"`)

/// Lightweight per-list coordinator so swiping one card open automatically closes
/// any previously opened card, and entering multi-select closes all open rows.
@MainActor
final class CmsSwipeCoordinator: ObservableObject {
    @Published private(set) var openRowId: String?

    func markOpen(_ id: String) {
        if openRowId != id { openRowId = id }
    }

    func close(_ id: String) {
        if openRowId == id { openRowId = nil }
    }

    func closeAll() {
        if openRowId != nil { openRowId = nil }
    }
}

/// A row whose swipe is being carried out: paler, until the page shows what it did.
struct CmsRowAtWorkLook: ViewModifier {
    @ObservedObject var atWork: CmsRowAtWork
    let key: String

    func body(content: Content) -> some View {
        content.opacity(atWork.key == key ? 0.45 : 1)
    }
}

/// A button a swipe shows. With words alone it is as iOS 26 has its own: the system's small letters on a round-cornered box no wider than
/// they need. With a symbol over them it is the card's own shape, in the site's letters.
struct CmsSwipeButton: View {
    let action: GlassSwipeAction
    let cornerRadius: CGFloat
    let font: Font

    /// As iOS's own are.
    private static let (least, corner): (CGFloat, CGFloat) = (62, 16)
    private static let pictured: CGFloat = 78

    static func width(of action: GlassSwipeAction) -> CGFloat {
        guard action.systemImage == nil else { return pictured }
        #if canImport(UIKit)
        let words = (action.label as NSString).size(withAttributes: [.font: UIFont.preferredFont(forTextStyle: .footnote)]).width
        #else
        let words = CGFloat(action.label.count) * 7
        #endif
        return max(least, (words + 24).rounded(.up))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: action.systemImage == nil ? max(cornerRadius, Self.corner) : cornerRadius, style: .continuous)
        VStack(spacing: 4) {
            if let icon = action.systemImage {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
            }
            Text(action.label)
                .font(action.systemImage == nil ? .footnote : font) // theme-exempt: iOS's own swipe button, in the system's letters
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(width: Self.width(of: action))
        .frame(maxHeight: .infinity)
        .background(action.tint, in: shape)
        .contentShape(shape)
    }
}

/// Wraps a `surface: "cards"` row inside a page-scrolling list (`LazyVStack` or
/// `CmsRichListVirtualHost`) with smooth horizontal swipe-to-reveal action buttons
/// without interfering with vertical scroll or triggering offscreen rounded clips.
struct CmsSwipeRevealRow<Content: View>: View {
    let rowId: String
    let swipeSet: GlassSwipeSet
    let isDisabled: Bool
    let cornerRadius: CGFloat
    /// The words on a button.
    let font: Font
    @ObservedObject var coordinator: CmsSwipeCoordinator
    @ViewBuilder let content: () -> Content

    @State private var offset: CGFloat = 0
    @State private var dragStartOffset: CGFloat = 0

    private var hasSymbols: Bool { swipeSet.all.contains { $0.systemImage != nil } }
    private var buttonGap: CGFloat { hasSymbols ? 6 : 10 }
    private var edgeGap: CGFloat { hasSymbols ? 8 : 12 }
    private var trailingWidth: CGFloat { width(of: swipeSet.trailing) }
    private var leadingWidth: CGFloat { width(of: swipeSet.leading) }

    private func width(of actions: [GlassSwipeAction]) -> CGFloat {
        guard !actions.isEmpty else { return 0 }
        return actions.reduce(0) { $0 + CmsSwipeButton.width(of: $1) } + CGFloat(actions.count - 1) * buttonGap + edgeGap
    }

    private var canSwipe: Bool {
        !isDisabled && !swipeSet.isEmpty
    }

    var body: some View {
        let active = canSwipe
        let isOpen = active && abs(offset) > 1
        let revealedTrailing = active && offset < -1 && !swipeSet.trailing.isEmpty
        let revealedLeading = active && offset > 1 && !swipeSet.leading.isEmpty
        content()
            .allowsHitTesting(!isOpen)
            .offset(x: active ? offset : 0)
            .overlay {
                if isOpen {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { closeAnimated() }
                        .padding(.trailing, offset < 0 ? min(-offset, trailingWidth) : 0)
                        .padding(.leading, offset > 0 ? min(offset, leadingWidth) : 0)
                }
            }
            .background(alignment: .trailing) {
                if revealedTrailing {
                    actionButtons(swipeSet.trailing)
                        .padding(.leading, edgeGap)
                        .opacity(Double(min(1, max(0, (-offset - 6) / 24))))
                }
            }
            .background(alignment: .leading) {
                if revealedLeading {
                    actionButtons(swipeSet.leading)
                        .padding(.trailing, edgeGap)
                        .opacity(Double(min(1, max(0, (offset - 6) / 24))))
                }
            }
            #if canImport(UIKit)
            .background {
                if active {
                    CmsHorizontalSwipeProbe(
                        isDisabled: !active,
                        hasLeading: !swipeSet.leading.isEmpty,
                        hasTrailing: !swipeSet.trailing.isEmpty,
                        isOpenLeading: offset > 1,
                        isOpenTrailing: offset < -1,
                        onBegin: {
                            dragStartOffset = offset
                            if coordinator.openRowId != nil && coordinator.openRowId != rowId {
                                coordinator.closeAll()
                            }
                        },
                        onChanged: { dx in
                            let raw = dragStartOffset + dx
                            let minX = -trailingWidth
                            let maxX = leadingWidth
                            if raw < minX {
                                offset = minX + (raw - minX) * 0.25
                            } else if raw > maxX {
                                offset = maxX + (raw - maxX) * 0.25
                            } else {
                                offset = raw
                            }
                        },
                        onEnded: { dx, vx in
                            settle(translationX: dx, velocityX: vx)
                        }
                    )
                }
            }
            #endif
            .onChange(of: coordinator.openRowId) { _, openId in
                if openId != rowId && abs(offset) > 0.5 {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                        offset = 0
                    }
                }
            }
            .onChange(of: rowId) { _, _ in
                offset = 0
                dragStartOffset = 0
            }
            .onChange(of: isDisabled) { _, disabled in
                if disabled && abs(offset) > 0.5 {
                    offset = 0
                    coordinator.close(rowId)
                }
            }
            .accessibilityActions {
                if active {
                    ForEach(swipeSet.all) { act in
                        Button(act.label) { act.run() }
                    }
                }
            }
    }

    @ViewBuilder
    private func actionButtons(_ actions: [GlassSwipeAction]) -> some View {
        HStack(spacing: buttonGap) {
            ForEach(actions) { btn in
                Button(role: btn.destructive ? .destructive : nil) {
                    closeAnimated()
                    btn.run()
                } label: {
                    CmsSwipeButton(action: btn, cornerRadius: cornerRadius, font: font)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(btn.label)
            }
        }
    }

    private func closeAnimated() {
        coordinator.close(rowId)
        withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
            offset = 0
        }
    }

    private func settle(translationX: CGFloat, velocityX: CGFloat) {
        let projected = dragStartOffset + translationX
        if trailingWidth > 0 && (projected < -trailingWidth * 0.4 || (velocityX < -320 && projected < -14)) {
            if swipeSet.fullSwipeTrailing, let first = swipeSet.trailing.first, projected < -trailingWidth * 1.55 {
                closeAnimated()
                first.run()
                return
            }
            coordinator.markOpen(rowId)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                offset = -trailingWidth
            }
        } else if leadingWidth > 0 && (projected > leadingWidth * 0.4 || (velocityX > 320 && projected > 14)) {
            if swipeSet.fullSwipeLeading, let first = swipeSet.leading.first, projected > leadingWidth * 1.55 {
                closeAnimated()
                first.run()
                return
            }
            coordinator.markOpen(rowId)
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                offset = leadingWidth
            }
        } else {
            closeAnimated()
        }
    }
}

#if canImport(UIKit)
/// Transparent background UIView that attaches a horizontal-locked `UIPanGestureRecognizer`
/// to the enclosing scroll host (`CmsSectionScrollContainerView` or `UIScrollView`) scoped
/// strictly to this card's visible bounds, matching `CmsHorizontalSwipe` so vertical scrolling
/// stays uninterrupted while horizontal drags smoothly reveal row actions.
private struct CmsHorizontalSwipeProbe: UIViewRepresentable {
    let isDisabled: Bool
    let hasLeading: Bool
    let hasTrailing: Bool
    let isOpenLeading: Bool
    let isOpenTrailing: Bool
    let onBegin: () -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        let c = context.coordinator
        c.isDisabled = isDisabled
        c.hasLeading = hasLeading
        c.hasTrailing = hasTrailing
        c.isOpenLeading = isOpenLeading
        c.isOpenTrailing = isOpenTrailing
        c.onBegin = onBegin
        c.onChanged = onChanged
        c.onEnded = onEnded
        c.probeView = uiView
        uiView.coordinator = c
        uiView.attachIfPossible()
    }

    static func dismantleUIView(_ uiView: ProbeView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            attachIfPossible()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachIfPossible()
        }

        func attachIfPossible() {
            guard let coordinator else { return }
            guard window != nil else {
                coordinator.detach()
                return
            }
            var current = superview
            var top = superview
            while let view = current {
                #if os(iOS)
                if let associatedHost = view as? RipulAssociatedScrollViewHost,
                   let scroll = associatedHost.ripulAssociatedScrollView {
                    let target = scroll.panGestureRecognizer.view ?? associatedHost
                    let viewport = (scroll as? CmsSectionScrollView)?.contentViewport
                    coordinator.attach(to: target, scrollView: scroll, viewport: viewport, probe: self)
                    return
                }
                #endif
                if let scroll = view as? UIScrollView {
                    coordinator.attach(to: scroll, scrollView: scroll, viewport: nil, probe: self)
                    return
                }
                if view.superview is UIWindow || view.superview == nil {
                    top = view
                }
                current = view.superview
            }
            if let target = top {
                coordinator.attach(to: target, scrollView: nil, viewport: nil, probe: self)
            } else {
                coordinator.detach()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isDisabled = false
        var hasLeading = false
        var hasTrailing = false
        var isOpenLeading = false
        var isOpenTrailing = false
        var onBegin: () -> Void = {}
        var onChanged: (CGFloat) -> Void = { _ in }
        var onEnded: (CGFloat, CGFloat) -> Void = { _, _ in }

        weak var probeView: UIView?
        private weak var attachedView: UIView?
        private weak var scrollView: UIScrollView?
        #if os(iOS)
        private weak var viewport: CmsSectionContentViewportView?
        #endif
        private var pan: UIPanGestureRecognizer?

        #if os(iOS)
        func attach(
            to view: UIView,
            scrollView: UIScrollView?,
            viewport: CmsSectionContentViewportView?,
            probe: UIView
        ) {
            self.probeView = probe
            self.scrollView = scrollView
            self.viewport = viewport
            if attachedView === view, pan != nil { return }
            detach()
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            gesture.delegate = self
            gesture.maximumNumberOfTouches = 1
            gesture.cancelsTouchesInView = true
            gesture.delaysTouchesBegan = false
            view.addGestureRecognizer(gesture)
            attachedView = view
            pan = gesture
        }
        #else
        func attach(
            to view: UIView,
            scrollView: UIScrollView?,
            viewport: AnyObject?,
            probe: UIView
        ) {
            self.probeView = probe
            self.scrollView = scrollView
            if attachedView === view, pan != nil { return }
            detach()
            let gesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            gesture.delegate = self
            gesture.maximumNumberOfTouches = 1
            gesture.cancelsTouchesInView = true
            gesture.delaysTouchesBegan = false
            view.addGestureRecognizer(gesture)
            attachedView = view
            pan = gesture
        }
        #endif

        func detach() {
            if let pan, let attachedView {
                attachedView.removeGestureRecognizer(pan)
            }
            pan = nil
            attachedView = nil
            scrollView = nil
            #if os(iOS)
            viewport = nil
            #endif
        }

        private static func isVisible(_ view: UIView, upTo stop: UIView?) -> Bool {
            var current: UIView? = view
            while let v = current {
                if v.isHidden || v.alpha < 0.01 { return false }
                if v === stop { break }
                current = v.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard !isDisabled,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let probeView,
                  probeView.window != nil,
                  scrollView?.isDecelerating != true,
                  Self.isVisible(probeView, upTo: attachedView)
            else { return false }

            let ptInProbe: CGPoint
            #if os(iOS)
            if let viewport {
                let ptInViewport = pan.location(in: viewport)
                guard viewport.bounds.contains(ptInViewport) else { return false }
                let docPoint = CmsSectionDisclosureMath.viewportDocumentPoint(
                    ptInViewport,
                    scrollOffsetY: viewport.scrollOffsetY
                )
                ptInProbe = viewport.convert(docPoint, to: probeView)
            } else {
                if let scroll = scrollView, !scroll.bounds.contains(pan.location(in: scroll)) {
                    return false
                }
                ptInProbe = pan.location(in: probeView)
            }
            #else
            if let scroll = scrollView, !scroll.bounds.contains(pan.location(in: scroll)) {
                return false
            }
            ptInProbe = pan.location(in: probeView)
            #endif
            guard probeView.bounds.contains(ptInProbe) else { return false }

            let coordSpace = attachedView ?? probeView
            let velocity = pan.velocity(in: coordSpace)
            guard abs(velocity.x) > abs(velocity.y) * 1.15, abs(velocity.x) > 0 else { return false }
            if velocity.x < 0 { return hasTrailing || isOpenLeading }
            if velocity.x > 0 {
                if !isOpenTrailing, let win = probeView.window, pan.location(in: win).x < 28 {
                    return false
                }
                return hasLeading || isOpenTrailing
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard let scroll = scrollView else { return false }
            return otherGestureRecognizer === scroll.panGestureRecognizer
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let coordSpace = attachedView ?? probeView else { return }
            let translation = pan.translation(in: coordSpace)
            let velocity = pan.velocity(in: coordSpace)
            switch pan.state {
            case .began:
                onBegin()
                onChanged(translation.x)
            case .changed:
                onChanged(translation.x)
            case .ended, .cancelled, .failed:
                onEnded(translation.x, velocity.x)
            default:
                break
            }
        }
    }
}
#endif
