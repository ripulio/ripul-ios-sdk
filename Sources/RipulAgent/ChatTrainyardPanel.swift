import Foundation
import SwiftUI
import RipulThemeKit
import RipulUI

// MARK: - Snapshot Models

/// One live item inside the Trainyard progress panel pinned above the chat composer.
/// Decoded directly from the web coordinator's `agent-framework:trainyard:panel` bridge
/// payload (no JSONSerialization on the main thread).
public struct ChatTrainyardArtifact: Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let note: String?

    public init(name: String, note: String? = nil) {
        self.name = name
        self.note = note
    }
}

public struct ChatTrainyardItem: Equatable, Identifiable {
    public enum Kind: String, Equatable {
        case job
        case train
        case batch
        case poolWait
        case buildLease
    }

    public enum WorkCategory: String, Equatable {
        case test
        case build
        case release
        case job
        case device
    }

    public enum State: String, Equatable {
        case waiting
        case running
        case done
        case failed
    }

    public enum Attention: String, Equatable {
        case overdue
        case silent
        case heavy
    }

    public let id: String
    public let kind: Kind
    public let workCategory: WorkCategory
    public let title: String
    public let statusLabel: String
    public let detail: String
    public let why: String?
    public let state: State
    public let attention: Attention?
    public let watching: Bool
    public let since: Date?
    public let elapsed: TimeInterval?
    public let expectedSeconds: TimeInterval?
    public let machineName: String?
    public let progressStep: String?
    public let progressFraction: Double?
    public let progressBufferFraction: Double?
    public let stepsDone: Int
    public let stepsTotal: Int
    public let liveLine: String?
    public let recentLogLines: [String]
    public let processSummary: String?
    public let artifacts: [ChatTrainyardArtifact]
    public let indentLevel: Int
    public let machineId: String?
    public let projectId: String?
    public let trainId: String?
    public let batchId: String?
    public let jobId: String?
    public let canStop: Bool
    public let canForce: Bool
    public let canBuildAnyway: Bool
    public let canRunNow: Bool
    public let canRetryBatch: Bool
    public let canCancelBatch: Bool

    public var isLive: Bool { state == .running || state == .waiting }

