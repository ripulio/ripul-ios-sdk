import SwiftUI
import Combine

struct NativeToolStripItem: Decodable, Equatable, Identifiable {
    let id: String
    let label: String
    let count: Int
    let rendererName: String?
    let symbol: String?
    var defaultAction: ToolDefaultAction? = nil
    var status: String? = nil
}

struct NativeToolStripSnapshot: Decodable, Equatable {
    let ownerId: String
    let chatId: String
    let groupId: String
    let updatedAt: Double
    var tools: [NativeToolStripItem]
    /// The web still hides this row's copy from before a chat re-entry: the
    /// strip goes straight in, with no crossfade to run against.
    var warm: Bool? = nil

    var scope: String { ownerId + ":" + groupId }
    var totalCalls: Int { tools.reduce(0) { $0 + $1.count } }
}

/// Only this leaf publishes during tool bursts. Never publish these values on
/// AgentBridge: doing so invalidates the WKWebView host during its animations.
@MainActor
public final class NativeToolStripStore: ObservableObject {
    @Published private(set) var display: NativeToolStripSnapshot?
    @Published private(set) var collapsed = false
    private(set) var usesDOMAnchor = false
    @Published private(set) var anchored = false
    var presentationChanged: ((Bool) -> Void)?
    var scopeChanged: (() -> Void)?

    func enableDOMAnchor() { usesDOMAnchor = true }
    func setAnchored(_ value: Bool) {
        guard anchored != value else { return }
        anchored = value
        acknowledge()
    }
    private var latest: NativeToolStripSnapshot?
    var latestGroup: NativeChatToolGroup?
    private var idleTask: Task<Void, Never>?
    private var reorderTask: Task<Void, Never>?
    private var send: (([String: Any]) -> Void)?
    private var presented = false
    var isPresented: Bool { presented }
    /// Scope (`ownerId:groupId`) currently latched collapsed. Once a row
    /// collapses into its summary pill, it stays collapsed across further tool
    /// updates and detached store recreations until the user taps `expand()`
    /// (or the scope changes / drops to a single lozenge).
    private var collapsedScope: String?
    private var revealed: (scope: String, activity: Double)?
    private var consumedTouch = false

    /// Preserves collapsed and manually expanded state when `NativeChatRowStateRegistry`
    /// recreates a detached store for the same row/group.
    func preserveState(from previous: NativeToolStripStore) {
        collapsedScope = previous.collapsedScope
        revealed = previous.revealed
    }

    func receive(_ message: [String: Any], now: Double = Date().timeIntervalSince1970 * 1000) {
        guard let data = try? JSONSerialization.data(withJSONObject: message),
              let next = try? JSONDecoder().decode(NativeToolStripSnapshot.self, from: data) else { return }
        receive(next, now: now)
    }

    func receive(_ next: NativeToolStripSnapshot, now: Double = Date().timeIntervalSince1970 * 1000,
                 debounceReordering: Bool = false) {
        guard !next.ownerId.isEmpty, !next.chatId.isEmpty, !next.groupId.isEmpty,
              !next.tools.isEmpty, next.updatedAt.isFinite,
              next.tools.allSatisfy({ !$0.id.isEmpty && !$0.label.isEmpty && $0.count > 0 }),
              Set(next.tools.map(\.id)).count == next.tools.count else { return }
        let previous = latest
        let scopeChanged = previous?.scope != next.scope || previous?.chatId != next.chatId
        let toolsChanged = scopeChanged || previous?.tools != next.tools
        latest = next
        if collapsedScope != next.scope { collapsedScope = nil }
        if revealed?.scope != next.scope { revealed = nil }
        if toolsChanged {
            if debounceReordering, !scopeChanged, presented, !collapsed, let previous, let display {
                updateOrder(from: previous, to: next, showing: display)
            } else {
                cancelReorder()
                display = next
            }
        }
        if toolsChanged || previous?.updatedAt != next.updatedAt {
            if revealed?.activity != next.updatedAt { revealed = nil }
            scheduleIdle(now: now)
        }
        if scopeChanged { self.scopeChanged?(); acknowledge() }
    }

    /// Keep existing buttons in their relative order while calls arrive. New groups
    /// enter at the leading edge immediately. Always use fresh counts, actions and status.
    private func updateOrder(from previous: NativeToolStripSnapshot, to next: NativeToolStripSnapshot,
                             showing current: NativeToolStripSnapshot) {
        let arrived = next.totalCalls > previous.totalCalls
        guard arrived || reorderTask != nil else {
            display = next
            return
        }

        var byID = Dictionary(uniqueKeysWithValues: next.tools.map { ($0.id, $0) })
        let existing = current.tools.compactMap { byID.removeValue(forKey: $0.id) }
        var held = next
        held.tools = next.tools.filter { byID[$0.id] != nil } + existing
        if held.tools != current.tools { display = held }
        guard held.tools != next.tools else {
            cancelReorder()
            return
        }

        // Neither results nor spinner changes should prolong the quiet period.
        guard arrived else { return }
        cancelReorder()
        reorderTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.settleOrder()
        }
    }

    private func cancelReorder() {
        reorderTask?.cancel()
        reorderTask = nil
    }

    private func settleOrder() {
        guard reorderTask != nil else { return }
        cancelReorder()
        display = latest
    }

    func present(send: @escaping ([String: Any]) -> Void) {
        self.send = send
        presented = true
        presentationChanged?(true)
        scheduleIdle(now: Date().timeIntervalSince1970 * 1000)
        acknowledge()
    }

    func updateHandler(_ send: @escaping ([String: Any]) -> Void) {
        self.send = send
    }

    func hide() {
        presented = false
        settleOrder()
        idleTask?.cancel()
        idleTask = nil
        presentationChanged?(false)
        acknowledge()
        send = nil
    }

    func clear(ownerId: String? = nil) {
        guard ownerId == nil || latest?.ownerId == ownerId else { return }
        if let latest {
            send?(["type": "agent-framework:toolStrip:visibility", "ownerId": latest.ownerId,
                   "groupId": latest.groupId, "visible": false])
        }
        idleTask?.cancel()
        idleTask = nil
        cancelReorder()
        latest = nil
        latestGroup = nil
        display = nil
        scopeChanged?()
        collapsedScope = nil
        revealed = nil
        setCollapsed(false)
    }

    func beginToolTouch() { consumedTouch = false }

    func select(_ id: String, fromTouch: Bool = false) {
        guard !fromTouch || !consumedTouch else { return }
        guard let latest, latest.tools.contains(where: { $0.id == id }) else { return }
        send?(["type": "agent-framework:toolStrip:select", "ownerId": latest.ownerId,
               "groupId": latest.groupId, "toolId": id])
    }

    func performDefault(_ id: String, actionId: String, fromTouch: Bool = false) {
        guard let latest, latest.tools.contains(where: { $0.id == id && $0.defaultAction?.id == actionId }) else { return }
        if fromTouch { consumedTouch = true }
        send?(["type": "agent-framework:toolStrip:defaultAction", "ownerId": latest.ownerId,
               "groupId": latest.groupId, "toolId": id, "actionId": actionId])
    }

    func expand() {
        collapsedScope = nil
        if let latest { revealed = (scope: latest.scope, activity: latest.updatedAt) }
        idleTask?.cancel()
        idleTask = nil
        setCollapsed(false)
    }

    private func acknowledge() {
        guard let latest else { return }
        send?(["type": "agent-framework:toolStrip:visibility", "ownerId": latest.ownerId,
               "groupId": latest.groupId, "visible": presented && (!usesDOMAnchor || anchored)])
    }

    private func setCollapsed(_ next: Bool) {
        if next, let scope = latest?.scope {
            collapsedScope = scope
            settleOrder()
        }
        // @Published emits even for false -> false. A result heartbeat must
        // reset the deadline without redrawing the buttons already on screen.
        if collapsed != next { collapsed = next }
    }

    private func scheduleIdle(now: Double) {
        idleTask?.cancel()
        idleTask = nil
        guard let latest else { return }
        // A summary cannot simplify a single lozenge, even with many calls.
        // Also reopen a previously collapsed row if grouping reduces it to one.
        guard latest.tools.count > 1 else {
            collapsedScope = nil
            setCollapsed(false)
            return
        }
        // Once a row has collapsed into its summary pill, keep it collapsed
        // across further tool updates or busy work until the user taps expand().
        if collapsedScope == latest.scope {
            setCollapsed(true)
            return
        }
        guard !latest.tools.contains(where: { ToolTaskStatus.isBusy($0.status) }) else { setCollapsed(false); return }
        guard revealed?.scope != latest.scope || revealed?.activity != latest.updatedAt else { return }
        let remaining = max(0, min(20_000, latest.updatedAt + 20_000 - now))
        setCollapsed(remaining == 0)
        guard remaining > 0, presented else { return }
        idleTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000)) }
            catch { return }
            self?.setCollapsed(true)
        }
    }
}