    /// Detail text to show inside the expanded body, omitting lines that merely echo
    /// output already rendered in `recentLogLines` (or stripping a duplicate trailing
    /// ` · <logLine>` suffix while keeping the leading status context).
    public var expandedDetail: String? {
        let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard !recentLogLines.isEmpty else { return trimmed }
        if recentLogLines.contains(where: { Self.matchesLogLine(trimmed, $0) }) {
            return nil
        }
        if let sep = trimmed.range(of: " · ", options: .backwards) {
            let prefix = trimmed[..<sep.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = trimmed[sep.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty, recentLogLines.contains(where: { Self.matchesLogLine(suffix, $0) }) {
                return prefix.isEmpty ? nil : prefix
            }
        }
        return trimmed
    }

    private static func normalizeLogComparison(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func matchesLogLine(_ candidate: String, _ logLine: String) -> Bool {
        let a = normalizeLogComparison(candidate)
        let b = normalizeLogComparison(logLine)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }

        // Trailing ellipsis truncation (forRow / text(max:)).
        if a.hasSuffix("…") {
            let aTrim = String(a.dropLast()).trimmingCharacters(in: .whitespaces)
            if aTrim.count >= 24 && b.hasPrefix(aTrim) { return true }
        }
        if b.hasSuffix("…") {
            let bTrim = String(b.dropLast()).trimmingCharacters(in: .whitespaces)
            if bTrim.count >= 24 && a.hasPrefix(bTrim) { return true }
        }

        // Middle ellipsis truncation (`clipLine` at 200 vs 160 chars in jobs.mjs).
        let aMid = splitMiddleEllipsis(a)
        let bMid = splitMiddleEllipsis(b)
        if let (aPre, aSuf) = aMid, let (bPre, bSuf) = bMid {
            if min(aPre.count, bPre.count) >= 20,
               min(aSuf.count, bSuf.count) >= 20,
               (aPre.hasPrefix(bPre) || bPre.hasPrefix(aPre)),
               (aSuf.hasSuffix(bSuf) || bSuf.hasSuffix(aSuf)) {
                return true
            }
        } else if let (bPre, bSuf) = bMid {
            if bPre.count >= 20, bSuf.count >= 20, a.hasPrefix(bPre), a.hasSuffix(bSuf) {
                return true
            }
        } else if let (aPre, aSuf) = aMid {
            if aPre.count >= 20, aSuf.count >= 20, b.hasPrefix(aPre), b.hasSuffix(aSuf) {
                return true
            }
        }
        return false
    }

    private static func splitMiddleEllipsis(_ text: String) -> (String, String)? {
        guard let range = text.range(of: " … ") else { return nil }
        let prefix = String(text[..<range.lowerBound])
        let suffix = String(text[range.upperBound...])
        return (prefix, suffix)
    }

    /// Notification payload for `.ripulTrainRowOpened` so tapping opens the full Trainyard sheet.
    public var openTarget: [String: String]? {
        openTarget(fallbackMachineId: nil)
    }

    public func openTarget(fallbackMachineId: String?) -> [String: String]? {
        let resolvedMachine = (machineId?.isEmpty == false ? machineId : nil)
            ?? (fallbackMachineId?.isEmpty == false ? fallbackMachineId : nil)
        guard let resolvedMachine else { return nil }
        if let jobId, !jobId.isEmpty {
            return ["machineId": resolvedMachine, "jobId": jobId]
        }
        if let batchId, !batchId.isEmpty {
            return ["machineId": resolvedMachine, "batchId": batchId]
        }
        if let projectId, !projectId.isEmpty, let trainId, !trainId.isEmpty {
            return ["machineId": resolvedMachine, "projectId": projectId, "trainId": trainId]
        }
        return nil
    }

    public init?(dict: [String: Any]) {
        guard let id = Self.text(dict["id"], max: 120),
              let title = Self.text(dict["title"], max: 160),
              let detail = Self.text(dict["detail"], max: 400),
              let rawState = dict["state"] as? String,
              let state = State(rawValue: rawState) else {
            return nil
        }
        self.id = id
        self.kind = (dict["kind"] as? String).flatMap(Kind.init(rawValue:)) ?? .job
        self.workCategory = (dict["workCategory"] as? String).flatMap(WorkCategory.init(rawValue:)) ?? .job
        self.title = title
        self.statusLabel = Self.text(dict["statusLabel"], max: 40) ?? state.rawValue.capitalized
        self.detail = detail
        self.why = Self.text(dict["why"], max: 300)
        self.state = state
        self.attention = (dict["attention"] as? String).flatMap(Attention.init(rawValue:))
        self.watching = dict["watching"] as? Bool ?? false
        self.since = Self.number(dict["since"]).map { Date(timeIntervalSince1970: $0 / 1000) }
        self.elapsed = Self.number(dict["elapsedMs"]).map { max(0, $0 / 1000) }
        self.expectedSeconds = Self.number(dict["expectedMs"]).map { max(0, $0 / 1000) }
        self.machineName = Self.text(dict["machineName"], max: 80)
        self.progressStep = Self.text(dict["progressStep"], max: 40)
        self.progressFraction = Self.number(dict["progressFraction"]).map { min(max($0, 0), 1) }
        self.progressBufferFraction = Self.number(dict["progressBufferFraction"]).map { min(max($0, 0), 1) }
        let totalSteps = min(max(Int(Self.number(dict["stepsTotal"]) ?? 0), 0), 12)
        self.stepsTotal = totalSteps
        self.stepsDone = min(max(Int(Self.number(dict["stepsDone"]) ?? 0), 0), totalSteps)
        self.liveLine = Self.text(dict["liveLine"], max: 240)
        if let rawLines = dict["recentLogLines"] as? [Any] {
            self.recentLogLines = rawLines.compactMap { Self.text($0, max: 200) }.suffix(3).map { $0 }
        } else {
            self.recentLogLines = []
        }
        self.processSummary = Self.text(dict["processSummary"], max: 120)
        if let rawArtifacts = dict["artifacts"] as? [[String: Any]] {
            self.artifacts = rawArtifacts.compactMap { entry in
                guard let name = Self.text(entry["name"], max: 80) else { return nil }
                return ChatTrainyardArtifact(name: name, note: Self.text(entry["note"], max: 160))
            }
        } else {
            self.artifacts = []
        }
        self.indentLevel = min(max(Int(Self.number(dict["indentLevel"]) ?? 0), 0), 2)
        self.machineId = Self.text(dict["machineId"], max: 200)
        self.projectId = Self.text(dict["projectId"], max: 200)
        self.trainId = Self.text(dict["trainId"], max: 200)
        self.batchId = Self.text(dict["batchId"], max: 200)
        self.jobId = Self.text(dict["jobId"], max: 200)
        self.canStop = dict["canStop"] as? Bool ?? false
        self.canForce = dict["canForce"] as? Bool ?? false
        self.canBuildAnyway = dict["canBuildAnyway"] as? Bool ?? false
        self.canRunNow = dict["canRunNow"] as? Bool ?? false
        self.canRetryBatch = dict["canRetryBatch"] as? Bool ?? false
        self.canCancelBatch = dict["canCancelBatch"] as? Bool ?? false
    }

    private static func text(_ raw: Any?, max: Int) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count <= max ? trimmed : String(trimmed.prefix(max - 1)) + "…"
    }

    private static func number(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite {
            return n.doubleValue
        }
        if let d = raw as? Double, d.isFinite { return d }
        if let i = raw as? Int { return Double(i) }
        return nil
    }
}

public struct ChatTrainyardPanelSnapshot: Equatable {
    public let chatId: String
    public let activeCount: Int
    public let waitingCount: Int
    public let runningCount: Int
    public let failedCount: Int
    public let hasAttention: Bool
    public let items: [ChatTrainyardItem]

    /// Summary header title shown when expanded with multiple items so item 0 is not
    /// duplicated in both the disclosure bar and the item list below.
    public var expandedSummaryTitle: String {
        let doneCount = items.filter { $0.state == .done }.count
        var parts: [String] = []
        if runningCount > 0 { parts.append("\(runningCount) running") }
        if waitingCount > 0 { parts.append("\(waitingCount) waiting") }
        if failedCount > 0 { parts.append("\(failedCount) failed") }
        if doneCount > 0 { parts.append("\(doneCount) done") }
        if parts.isEmpty {
            return "Trainyard · \(items.count) \(items.count == 1 ? "item" : "items")"
        }
        return "Trainyard · " + parts.joined(separator: ", ")
    }

    public init?(dict: [String: Any]) {
        guard let chatId = dict["chatId"] as? String, !chatId.isEmpty,
              let rawItems = dict["items"] as? [[String: Any]] else {
            return nil
        }
        let parsed = rawItems.compactMap(ChatTrainyardItem.init(dict:))
        guard !parsed.isEmpty else { return nil }
        self.chatId = chatId
        self.items = parsed
        self.activeCount = (dict["activeCount"] as? NSNumber)?.intValue ?? parsed.filter(\.isLive).count
        self.waitingCount = (dict["waitingCount"] as? NSNumber)?.intValue ?? parsed.filter { $0.state == .waiting }.count
        self.runningCount = (dict["runningCount"] as? NSNumber)?.intValue ?? parsed.filter { $0.state == .running }.count
        self.failedCount = (dict["failedCount"] as? NSNumber)?.intValue ?? parsed.filter { $0.state == .failed }.count
        self.hasAttention = dict["hasAttention"] as? Bool ?? parsed.contains { $0.attention != nil }
    }
}

// MARK: - Leaf-Isolated Per-Chat Store

/// Per-chat Trainyard progress snapshots, stored as isolated `@Observable` entries so
/// updates to one chat never invalidate `AgentView.body` or another chat's composer,
/// and deferred across active finger scrolls via `ChatSlideProbe`.
@MainActor
@Observable
public final class ChatTrainyardStore {
    @ObservationIgnored private var byChat: [String: RipulComposerChatEntry<ChatTrainyardPanelSnapshot>] = [:]
    @ObservationIgnored private var pendingByChat: [String: ChatTrainyardPanelSnapshot?] = [:]
    @ObservationIgnored private let deferredWork: ScrollDeferredWorkQueue?

    init(deferredWork: ScrollDeferredWorkQueue? = nil) {
        self.deferredWork = deferredWork
    }

    private var isHolding: Bool { deferredWork?.isHolding ?? ChatSlideProbe.isHolding }