struct NativeToolStrip: View {
    @ObservedObject var store: NativeToolStripStore
    let onEvent: ([String: Any]) -> Void
    @Environment(\.nativeChatRowPresence) private var presence

    var body: some View {
        let _ = ScrollChromeCounts.noteBody("ToolStrip")
        VStack(spacing: 0) {
            if !store.usesDOMAnchor { NativeToolStripContent(store: store) }
        }
        .onAppear { store.present(send: onEvent) }
        .onDisappear { store.hide() }
        // A chat row hidden far from the screen, where `onDisappear` does not run.
        .onChange(of: presence?.isShown ?? true) { _, shown in
            if shown { store.present(send: onEvent) } else { store.hide() }
        }
    }
}

struct NativeToolStripThinkingAccessory {
    let stepCount: Int
    let isStreaming: Bool
    let isExpanded: Bool
    let onToggle: () -> Void
}

struct NativeToolStripActivityAccessory: Identifiable {
    let id: String
    let symbol: String
    let title: String
    let count: Int
    let isExpanded: Bool
    let accessibilityBase: String
    let accessibilityIdentifier: String
    let onToggle: () -> Void
}

/// Shared inline toggle pill for folded working screenshots and folded status updates,
/// using the exact same Liquid Glass capsule grammar as `NativeThinkingPillButton`.
struct NativeActivityPillButton: View {
    let accessory: NativeToolStripActivityAccessory
    @ScaledMetric(relativeTo: .caption) private var pillLabelMinHeight: CGFloat = 18

    private var accessibilityText: String {
        let verb = accessory.isExpanded ? "Hide \(accessory.accessibilityBase)" : "Show \(accessory.accessibilityBase)"
        return accessory.count > 1 ? "\(verb), \(accessory.count)" : verb
    }

    var body: some View {
        Button(action: accessory.onToggle) {
            HStack(spacing: 6) {
                Image(systemName: accessory.symbol)
                    .foregroundStyle(accessory.isExpanded ? .ripul(.info) : .ripul(.textSecondary))
                Text(accessory.title)
                    .ripulText()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if accessory.count > 1 {
                    NativeActivityCountBadge(count: accessory.count)
                }
                Image(systemName: "chevron.down")
                    .font(.ripulIcon(size: 10, weight: .semibold))
                    .foregroundStyle(.ripul(.textTertiary))
                    .rotationEffect(.degrees(accessory.isExpanded ? 180 : 0))
            }
            .frame(minHeight: pillLabelMinHeight)
        }
        .modifier(ToolStripButtonStyle())
        .accessibilityLabel(accessibilityText)
        .accessibilityIdentifier(accessory.accessibilityIdentifier)
    }
}

/// Shared inline thinking toggle pill: used both beside a coalesced tool strip and on
/// standalone folded thinking rows so every activity pill in the stream obeys one grammar.
struct NativeThinkingPillButton: View {
    enum Surface {
        /// Standalone or on the activity strip: matches tool lozenges (Liquid Glass capsule).
        case canvas
        /// Inside an assistant message card: quiet flat capsule (never nests glass inside a card).
        case embedded
    }

    let stepCount: Int
    let isStreaming: Bool
    let isExpanded: Bool
    var surface: Surface = .canvas
    let action: () -> Void
    @ScaledMetric(relativeTo: .caption) private var pillLabelMinHeight: CGFloat = 18

    private var accessibilityText: String {
        if isStreaming {
            return stepCount > 1 ? "Thinking, \(stepCount) steps" : "Thinking"
        }
        let verb = isExpanded ? "Hide thinking" : "Show thinking"
        return stepCount > 1 ? "\(verb), \(stepCount) steps" : verb
    }