    private func deferUntilRest(_ key: String, _ work: @escaping () -> Void) {
        if let deferredWork {
            deferredWork.enqueue(key, work)
        } else {
            ChatSlideProbe.afterSlide(key, work)
        }
    }

    private func entry(_ chatId: String) -> RipulComposerChatEntry<ChatTrainyardPanelSnapshot> {
        if let existing = byChat[chatId] { return existing }
        let created = RipulComposerChatEntry<ChatTrainyardPanelSnapshot>()
        byChat[chatId] = created
        return created
    }

    public func snapshot(for chatId: String?, canonicalFallback: String? = nil) -> ChatTrainyardPanelSnapshot? {
        if let chatId, !chatId.isEmpty, let direct = entry(chatId).value {
            return direct
        }
        if let fallback = canonicalFallback, !fallback.isEmpty, fallback != chatId {
            return entry(fallback).value
        }
        return nil
    }

    func update(chatId: String, snapshot: ChatTrainyardPanelSnapshot?) {
        guard !chatId.isEmpty else { return }
        if isHolding {
            pendingByChat.updateValue(snapshot, forKey: chatId)
            deferUntilRest("trainyardPanel.\(chatId)") { [weak self] in
                self?.flushPending(chatId: chatId)
            }
            return
        }
        pendingByChat.removeValue(forKey: chatId)
        let entry = entry(chatId)
        guard entry.value != snapshot else { return }
        entry.value = snapshot
    }

    func receive(_ message: [String: Any]) {
        guard let chatId = message["chatId"] as? String, !chatId.isEmpty else { return }
        let snapshot = (message["snapshot"] as? [String: Any]).flatMap(ChatTrainyardPanelSnapshot.init(dict:))
        update(chatId: chatId, snapshot: snapshot)
    }

    private func flushPending(chatId: String) {
        guard let next = pendingByChat.removeValue(forKey: chatId) else { return }
        let entry = entry(chatId)
        guard entry.value != next else { return }
        entry.value = next
    }

    func clear() {
        pendingByChat.removeAll()
        for entry in byChat.values where entry.value != nil { entry.value = nil }
    }
}

// MARK: - Panel View

/// Live progress panel pinned above the chat composer while this chat is waiting on
/// asynchronous work in Trainyard (tests, builds, background jobs, trains, batch jobs,
/// or build-slot / device queues).
///
/// Compact single card by default so it costs minimal vertical space on iPhone; tap to
/// expand live log tails, full item breakdown, and quick controls, or tap any item to
/// open its full Trainyard detail sheet.
@available(iOS 17.0, macOS 14.0, *)
struct ChatTrainyardPanel: View {
    let bridge: AgentBridge
    let store: ChatTrainyardStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var confirmingAction: PendingAction?

    private struct PendingAction: Identifiable {
        let id = UUID()
        let action: String
        let title: String
        let confirmLabel: String
        let message: String
        let destructive: Bool
        let item: ChatTrainyardItem
    }

    private var rawChatId: String? { bridge.currentSourceChatId }
    private var canonicalChatId: String? { bridge.canonicalHostChatId(for: rawChatId) }
    private var fallbackMachineId: String? {
        guard let rawChatId else { return nil }
        return bridge.sessions.first(where: {
            $0.id == rawChatId || $0.sourceChatId == rawChatId || $0.hostChatId == rawChatId
        })?.remoteMachineId
    }
    private var snapshot: ChatTrainyardPanelSnapshot? {
        store.snapshot(for: rawChatId, canonicalFallback: canonicalChatId)
    }

    var body: some View {
        let current = snapshot
        VStack(spacing: 0) {
            if let current, let primary = current.items.first {
                panelCard(snapshot: current, primary: primary)
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: expanded)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: current?.items.map(\.id))
        .onChange(of: rawChatId) { _, _ in
            expanded = false
            confirmingAction = nil
        }
        .ripulConfirmationDialog(
            confirmingAction?.title ?? "",
            isPresented: Binding(
                get: { confirmingAction != nil },
                set: { if !$0 { confirmingAction = nil } }
            ),
            titleVisibility: .visible,
            presenting: confirmingAction
        ) { pending in
            Button(pending.confirmLabel, role: pending.destructive ? .destructive : nil) {
                dispatchAction(pending.action, item: pending.item, chatId: current?.chatId ?? rawChatId ?? "")
            }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(pending.message)
        }
    }

    @ViewBuilder
    private func panelCard(snapshot: ChatTrainyardPanelSnapshot, primary: ChatTrainyardItem) -> some View {
        let accent = tintColor(for: primary)
        let isSingleItem = snapshot.items.count == 1
        VStack(alignment: .leading, spacing: 0) {
            headerButton(snapshot: snapshot, primary: primary, accent: accent, isSingleItem: isSingleItem)

            if expanded {
                if isSingleItem {
                    expandedItemBody(item: primary, chatId: snapshot.chatId)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                } else {
                    Rectangle()
                        .fill(Color.ripul(.textQuaternary).opacity(0.6))
                        .frame(height: 0.5)
                        .padding(.horizontal, 12)

                    VStack(alignment: .leading, spacing: 0) {
                        let visibleItems = Array(snapshot.items.prefix(6))
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Rectangle()
                                    .fill(Color.ripul(.textQuaternary).opacity(0.45))
                                    .frame(height: 0.5)
                                    .padding(.leading, CGFloat(12 + item.indentLevel * 14))
                                    .padding(.trailing, 12)
                            }
                            expandedRow(item: item, chatId: snapshot.chatId)
                        }
                        if snapshot.items.count > 6 {
                            Text("+\(snapshot.items.count - 6) more in Trainyard")
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textTertiary))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                        }
                    }
                    .padding(.bottom, 6)
                }
            }
        }
        .modifier(ChatTrainyardGlassCardModifier(accent: accent, hasAttention: snapshot.hasAttention || primary.state == .failed))
        .accessibilityIdentifier("ChatTrainyardPanel")
    }

    @ViewBuilder
    private func headerButton(
        snapshot: ChatTrainyardPanelSnapshot,
        primary: ChatTrainyardItem,
        accent: Color,
        isSingleItem: Bool
    ) -> some View {
        let extraCount = max(0, snapshot.items.count - 1)
        let showsMultiSummary = expanded && !isSingleItem
        let showsSingleExpanded = expanded && isSingleItem
        HStack(alignment: .center, spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 7) {
                        RenderServerPulsingSymbol(
                            systemName: showsMultiSummary ? "tram.fill" : symbol(for: primary),
                            color: accent,
                            animates: showsMultiSummary ? snapshot.runningCount > 0 : primary.state == .running,
                            pointSize: 13,
                            canvasWidth: 18,
                            canvasHeight: 16
                        )
                        .accessibilityHidden(true)

                        Text(showsMultiSummary ? snapshot.expandedSummaryTitle : primary.title)
                            .font(.ripul(.caption, weight: .semibold))
                            .foregroundStyle(.ripul(.text))
                            .lineLimit(1)
                            .layoutPriority(1)
                            .accessibilityIdentifier("ChatTrainyardPanel.title")

                        if showsSingleExpanded {
                            statusBadge(for: primary, accent: accent)
                        } else if !expanded {
                            if extraCount > 0 {
                                Text("+\(extraCount)")
                                    .font(.ripul(.caption2, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(accent.opacity(0.14), in: Capsule())
                                    .fixedSize()
                                    .accessibilityIdentifier("ChatTrainyardPanel.extraCount")
                            }

                            if let machine = primary.machineName, !machine.isEmpty {
                                Text(machine)
                                    .font(.ripul(.caption2, weight: .medium))
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .lineLimit(1)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.ripul(.textQuaternary).opacity(0.55), in: Capsule())
                            }
                        }

                        Spacer(minLength: 4)

                        if !showsMultiSummary {
                            elapsedWithExpected(for: primary, includeExpected: showsSingleExpanded)
                                .accessibilityIdentifier("ChatTrainyardPanel.elapsed")
                        }

                        Image(systemName: expanded ? "chevron.down" : "chevron.up")
                            .font(.ripulIcon(.caption2, weight: .semibold))
                            .foregroundStyle(.ripul(.textTertiary))
                    }

                    if !expanded {
                        HStack(alignment: .center, spacing: 6) {
                            Text(primary.detail)
                                .font(.ripul(.caption2))
                                .foregroundStyle(detailColor(for: primary))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("ChatTrainyardPanel.detail")

                            if let step = primary.progressStep, !step.isEmpty {
                                Text(step)
                                    .font(.ripul(.caption2, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(accent)
                            }
                        }
                        progressTrack(for: primary, accent: accent)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                showsMultiSummary
                    ? snapshot.expandedSummaryTitle
                    : "\(primary.title), \(primary.statusLabel), \(primary.detail)"
            )
            .accessibilityHint(expanded ? "Collapses Trainyard progress" : "Expands Trainyard progress")
            .accessibilityIdentifier("ChatTrainyardPanel.toggle")

            if snapshot.activeCount == 0 {
                Button {
                    bridge.send(["type": "agent-framework:trainyard:dismiss", "chatId": snapshot.chatId])
                } label: {
                    Image(systemName: "xmark")
                        .font(.ripulIcon(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                        .frame(width: 24, height: 24)
                        .background(Color.ripul(.textQuaternary).opacity(0.5), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Trainyard status")
                .accessibilityIdentifier("ChatTrainyardPanel.dismiss")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, showsSingleExpanded ? 6 : 8)
    }

    @ViewBuilder
    private func statusBadge(for item: ChatTrainyardItem, accent: Color) -> some View {
        Text(item.statusLabel)
            .font(.ripul(.caption2, weight: .semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(accent.opacity(0.14), in: Capsule())
            .fixedSize()
    }

    @ViewBuilder
    private func elapsedWithExpected(for item: ChatTrainyardItem, includeExpected: Bool) -> some View {
        HStack(spacing: 3) {
            clockView(for: item)
            if includeExpected, let expected = item.expectedSeconds, expected > 0, item.isLive {
                Text("/ ~\(NativeTrainSnapshot.elapsedText(expected))")
                    .foregroundStyle(.ripul(.textTertiary))
                    .fixedSize()
            }
        }
        .font(.ripul(.caption2).monospacedDigit())
        .foregroundStyle(.ripul(.textSecondary))
    }

    @ViewBuilder
    private func expandedRow(item: ChatTrainyardItem, chatId: String) -> some View {
        let accent = tintColor(for: item)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                if item.indentLevel > 0 {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.ripulIcon(.caption2))
                        .foregroundStyle(.ripul(.textTertiary))
                }
                RenderServerPulsingSymbol(
                    systemName: symbol(for: item),
                    color: accent,
                    animates: item.state == .running,
                    pointSize: 12,
                    canvasWidth: 16,
                    canvasHeight: 15
                )
                .accessibilityHidden(true)

                Text(item.title)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(1)
                    .layoutPriority(1)

                statusBadge(for: item, accent: accent)

                Spacer(minLength: 4)

                elapsedWithExpected(for: item, includeExpected: true)
            }

            expandedItemBody(item: item, chatId: chatId)
        }
        .padding(.leading, CGFloat(12 + item.indentLevel * 14))
        .padding(.trailing, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func expandedItemBody(item: ChatTrainyardItem, chatId: String) -> some View {
        let accent = tintColor(for: item)
        VStack(alignment: .leading, spacing: 6) {
            if let why = item.why {
                Text(why)
                    .font(.ripul(.caption2))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(3)
            }

            if let detail = item.expandedDetail {
                Text(detail)
                    .font(.ripul(.caption2))
                    .foregroundStyle(detailColor(for: item))
                    .lineLimit(2)
            }

            progressTrack(for: item, accent: accent)

            if !item.recentLogLines.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(item.recentLogLines.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.ripul(.caption2, family: .code))
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color.ripul(.textQuaternary).opacity(0.32), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityIdentifier("ChatTrainyardPanel.logPreview")
            }

            if !item.artifacts.isEmpty || item.processSummary != nil || item.machineName != nil {
                NativeJobMetaFlowLayout(horizontalSpacing: 6, verticalSpacing: 4) {
                    if let machine = item.machineName, let procs = item.processSummary {
                        HStack(spacing: 4) {
                            Text("on \(machine)")
                                .foregroundStyle(.ripul(.textTertiary))
                            Text("·")
                                .foregroundStyle(.ripul(.textTertiary))
                            Text(procs)
                                .monospacedDigit()
                                .foregroundStyle(item.attention == .heavy ? Color.ripul(.warning) : Color.ripul(.textTertiary))
                        }
                        .font(.ripul(.caption2))
                        .padding(.vertical, 1)
                    } else {
                        if let machine = item.machineName {
                            Text("on \(machine)")
                                .font(.ripul(.caption2))
                                .foregroundStyle(.ripul(.textTertiary))
                                .padding(.vertical, 1)
                        }
                        if let procs = item.processSummary {
                            Text(procs)
                                .font(.ripul(.caption2))
                                .monospacedDigit()
                                .foregroundStyle(item.attention == .heavy ? Color.ripul(.warning) : Color.ripul(.textTertiary))
                                .padding(.vertical, 1)
                        }
                    }
                    ForEach(item.artifacts.prefix(3)) { artifact in
                        Text("✓ \(artifact.name)")
                            .font(.ripul(.caption2, weight: .medium))
                            .foregroundStyle(.ripul(.success))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.ripul(.success).opacity(0.14), in: Capsule())
                    }
                }
            }

            let resolvedTarget = item.openTarget(fallbackMachineId: fallbackMachineId)
            NativeJobMetaFlowLayout(horizontalSpacing: 8, verticalSpacing: 6) {
                if let target = resolvedTarget {
                    Button {
                        NotificationCenter.default.post(name: .ripulTrainRowOpened, object: nil, userInfo: target)
                    } label: {
                        Label("Details", systemImage: "doc.text.magnifyingglass")
                            .font(.ripul(.caption2, weight: .semibold))
                            .foregroundStyle(.ripul(.accent))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("ChatTrainyardPanel.details")
                }

                Button {
                    item.helpSection.open()
                } label: {
                    Label("Help", systemImage: "questionmark.circle")
                        .font(.ripul(.caption2, weight: .semibold))
                        .foregroundStyle(.ripul(.accent))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.ripul(.accent).opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Help: \(item.helpSection.label)")
                .accessibilityIdentifier("ChatTrainyardPanel.helpLink")

                if item.canBuildAnyway {
                    quickActionPill("Build anyway", tint: .ripul(.warning)) {
                        confirmingAction = PendingAction(
                            action: "force",
                            title: "Build with uncommitted files?",
                            confirmLabel: "Build anyway",
                            message: "Builds the checkout as it is now, uncommitted files and all.",
                            destructive: false,
                            item: item
                        )
                    }
                } else if item.canForce {
                    quickActionPill("Arrive now", tint: .ripul(.warning)) {
                        confirmingAction = PendingAction(
                            action: "force",
                            title: "Run arrival step now?",
                            confirmLabel: "Arrive now",
                            message: "Runs the waiting arrival step immediately without waiting for other agents to finish.",
                            destructive: true,
                            item: item
                        )
                    }
                }

                if item.canRunNow {
                    quickActionPill("Run now", tint: .ripul(.warning)) {
                        confirmingAction = PendingAction(
                            action: "batchNow",
                            title: "Run batch now?",
                            confirmLabel: "Run now",
                            message: "Runs this batch on Macs currently in use instead of waiting for spare capacity.",
                            destructive: false,
                            item: item
                        )
                    }
                }

                if item.canRetryBatch {
                    quickActionPill("Retry failed", tint: .ripul(.accent)) {
                        dispatchAction("batchRetry", item: item, chatId: chatId)
                    }
                }

                if item.canStop {
                    quickActionPill("Stop", tint: .ripul(.danger)) {
                        confirmingAction = PendingAction(
                            action: "stopJob",
                            title: "Stop \(item.title)?",
                            confirmLabel: "Stop job",
                            message: "Stops this Trainyard job now. The chat will be notified that it was stopped.",
                            destructive: true,
                            item: item
                        )
                    }
                } else if item.canCancelBatch {
                    quickActionPill("Cancel", tint: .ripul(.danger)) {
                        confirmingAction = PendingAction(
                            action: "batchCancel",
                            title: "Cancel batch?",
                            confirmLabel: "Cancel batch",
                            message: "Stops running items and cancels queued items in this batch.",
                            destructive: true,
                            item: item
                        )
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func quickActionPill(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.ripul(.caption2, weight: .semibold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func progressTrack(for item: ChatTrainyardItem, accent: Color) -> some View {
        if item.isLive, item.kind == .train, item.stepsTotal > 0 {
            HStack(spacing: 4) {
                ForEach(0..<item.stepsTotal, id: \.self) { index in
                    Capsule()
                        .fill(index < item.stepsDone ? accent : Color.ripul(.textQuaternary))
                        .frame(maxWidth: 32)
                        .frame(height: 3)
                }
                Spacer(minLength: 0)
            }
            .accessibilityHidden(true)
        } else if item.isLive, let fraction = item.progressFraction {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.ripul(.textQuaternary).opacity(0.6))
                    .frame(height: 3.5)
                if let buffer = item.progressBufferFraction, buffer > fraction {
                    Capsule()
                        .fill(accent.opacity(0.35))
                        .frame(height: 3.5)
                        .scaleEffect(x: max(0.02, buffer), y: 1, anchor: .leading)
                }
                Capsule()
                    .fill(accent)
                    .frame(height: 3.5)
                    .scaleEffect(x: max(0.02, fraction), y: 1, anchor: .leading)
            }
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func clockView(for item: ChatTrainyardItem) -> some View {
        if let since = item.since, item.isLive {
            // System timer ticks on the render server without driving SwiftUI body re-evaluations.
            Text(since, style: .timer)
                .ripulText()
                .multilineTextAlignment(.trailing)
        } else if let elapsed = item.elapsed {
            Text(NativeTrainSnapshot.elapsedText(elapsed))
                .ripulText()
        }
    }

    private func dispatchAction(_ action: String, item: ChatTrainyardItem, chatId: String) {
        var payload: [String: Any] = [
            "type": "agent-framework:trainyard:action",
            "chatId": chatId,
            "action": action,
        ]
        if let jobId = item.jobId { payload["jobId"] = jobId }
        if let projectId = item.projectId { payload["projectId"] = projectId }
        if let trainId = item.trainId { payload["trainId"] = trainId }
        if let batchId = item.batchId { payload["batchId"] = batchId }
        bridge.send(payload)
    }

    private func symbol(for item: ChatTrainyardItem) -> String {
        switch item.state {
        case .done:
            return "checkmark.circle.fill"
        case .failed:
            return "xmark.octagon.fill"
        case .waiting:
            return item.kind == .train ? "tram.fill" : "hourglass"
        case .running:
            if item.attention != nil { return "exclamationmark.triangle.fill" }
            switch item.kind {
            case .train: return "tram.fill"
            case .batch: return "square.stack.3d.up.fill"
            case .poolWait: return "hourglass"
            case .buildLease: return "hammer.fill"
            case .job:
                switch item.workCategory {
                case .test: return "testtube.2"
                case .build: return "hammer.fill"
                case .release: return "shippingbox.fill"
                case .device: return "iphone"
                case .job: return "gearshape.2"
                }
            }
        }
    }

    private func tintColor(for item: ChatTrainyardItem) -> Color {
        if item.attention != nil { return .ripul(.warning) }
        switch item.state {
        case .waiting: return .ripul(.warning)
        case .running: return .ripul(.info)
        case .done: return .ripul(.success)
        case .failed: return .ripul(.danger)
        }
    }

    private func detailColor(for item: ChatTrainyardItem) -> Color {
        if item.state == .failed { return .ripul(.danger) }
        if item.state == .waiting || item.attention != nil { return .ripul(.warning) }
        return .ripul(.textSecondary)
    }
}

/// Liquid Glass container matching `ActiveThreadBar` and `NativeChatInput` without nested glass or offscreen rounded clips.
@available(iOS 17.0, macOS 14.0, *)
private struct ChatTrainyardGlassCardModifier: ViewModifier {
    let accent: Color
    let hasAttention: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if #available(iOS 26.0, macOS 26.0, *) {
            content
                // scroll-ok: single pinned Liquid Glass card above chat composer, mounted only while Trainyard work is active
                .ripulGlassEffect(.regular.interactive(), in: shape, site: "chatTrainyardPanel")
                .overlay {
                    shape.strokeBorder(accent.opacity(hasAttention ? 0.55 : 0.28), lineWidth: 1)
                }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(accent.opacity(hasAttention ? 0.5 : 0.24), lineWidth: 1)
                }
        }
    }
}