    var body: some View {
        switch surface {
        case .canvas:
            Button(action: action) {
                pillLabel
            }
            .modifier(ToolStripButtonStyle())
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("NativeChat.thinking.toggle")
        case .embedded:
            Button(action: action) {
                pillLabel
                    .font(.ripul(.caption, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.ripul(.text).opacity(0.06))
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier("NativeChat.thinking.toggle")
        }
    }

    private var pillLabel: some View {
        HStack(spacing: 6) {
            if isStreaming {
                RenderServerSpinner(color: .ripul(.info), size: 12)
            } else {
                Image(systemName: "brain.head.profile")
                    .foregroundStyle(isExpanded ? .ripul(.info) : .ripul(.textSecondary))
            }
            Text(isStreaming ? "Thinking…" : "Thinking")
                .ripulText()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            if stepCount > 1 {
                NativeActivityCountBadge(count: stepCount)
            }
            Image(systemName: "chevron.down")
                .font(.ripulIcon(size: 10, weight: .semibold))
                .foregroundStyle(.ripul(.textTertiary))
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
        }
        .frame(minHeight: pillLabelMinHeight)
    }
}

/// Shared monospaced count badge for repeated tools and coalesced thinking steps.
struct NativeActivityCountBadge: View {
    let count: Int
    @ScaledMetric(relativeTo: .caption2) private var badgeMinSize: CGFloat = 16

    var body: some View {
        Text("\(count)").ripulText()
            .font(.ripul(.caption2, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .frame(minWidth: badgeMinSize, minHeight: badgeMinSize)
            .background(.ripul(.textQuaternary), in: Capsule())
    }
}

/// Hugs the child's intrinsic width up to `maxWidth`, then truncates — unlike
/// `.frame(maxWidth:)` which greedily expands short labels to `maxWidth` outside
/// a horizontal `ScrollView`. Never re-measures inside `placeSubviews`.
struct MaxWidthCapLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let cap = proposal.width.map { min($0, maxWidth) } ?? maxWidth
        let ideal = child.sizeThatFits(.unspecified)
        if ideal.width <= cap {
            return ideal
        }
        return child.sizeThatFits(ProposedViewSize(width: cap, height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

struct NativeToolStripContent: View {
    @ObservedObject var store: NativeToolStripStore
    var onButtonFrames: (([String: CGRect]) -> Void)? = nil
    var thinkingAccessory: NativeToolStripThinkingAccessory? = nil
    var extraAccessories: [NativeToolStripActivityAccessory] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressRegions = ToolPressRegions()
    @ScaledMetric(relativeTo: .caption) private var pillLabelMinHeight: CGFloat = 18
    /// `NativeChatPerformance.toolStripFramesByGeometryChange`, read when the strip is made.
    private let framesByGeometryChange = NativeChatPerformance.isEnabled(.toolStripFramesByGeometryChange)

    var body: some View {
        let _ = MainThreadSampler.count("ToolStrip.body")
        let needsButtonFrames = onButtonFrames != nil || (store.display?.tools.contains { $0.defaultAction != nil } ?? false)
        let accessoryCount = (thinkingAccessory != nil ? 1 : 0) + extraAccessories.count
        let hasAccessories = accessoryCount > 0
        Group {
            if let snapshot = store.display {
                if store.collapsed {
                    if accessoryCount > 1 {
                        ScrollView(.horizontal) {
                            ToolStripGlassGroup {
                                HStack(spacing: 8) {
                                    summaryButton(for: snapshot)
                                        .background {
                                            if onButtonFrames != nil { buttonFrame("summary") }
                                        }
                                    if let thinking = thinkingAccessory {
                                        thinkingButton(thinking)
                                    }
                                    ForEach(extraAccessories) { accessory in
                                        NativeActivityPillButton(accessory: accessory)
                                    }
                                }
                            }
                            .padding(.trailing, 2)
                            .frame(height: 44)
                        }
                        .scrollIndicators(.hidden)
                        .frame(height: 44)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("NativeToolStrip")
                    } else {
                        HStack(spacing: 0) {
                            if hasAccessories {
                                ToolStripGlassGroup {
                                    HStack(spacing: 8) {
                                        summaryButton(for: snapshot)
                                            .background {
                                                if onButtonFrames != nil { buttonFrame("summary") }
                                            }
                                        if let thinking = thinkingAccessory {
                                            thinkingButton(thinking)
                                        }
                                        ForEach(extraAccessories) { accessory in
                                            NativeActivityPillButton(accessory: accessory)
                                        }
                                    }
                                }
                            } else {
                                summaryButton(for: snapshot)
                                    .background {
                                        if onButtonFrames != nil { buttonFrame("summary") }
                                    }
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(height: 44)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("NativeToolStrip")
                    }
                } else if snapshot.tools.count == 1, onButtonFrames == nil, accessoryCount <= 1, snapshot.tools[0].label.count <= (hasAccessories ? 16 : 24) {
                    HStack(spacing: 0) {
                        if hasAccessories {
                            ToolStripGlassGroup {
                                HStack(spacing: 8) {
                                    toolButton(snapshot.tools[0], needsButtonFrames: needsButtonFrames)
                                    if let thinking = thinkingAccessory {
                                        thinkingButton(thinking)
                                    }
                                    ForEach(extraAccessories) { accessory in
                                        NativeActivityPillButton(accessory: accessory)
                                    }
                                }
                            }
                        } else {
                            toolButton(snapshot.tools[0], needsButtonFrames: needsButtonFrames)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 44)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("NativeToolStrip")
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            ToolStripGlassGroup { HStack(spacing: 8) {
                                ForEach(snapshot.tools) { tool in
                                    toolButton(tool, needsButtonFrames: needsButtonFrames)
                                        .id(tool.id)
                                        .transition(reduceMotion ? .identity : .move(edge: .leading).combined(with: .opacity))
                                }
                                if let thinking = thinkingAccessory {
                                    thinkingButton(thinking)
                                }
                                ForEach(extraAccessories) { accessory in
                                    NativeActivityPillButton(accessory: accessory)
                                }
                            } }
                            .padding(.trailing, 2)
                            .frame(height: 44)
                            .animation((reduceMotion || !store.isPresented) ? nil : .smooth(duration: 0.3), value: snapshot.tools.map(\.id))
                        }
                        .scrollIndicators(.hidden)
                        // New row identities reset horizontal position. Updates in
                        // the same row leave an intentionally scrolled strip alone.
                        .id(snapshot.scope)
                        .onChange(of: store.collapsed) { _, collapsed in
                            if !collapsed, let first = snapshot.tools.first { proxy.scrollTo(first.id, anchor: .leading) }
                        }
                    }
                    .frame(height: 44)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("NativeToolStrip")
                }
            }
        }
        .animation((reduceMotion || !store.isPresented) ? nil : .easeInOut(duration: 0.18), value: store.collapsed)
        .modifier(ToolStripFrameTrackingModifier(
            active: needsButtonFrames && (!store.collapsed || onButtonFrames != nil),
            store: store,
            pressRegions: pressRegions,
            onButtonFrames: onButtonFrames
        ))
    }

    @ViewBuilder private func thinkingButton(_ accessory: NativeToolStripThinkingAccessory) -> some View {
        NativeThinkingPillButton(
            stepCount: accessory.stepCount,
            isStreaming: accessory.isStreaming,
            isExpanded: accessory.isExpanded,
            surface: .canvas,
            action: accessory.onToggle
        )
    }

    /// The symbol always determines the layout, even when the spinner takes its place.
    private func toolIcon<Indicator: View>(_ symbol: String, indicator: Indicator?) -> some View {
        Image(systemName: symbol)
            .foregroundStyle(.ripul(.textSecondary))
            .frame(minWidth: 12)
            .opacity(indicator == nil ? 1 : 0)
            .overlay { indicator }
            .animation(nil, value: indicator != nil)
    }

    @ViewBuilder private func toolButton(_ tool: NativeToolStripItem, needsButtonFrames: Bool) -> some View {
        ToolDefaultActionButton(action: { store.select(tool.id, fromTouch: true) },
            defaultAction: tool.defaultAction.map { action in { store.performDefault(tool.id, actionId: action.id) } },
            defaultActionTitle: tool.defaultAction?.title) {
            HStack(spacing: 6) {
                toolIcon(tool.symbol ?? ToolIconMap.symbol(for: tool.rendererName ?? "tool"),
                         indicator: tool.status.map { ToolTaskStatus(status: $0) })
                MaxWidthCapLayout(maxWidth: 240) {
                    Text(tool.label).ripulText().lineLimit(1)
                }
                if tool.count > 1 {
                    NativeActivityCountBadge(count: tool.count)
                }
            }
            .frame(minHeight: pillLabelMinHeight)
        }
        .accessibilityLabel("\(tool.label)\(tool.status.map { ", " + ToolTaskStatus.title($0) } ?? ""), \(tool.count) \(tool.count == 1 ? "call" : "calls")")
        .accessibilityHint(tool.defaultAction.map { "Open tool details. Touch and hold to \($0.title)." } ?? "Open tool details")
        .accessibilityIdentifier("NativeToolStrip.tool.\(tool.id)")
        .accessibilityAction { store.select(tool.id) }
        .modifier(ToolStripButtonStyle())
        .background {
            if needsButtonFrames { buttonFrame(tool.id) }
        }
    }

    @ViewBuilder private func summaryButton(for snapshot: NativeToolStripSnapshot) -> some View {
        let totalCalls = snapshot.totalCalls
        let hasBusyTool = snapshot.tools.contains { ToolTaskStatus.isBusy($0.status) }
        Button(action: store.expand) {
            HStack(spacing: 6) {
                toolIcon("wrench.and.screwdriver", indicator: hasBusyTool ? RenderServerSpinner(size: 12) : nil)
                Text("\(totalCalls) tool \(totalCalls == 1 ? "call" : "calls")")
                    .ripulText()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.right")
                    .font(.ripulIcon(size: 10, weight: .semibold))
                    .foregroundStyle(.ripul(.textTertiary))
            }
            .frame(minHeight: pillLabelMinHeight)
        }
        .accessibilityLabel("\(totalCalls) tool \(totalCalls == 1 ? "call" : "calls")")
        .accessibilityHint("Show individual tools")
        .accessibilityIdentifier("NativeToolStrip.summary")
        .modifier(ToolStripButtonStyle())
    }

    @ViewBuilder private func buttonFrame(_ id: String) -> some View {
        if framesByGeometryChange {
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("NativeToolStrip.bounds")) } action: { frame in
                    guard pressRegions.frames[id] != frame else { return }
                    pressRegions.frames[id] = frame
                    onButtonFrames?(pressRegions.frames)
                }
                .onDisappear {
                    pressRegions.frames[id] = nil
                    onButtonFrames?(pressRegions.frames)
                }
        } else {
            GeometryReader { geometry in
                Color.clear.preference(key: ToolStripButtonFrames.self,
                    value: [id: geometry.frame(in: .named("NativeToolStrip.bounds"))])
            }
        }
    }
}

/// Retains Button's normal activation, while consuming the release after a recognised hold.
private struct ToolDefaultActionButton<Label: View>: View {
    let action: () -> Void
    let defaultAction: (() -> Void)?
    let defaultActionTitle: String?
    @ViewBuilder let label: () -> Label
    @GestureState private var pressing = false
    @State private var consumed = false

    var body: some View {
        #if os(iOS)
        Button(action: action, label: label)
            .accessibilityActions {
                if let defaultAction, let defaultActionTitle { Button(defaultActionTitle, action: defaultAction) }
            }
        #else
        Button { if consumed { consumed = false } else { action() } } label: { label() }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5, maximumDistance: 10)
                .updating($pressing) { value, state, _ in state = value }
                .onEnded { _ in consumed = true; defaultAction?() }, including: defaultAction == nil ? .none : .all)
            .onChange(of: pressing) { _, active in if active { consumed = false } }
            .accessibilityAction { action() }
            .accessibilityActions {
                if let defaultAction, let defaultActionTitle { Button(defaultActionTitle, action: defaultAction) }
            }
        #endif
    }
}

/// Attaches the coordinate space, long-press recognizer, and preference listener only
/// when a tool strip has a default long-press action or an external frame callback.
private struct ToolStripFrameTrackingModifier: ViewModifier {
    let active: Bool
    let store: NativeToolStripStore
    let pressRegions: ToolPressRegions
    let onButtonFrames: (([String: CGRect]) -> Void)?

    func body(content: Content) -> some View {
        if active {
            content
                .coordinateSpace(name: "NativeToolStrip.bounds")
                .background(ToolStripLongPressReceiver(store: store, regions: pressRegions))
                .onPreferenceChange(ToolStripButtonFrames.self) { pressRegions.frames = $0; onButtonFrames?($0) }
        } else {
            content
        }
    }
}

/// Geometry is read at gesture time, without publishing during native scrolling.
private final class ToolPressRegions { var frames: [String: CGRect] = [:] }

#if os(iOS)
import UIKit

/// UIKit arbitrates the hold against the ancestor scroll pan. The store consumes
/// the recognised hold's release; a SwiftUI simultaneous hold made drags tap.
private struct ToolStripLongPressReceiver: UIViewRepresentable {
    let store: NativeToolStripStore
    let regions: ToolPressRegions
    func makeUIView(context: Context) -> Receiver {
        let view = Receiver()
        view.isUserInteractionEnabled = false
        view.onTouchBegan = { [weak store] in store?.beginToolTouch() }
        view.actionAt = { [weak store] point in
            guard let store, !store.collapsed, let tools = store.display?.tools,
                  let tool = tools.first(where: { regions.frames[$0.id]?.contains(point) == true }),
                  let action = tool.defaultAction else { return nil }
            return { [weak store] in store?.performDefault(tool.id, actionId: action.id, fromTouch: true) }
        }
        return view
    }
    func updateUIView(_ view: Receiver, context: Context) {}
    static func dismantleUIView(_ view: Receiver, coordinator: ()) { view.detach() }

    final class Receiver: UIView, UIGestureRecognizerDelegate {
        var actionAt: ((CGPoint) -> (() -> Void)?)?
        var onTouchBegan: (() -> Void)?
        private var held: (() -> Void)?
        private lazy var hold: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(recognized))
            gesture.minimumPressDuration = 0.5
            gesture.allowableMovement = 10
            gesture.cancelsTouchesInView = true
            gesture.delegate = self
            return gesture
        }()
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { detach(); return }
            // Attach to the containing controller, so the recognizer observes
            // touches in sibling SwiftUI buttons; its delegate limits the region.
            var responder: UIResponder? = self
            while let current = responder {
                if let controller = current as? UIViewController {
                    if hold.view !== controller.view { hold.view?.removeGestureRecognizer(hold); controller.view.addGestureRecognizer(hold) }
                    return
                }
                responder = current.next
            }
        }
        func detach() { hold.view?.removeGestureRecognizer(hold); held = nil }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            onTouchBegan?()
            let point = touch.location(in: self)
            held = bounds.contains(point) ? actionAt?(point) : nil
            return held != nil
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // SwiftUI's press feedback recognizer begins immediately. The hold
            // can coexist with it, while a scroll pan must still cancel the hold.
            !(other is UIPanGestureRecognizer)
        }
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let accepted = bounds.contains(gestureRecognizer.location(in: self)) && actionAt?(gestureRecognizer.location(in: self)) != nil
            return accepted
        }
        @objc private func recognized(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began { held?(); held = nil }
            if gesture.state == .cancelled || gesture.state == .failed || gesture.state == .ended { held = nil }
        }
    }
}
#else
private struct ToolStripLongPressReceiver: View {
    let store: NativeToolStripStore
    let regions: ToolPressRegions
    var body: some View { EmptyView() }
}
#endif

private struct ToolStripButtonFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// The strip's glass buttons as one group while `NativeChatPerformance.toolStripGlassGroup` is
/// on: spacing 0, so each keeps its own capsule and stays pressable as before. Off, each button
/// is drawn on its own.
struct ToolStripGlassGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, macOS 26.0, *), NativeChatPerformance.isEnabled(.toolStripGlassGroup),
           NativeChatPerformance.isEnabled(.glassToolButtons) {
            GlassEffectContainer(spacing: 0) { content }
        } else {
            content
        }
    }
}

struct ToolStripButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        // Settings > Debug > Native Chat Performance > Glass tool buttons: off for an A/B of
        // what the glass costs the GPU while a chat full of tool calls scrolls.
        if #available(iOS 26.0, macOS 26.0, *), NativeChatPerformance.isEnabled(.glassToolButtons) {
            #if targetEnvironment(macCatalyst)
            // Catalyst's built-in glass button fills with the window accent, even
            // with Glass.tint(.clear). Draw genuine neutral glass around the label
            // instead; keep this platform choice separate from the shared theme.
            content.buttonStyle(ToolStripNeutralGlassStyle())
            #else
            content.font(.ripul(.caption, weight: .medium)).buttonStyle(.glass)
                .buttonBorderShape(.capsule).controlSize(.regular)
            #endif
        } else {
            content.font(.ripul(.caption, weight: .medium)).buttonStyle(.bordered).buttonBorderShape(.capsule)
        }
    }
}

#if targetEnvironment(macCatalyst)
@available(iOS 26.0, *)
private struct ToolStripNeutralGlassStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.ripul(size: 12, weight: .medium))
            .foregroundStyle(.ripul(.text))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .ripulGlassEffect(.regular.interactive(), in: .capsule, site: "toolstrip")
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            // The material stays compact; the whole original row remains tappable.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
#endif
