import Observation
import SwiftUI

/// Configuration for the inline conversation audience switcher embedded in `NativeChatInput`.
@available(iOS 16.0, macOS 14.0, *)
public struct RipulComposerConversationMode {
    public let mode: String
    public let pending: Bool
    public let agentLabelProvider: @MainActor () -> String?
    public let onChange: (String) -> Void
    public let onMention: (() -> Void)?

    public init(
        mode: String,
        pending: Bool = false,
        agentLabel: String? = nil,
        onChange: @escaping (String) -> Void,
        onMention: (() -> Void)? = nil
    ) {
        self.mode = mode
        self.pending = pending
        self.agentLabelProvider = { agentLabel }
        self.onChange = onChange
        self.onMention = onMention
    }

    public init(
        mode: String,
        pending: Bool = false,
        agentLabelProvider: @escaping @MainActor () -> String?,
        onChange: @escaping (String) -> Void,
        onMention: (() -> Void)? = nil
    ) {
        self.mode = mode
        self.pending = pending
        self.agentLabelProvider = agentLabelProvider
        self.onChange = onChange
        self.onMention = onMention
    }
}

/// Compact left-aligned typing pill rendered above the composer only when someone else is typing.
@available(iOS 16.0, macOS 14.0, *)
public struct RipulConversationTypingPill: View {
    let typingLabel: String

    public init(typingLabel: String) {
        self.typingLabel = typingLabel
    }

    public var body: some View {
        if !typingLabel.isEmpty {
            HStack {
                Text(typingLabel)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 28)
                    .background { ConversationPillBacking() }
                    .opacity(ConversationPillLookStore.shared.look == .hidden ? 0 : 1)
                    .accessibilityIdentifier("conversation.typing")
                Spacer(minLength: 0)
            }
        }
    }
}

/// Identifies a subview's role in the two-row composer button bar so the mode switcher stays
/// immediately to the left of trailing Send / Pause / Comment actions while shrinking cleanly.
@available(iOS 16.0, macOS 14.0, *)
enum ComposerToolbarRole: Sendable {
    case leading
    case shortcuts
    case modeSwitcher
    case trailing
}

@available(iOS 16.0, macOS 14.0, *)
private struct ComposerToolbarRoleKey: LayoutValueKey {
    static let defaultValue: ComposerToolbarRole = .leading
}

@available(iOS 16.0, macOS 14.0, *)
extension View {
    func composerToolbarRole(_ role: ComposerToolbarRole) -> some View {
        layoutValue(key: ComposerToolbarRoleKey.self, value: role)
    }
}

/// Probe used by unit tests to inspect exact frames of the inline mode switcher, `@ Agent`
/// button, trailing action buttons, and toolbar bounds in the composer button bar.
@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class ComposerModeProbe {
    var rowBounds: CGRect = .zero
    var modeFrame: CGRect = .zero
    var mentionFrame: CGRect = .zero
    var trailingFrame: CGRect = .zero
    var modeWidth: CGFloat = 0
    var mentionWidth: CGFloat = 0
}

@available(iOS 16.0, macOS 14.0, *)
private struct ComposerModeProbeKey: EnvironmentKey {
    static let defaultValue: ComposerModeProbe? = nil
}

@available(iOS 16.0, macOS 14.0, *)
extension EnvironmentValues {
    var composerModeProbe: ComposerModeProbe? {
        get { self[ComposerModeProbeKey.self] }
        set { self[ComposerModeProbeKey.self] = newValue }
    }
}

/// Single-pass responsive label for the mode switcher pill:
/// - Full text (`📌 Release +1 ⌄` / `Group ⌄`) when room permits
/// - Tail-truncated text down to `minTitleWidth` when room tightens
/// - Compact `icon + ⌄` when text won't fit
/// - Icon-only circle when ultra-tight
@available(iOS 16.0, macOS 14.0, *)
struct ResponsiveModePillLabelLayout: Layout {
    let height: CGFloat

    private let hPadFull: CGFloat = 10
    private let iconTitleGap: CGFloat = 5
    private let titleChevronGap: CGFloat = 4
    private let hPadCompact: CGFloat = 9
    private let compactGap: CGFloat = 3

    private struct Metrics {
        let iconSize: CGSize
        let titleSize: CGSize
        let chevronSize: CGSize
        let fullWidth: CGFloat
        let minTextWidth: CGFloat
        let compactWidth: CGFloat
        let minCircleWidth: CGFloat
    }

    private func metrics(for subviews: Subviews) -> Metrics {
        let unconstrained = ProposedViewSize(width: nil, height: height)
        let iconSize = subviews.count > 0 ? subviews[0].sizeThatFits(unconstrained) : .zero
        let titleSize = subviews.count > 1 ? subviews[1].sizeThatFits(unconstrained) : .zero
        let chevronSize = subviews.count > 2 ? subviews[2].sizeThatFits(unconstrained) : .zero
        let fullWidth = ceil(hPadFull * 2 + iconSize.width + iconTitleGap + titleSize.width + titleChevronGap + chevronSize.width)
        let minTitleWidth = min(titleSize.width, 44)
        let minTextWidth = ceil(hPadFull * 2 + iconSize.width + iconTitleGap + minTitleWidth + titleChevronGap + chevronSize.width)
        let compactWidth = ceil(hPadCompact * 2 + iconSize.width + compactGap + chevronSize.width)
        let minCircleWidth = min(height, 32)
        return Metrics(
            iconSize: iconSize,
            titleSize: titleSize,
            chevronSize: chevronSize,
            fullWidth: fullWidth,
            minTextWidth: minTextWidth,
            compactWidth: compactWidth,
            minCircleWidth: minCircleWidth
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let m = metrics(for: subviews)
        guard let proposedWidth = proposal.width, !proposedWidth.isInfinite else {
            return CGSize(width: m.fullWidth, height: height)
        }
        if proposedWidth + 0.5 >= m.minTextWidth {
            return CGSize(width: min(m.fullWidth, proposedWidth), height: height)
        }
        if proposedWidth + 0.5 >= m.compactWidth {
            return CGSize(width: m.compactWidth, height: height)
        }
        return CGSize(width: max(m.minCircleWidth, min(height, proposedWidth)), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = metrics(for: subviews)
        let zeroProposal = ProposedViewSize(width: 0, height: 0)

        if bounds.width + 0.5 >= m.minTextWidth {
            let titleBudget = max(0, bounds.width - hPadFull * 2 - m.iconSize.width - iconTitleGap - titleChevronGap - m.chevronSize.width)
            let fittedTitle = subviews.count > 1
                ? subviews[1].sizeThatFits(ProposedViewSize(width: min(m.titleSize.width, titleBudget), height: height))
                : .zero
            let contentWidth = m.iconSize.width + iconTitleGap + fittedTitle.width + titleChevronGap + m.chevronSize.width
            let startX = bounds.minX + max(hPadFull, (bounds.width - contentWidth) / 2)
            if subviews.count > 0 {
                subviews[0].place(at: CGPoint(x: startX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(m.iconSize))
            }
            if subviews.count > 1 {
                subviews[1].place(
                    at: CGPoint(x: startX + m.iconSize.width + iconTitleGap, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(width: fittedTitle.width, height: fittedTitle.height)
                )
            }
            if subviews.count > 2 {
                subviews[2].place(
                    at: CGPoint(x: startX + m.iconSize.width + iconTitleGap + fittedTitle.width + titleChevronGap, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(m.chevronSize)
                )
            }
        } else if bounds.width + 0.5 >= m.compactWidth {
            let contentWidth = m.iconSize.width + compactGap + m.chevronSize.width
            let startX = bounds.minX + (bounds.width - contentWidth) / 2
            if subviews.count > 0 {
                subviews[0].place(at: CGPoint(x: startX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(m.iconSize))
            }
            if subviews.count > 1 {
                subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: zeroProposal)
            }
            if subviews.count > 2 {
                subviews[2].place(
                    at: CGPoint(x: startX + m.iconSize.width + compactGap, y: bounds.midY),
                    anchor: .leading,
                    proposal: ProposedViewSize(m.chevronSize)
                )
            }
        } else {
            if subviews.count > 0 {
                subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(m.iconSize))
            }
            if subviews.count > 1 {
                subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: zeroProposal)
            }
            if subviews.count > 2 {
                subviews[2].place(at: bounds.origin, anchor: .topLeading, proposal: zeroProposal)
            }
        }
    }
}

/// Responsive label for the `@ Agent` quick-mention button (`@ Agent` when wide, `@` circle when narrow).
@available(iOS 16.0, macOS 14.0, *)
struct ResponsiveMentionLabelLayout: Layout {
    let height: CGFloat

    private let hPad: CGFloat = 10
    private let gap: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let unconstrained = ProposedViewSize(width: nil, height: height)
        let iconSize = subviews.count > 0 ? subviews[0].sizeThatFits(unconstrained) : .zero
        let textSize = subviews.count > 1 ? subviews[1].sizeThatFits(unconstrained) : .zero
        let fullWidth = ceil(hPad * 2 + iconSize.width + gap + textSize.width)
        guard let proposedWidth = proposal.width, !proposedWidth.isInfinite else {
            return CGSize(width: fullWidth, height: height)
        }
        if proposedWidth <= 0.5 {
            return .zero
        }
        if proposedWidth + 0.5 >= fullWidth {
            return CGSize(width: fullWidth, height: height)
        }
        return CGSize(width: min(height, proposedWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let unconstrained = ProposedViewSize(width: nil, height: height)
        let iconSize = subviews.count > 0 ? subviews[0].sizeThatFits(unconstrained) : .zero
        let textSize = subviews.count > 1 ? subviews[1].sizeThatFits(unconstrained) : .zero
        let fullWidth = ceil(hPad * 2 + iconSize.width + gap + textSize.width)
        let zeroProposal = ProposedViewSize(width: 0, height: 0)

        if bounds.width <= 0.5 {
            for subview in subviews {
                subview.place(at: bounds.origin, anchor: .topLeading, proposal: zeroProposal)
            }
            return
        }

        if bounds.width + 0.5 >= fullWidth {
            let contentWidth = iconSize.width + gap + textSize.width
            let startX = bounds.minX + (bounds.width - contentWidth) / 2
            if subviews.count > 0 {
                subviews[0].place(at: CGPoint(x: startX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(iconSize))
            }
            if subviews.count > 1 {
                subviews[1].place(at: CGPoint(x: startX + iconSize.width + gap, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(textSize))
            }
        } else {
            if subviews.count > 0 {
                subviews[0].place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(iconSize))
            }
            if subviews.count > 1 {
                subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: zeroProposal)
            }
        }
    }
}

/// Lays out `[mentionButton?, modeMenu]` giving the mode switcher priority and placing `@ Agent`
/// to its left when room allows.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerModeClusterLayout: Layout {
    let height: CGFloat
    private let gap: CGFloat = 6

    private struct Plan {
        let mentionWidth: CGFloat
        let spacing: CGFloat
        let modeWidth: CGFloat
        let totalWidth: CGFloat
    }

    private func plan(for proposedWidth: CGFloat?, subviews: Subviews) -> Plan {
        guard !subviews.isEmpty else {
            return Plan(mentionWidth: 0, spacing: 0, modeWidth: 0, totalWidth: 0)
        }
        if subviews.count == 1 {
            let modeSize = subviews[0].sizeThatFits(ProposedViewSize(width: proposedWidth, height: height))
            return Plan(mentionWidth: 0, spacing: 0, modeWidth: modeSize.width, totalWidth: modeSize.width)
        }

        let mention = subviews[0]
        let mode = subviews[1]
        let unconstrained = ProposedViewSize(width: nil, height: height)
        let mentionFull = mention.sizeThatFits(unconstrained)
        let modeFull = mode.sizeThatFits(unconstrained)

        guard let W = proposedWidth, !W.isInfinite else {
            return Plan(
                mentionWidth: mentionFull.width,
                spacing: gap,
                modeWidth: modeFull.width,
                totalWidth: mentionFull.width + gap + modeFull.width
            )
        }

        if mentionFull.width + gap + modeFull.width <= W + 0.5 {
            return Plan(
                mentionWidth: mentionFull.width,
                spacing: gap,
                modeWidth: modeFull.width,
                totalWidth: mentionFull.width + gap + modeFull.width
            )
        }

        let mentionCompact = mention.sizeThatFits(ProposedViewSize(width: height, height: height)).width
        if mentionCompact + gap + modeFull.width <= W + 0.5 {
            return Plan(
                mentionWidth: mentionCompact,
                spacing: gap,
                modeWidth: modeFull.width,
                totalWidth: mentionCompact + gap + modeFull.width
            )
        }

        // Probe compact (icon + chevron) width of the mode pill so we know when to hide `@ Agent`.
        let modeCompact = mode.sizeThatFits(ProposedViewSize(width: max(height, 48), height: height)).width
        let compactGap: CGFloat = 4
        if mentionCompact + compactGap + modeCompact <= W + 0.5 {
            let modeBudget = max(modeCompact, W - mentionCompact - compactGap)
            let fittedMode = mode.sizeThatFits(ProposedViewSize(width: modeBudget, height: height))
            return Plan(
                mentionWidth: mentionCompact,
                spacing: compactGap,
                modeWidth: fittedMode.width,
                totalWidth: mentionCompact + compactGap + fittedMode.width
            )
        }

        let fittedMode = mode.sizeThatFits(ProposedViewSize(width: W, height: height))
        return Plan(mentionWidth: 0, spacing: 0, modeWidth: fittedMode.width, totalWidth: fittedMode.width)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let p = plan(for: proposal.width, subviews: subviews)
        return CGSize(width: p.totalWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        if subviews.count == 1 {
            subviews[0].place(
                at: CGPoint(x: bounds.midX, y: bounds.midY),
                anchor: .center,
                proposal: ProposedViewSize(width: bounds.width, height: height)
            )
            return
        }

        let p = plan(for: bounds.width, subviews: subviews)
        if p.mentionWidth > 0.5 {
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: p.mentionWidth, height: height)
            )
            subviews[1].place(
                at: CGPoint(x: bounds.minX + p.mentionWidth + p.spacing, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: p.modeWidth, height: height)
            )
        } else {
            subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
            subviews[1].place(
                at: CGPoint(x: bounds.minX, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: bounds.width, height: height)
            )
        }
    }
}

/// Inline mode switcher cluster embedded inside the composer's button row.
/// Reads `config.agentLabelProvider()` in its own body so room pin updates stay isolated.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerConversationModeCluster: View {
    @Environment(\.composerModeProbe) private var probe
    let config: RipulComposerConversationMode
    let height: CGFloat
    let glassStyle: String

    private var isGroupMode: Bool { config.mode == "group" }

    var body: some View {
        let agentLabel = config.agentLabelProvider()
        let showMention = isGroupMode && agentLabel == nil && config.onMention != nil

        ComposerModeClusterLayout(height: height) {
            if showMention, let onMention = config.onMention {
                mentionButton(onMention: onMention)
                    .frame(minWidth: 0)
                    .clipped()
            }
            modeMenu(agentLabel: agentLabel, showMenuMentionFallback: showMention)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func mentionButton(onMention: @escaping () -> Void) -> some View {
        let button = Button(action: onMention) {
            ResponsiveMentionLabelLayout(height: height) {
                Image(systemName: "at")
                    .font(.ripulIcon(size: height >= 40 ? 15 : 13, weight: .semibold))
                Text("Agent")
                    .font(.ripul(.subheadline, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(.ripul(.text))
            .modifier(GlassPillModifier(glassStyle: glassStyle))
        }
        .accessibilityLabel("Mention the current agent")
        .accessibilityIdentifier("conversation.mentionAgent")
        .help("Mention @Agent")

        if let probe {
            button
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("ComposerTwoRowButtonBar")) } action: { frame in
                    probe.mentionFrame = frame
                    probe.mentionWidth = frame.width
                }
        } else {
            button
        }
    }

    @ViewBuilder
    private func modeMenu(agentLabel: String?, showMenuMentionFallback: Bool) -> some View {
        let titleText = isGroupMode ? "Group" : (agentLabel ?? "Agent")
        let iconName = isGroupMode ? "person.2" : (agentLabel == nil ? "sparkles" : "pin.fill")

        let menu = RipulMenu { MenuIcons {
            Button { config.onChange("agent") } label: {
                Label(agentLabel.map { "\($0) — gets every message" } ?? "Agent — replies by default",
                      systemImage: isGroupMode ? "circle" : "checkmark.circle.fill")
            }
            Button { config.onChange("group") } label: {
                Label("Group — agents reply when @mentioned", systemImage: isGroupMode ? "checkmark.circle.fill" : "circle")
            }
            if showMenuMentionFallback, let onMention = config.onMention {
                Button(action: onMention) {
                    Label("Mention @Agent", systemImage: "at")
                }
            }
            Text(agentLabel == nil
                 ? "Mentioned agents can read the preceding group discussion. This mode applies to everyone."
                 : "Pinned chats get every message while the room is in this mode. This mode applies to everyone in the room.")
        }} label: {
            ResponsiveModePillLabelLayout(height: height) {
                Group {
                    if config.pending {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: iconName)
                            .font(.ripulIcon(size: height >= 40 ? 14 : 13, weight: .semibold))
                    }
                }
                Text(titleText)
                    .font(.ripul(.subheadline, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0)
                    .clipped()
                Image(systemName: "chevron.down")
                    .font(.ripulIcon(.caption2))
                    .frame(minWidth: 0)
                    .clipped()
            }
            .foregroundStyle(.ripul(.text))
            .modifier(GlassPillModifier(glassStyle: glassStyle))
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #elseif targetEnvironment(macCatalyst)
        .menuStyle(.button)
        .menuIndicator(.hidden)
        #endif
        .disabled(config.pending)
        .accessibilityLabel("Conversation mode: " + (isGroupMode ? "Group" : agentLabel ?? "Agent"))
        .accessibilityIdentifier("conversation.mode")

        if let probe {
            menu
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("ComposerTwoRowButtonBar")) } action: { frame in
                    probe.modeFrame = frame
                    probe.modeWidth = frame.width
                }
        } else {
            menu
        }
    }
}

/// Two-row composer button bar layout:
/// `[leading buttons...]  [shortcuts...]  [modeSwitcher]  [trailing actions...]`
/// Keeps the mode switcher immediately left of the trailing action buttons (Send / Pause /
/// Comment / Play / Stop), expands it to full width when room permits, shrinks it smoothly
/// when space tightens, and leaves `@` shortcut clearance untouched when no mode switcher is shown.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerTwoRowButtonBarLayout: Layout {
    var shortcutClearance: CGFloat
    var spacing: CGFloat = 8

    private struct Partition {
        var leading: [(index: Int, width: CGFloat, height: CGFloat)] = []
        var shortcuts: [Int] = []
        var modeSwitcher: [Int] = []
        var trailing: [(index: Int, width: CGFloat, height: CGFloat)] = []
    }

    private func partition(proposal: ProposedViewSize, subviews: Subviews) -> Partition {
        var p = Partition()
        let heightProposal = ProposedViewSize(width: nil, height: proposal.height)
        for index in subviews.indices {
            let role = subviews[index][ComposerToolbarRoleKey.self]
            switch role {
            case .leading:
                let size = subviews[index].sizeThatFits(heightProposal)
                if size.width > 0.5 {
                    p.leading.append((index, size.width, size.height))
                }
            case .shortcuts:
                p.shortcuts.append(index)
            case .modeSwitcher:
                p.modeSwitcher.append(index)
            case .trailing:
                let size = subviews[index].sizeThatFits(heightProposal)
                if size.width > 0.5 {
                    p.trailing.append((index, size.width, size.height))
                }
            }
        }
        return p
    }

    private func computeGap(for width: CGFloat, p: Partition) -> CGFloat {
        let hasMode = !p.modeSwitcher.isEmpty
        guard hasMode else { return spacing }
        let hasTrailing = !p.trailing.isEmpty
        let fixedGaps = max(0, p.leading.count - 1) + (p.leading.isEmpty ? 0 : 1) + (hasTrailing ? 1 : 0)
        guard fixedGaps > 0 else { return spacing }
        let leadingSum = p.leading.reduce(0) { $0 + $1.width }
        let trailingSum = p.trailing.reduce(0) { $0 + $1.width }
        let neededForMinMode = leadingSum + trailingSum + 36 + CGFloat(fixedGaps) * spacing
        if neededForMinMode <= width {
            return spacing
        }
        let availableForGaps = width - leadingSum - trailingSum - 36
        return min(spacing, max(2, floor(availableForGaps / CGFloat(fixedGaps))))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let p = partition(proposal: proposal, subviews: subviews)
        let maxFixedHeight = max(
            40,
            max(p.leading.map(\.height).max() ?? 0, p.trailing.map(\.height).max() ?? 0)
        )

        guard let proposedWidth = proposal.width, !proposedWidth.isInfinite else {
            let leadingWidth = p.leading.reduce(0) { $0 + $1.width } + CGFloat(max(0, p.leading.count - 1)) * spacing
            let trailingWidth = p.trailing.reduce(0) { $0 + $1.width } + CGFloat(max(0, p.trailing.count - 1)) * spacing
            let modeWidth = p.modeSwitcher.reduce(CGFloat(0)) { acc, idx in
                acc + subviews[idx].sizeThatFits(ProposedViewSize(width: nil, height: proposal.height)).width
            }
            var total = leadingWidth + modeWidth + trailingWidth
            if !p.leading.isEmpty && (modeWidth > 0 || !p.trailing.isEmpty) { total += spacing }
            if modeWidth > 0 && !p.trailing.isEmpty { total += spacing }
            return CGSize(width: total, height: maxFixedHeight)
        }

        return CGSize(width: proposedWidth, height: maxFixedHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = partition(proposal: proposal, subviews: subviews)
        let gap = computeGap(for: bounds.width, p: p)
        let leadingTotal = p.leading.reduce(0) { $0 + $1.width } + CGFloat(max(0, p.leading.count - 1)) * gap
        let trailingTotal = p.trailing.reduce(0) { $0 + $1.width } + CGFloat(max(0, p.trailing.count - 1)) * gap

        var x = bounds.minX
        for (offset, item) in p.leading.enumerated() {
            if offset > 0 { x += gap }
            subviews[item.index].place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: item.width, height: bounds.height)
            )
            x += item.width
        }

        // Place empty leading/trailing subviews explicitly at origin so SwiftUI never centers them.
        for index in subviews.indices {
            let role = subviews[index][ComposerToolbarRoleKey.self]
            if role == .leading && !p.leading.contains(where: { $0.index == index }) {
                subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
            } else if role == .trailing && !p.trailing.contains(where: { $0.index == index }) {
                subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
            }
        }

        var rx = bounds.maxX
        for (offset, item) in p.trailing.reversed().enumerated() {
            if offset > 0 { rx -= gap }
            subviews[item.index].place(
                at: CGPoint(x: rx, y: bounds.midY),
                anchor: .trailing,
                proposal: ProposedViewSize(width: item.width, height: bounds.height)
            )
            rx -= item.width
        }

        let middleStart = p.leading.isEmpty ? bounds.minX : bounds.minX + leadingTotal + gap
        let middleEnd = p.trailing.isEmpty ? bounds.maxX : bounds.maxX - trailingTotal - gap
        let middleAvailable = max(0, middleEnd - middleStart)

        var modeTaken: CGFloat = 0
        if let modeIndex = p.modeSwitcher.first {
            let modeSize = subviews[modeIndex].sizeThatFits(ProposedViewSize(width: middleAvailable, height: bounds.height))
            modeTaken = modeSize.width
            subviews[modeIndex].place(
                at: CGPoint(x: middleEnd, y: bounds.midY),
                anchor: .trailing,
                proposal: ProposedViewSize(width: modeSize.width, height: bounds.height)
            )
        }

        if let shortcutsIndex = p.shortcuts.first {
            let hasMode = !p.modeSwitcher.isEmpty
            let reservedForMode = hasMode ? (modeTaken + gap) : 0
            let shortcutsBudget = max(0, middleAvailable - reservedForMode - shortcutClearance)
            subviews[shortcutsIndex].place(
                at: CGPoint(x: middleStart, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: shortcutsBudget, height: bounds.height)
            )
        }
    }
}

/// Single-row composer inline bar layout:
/// `[editor+shortcuts (flexible)] [context] [mic] [modeSwitcher] [actionButton]`
/// Keeps the mode switcher immediately left of `actionButton`, expands it when wide,
/// shrinks it cleanly down to an icon circle when narrow without crushing the editor.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerSingleRowBarLayout: Layout {
    var minEditorWidth: CGFloat = 120
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let heightProposal = ProposedViewSize(width: nil, height: proposal.height)

        var leadingFixed: [(index: Int, width: CGFloat, height: CGFloat)] = []
        var modeIndex: Int?
        var trailingFixed: [(index: Int, width: CGFloat, height: CGFloat)] = []
        var editorIndex: Int?

        for index in subviews.indices {
            let role = subviews[index][ComposerToolbarRoleKey.self]
            switch role {
            case .shortcuts:
                editorIndex = index
            case .leading:
                let size = subviews[index].sizeThatFits(heightProposal)
                if size.width > 0.5 { leadingFixed.append((index, size.width, size.height)) }
            case .modeSwitcher:
                modeIndex = index
            case .trailing:
                let size = subviews[index].sizeThatFits(heightProposal)
                if size.width > 0.5 { trailingFixed.append((index, size.width, size.height)) }
            }
        }

        guard let proposedWidth = proposal.width, !proposedWidth.isInfinite else {
            let editorSize = editorIndex.map { subviews[$0].sizeThatFits(heightProposal) } ?? .zero
            let modeWidth = modeIndex.map { subviews[$0].sizeThatFits(heightProposal).width } ?? 0
            let fixedSum = leadingFixed.reduce(0) { $0 + $1.width } + trailingFixed.reduce(0) { $0 + $1.width }
            let count = (editorIndex != nil ? 1 : 0) + leadingFixed.count + (modeWidth > 0.5 ? 1 : 0) + trailingFixed.count
            let gaps = CGFloat(max(0, count - 1)) * spacing
            let maxH = max(editorSize.height, max(leadingFixed.map(\.height).max() ?? 0, trailingFixed.map(\.height).max() ?? 0))
            return CGSize(width: editorSize.width + fixedSum + modeWidth + gaps, height: maxH)
        }

        let fixedItems = leadingFixed + trailingFixed
        let fixedWidth = fixedItems.reduce(0) { $0 + $1.width }
        let modePresent = modeIndex != nil
        let nonEditorCount = fixedItems.count + (modePresent ? 1 : 0)
        let gapCount = (editorIndex != nil && nonEditorCount > 0 ? 1 : 0) + max(0, nonEditorCount - 1)
        let gaps = CGFloat(gapCount) * spacing

        var modeSize: CGSize = .zero
        if let modeIndex {
            let modeBudget = max(36, proposedWidth - fixedWidth - gaps - minEditorWidth)
            modeSize = subviews[modeIndex].sizeThatFits(ProposedViewSize(width: modeBudget, height: proposal.height))
        }

        let editorWidth = max(0, proposedWidth - fixedWidth - modeSize.width - gaps)
        let editorSize = editorIndex.map {
            subviews[$0].sizeThatFits(ProposedViewSize(width: editorWidth, height: proposal.height))
        } ?? .zero

        let maxH = max(
            editorSize.height,
            max(modeSize.height, max(leadingFixed.map(\.height).max() ?? 0, trailingFixed.map(\.height).max() ?? 0))
        )
        return CGSize(width: proposedWidth, height: maxH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let heightProposal = ProposedViewSize(width: nil, height: bounds.height)
        var leadingFixed: [(index: Int, width: CGFloat)] = []
        var modeIndex: Int?
        var trailingFixed: [(index: Int, width: CGFloat)] = []
        var editorIndex: Int?

        for index in subviews.indices {
            let role = subviews[index][ComposerToolbarRoleKey.self]
            switch role {
            case .shortcuts:
                editorIndex = index
            case .leading:
                let size = subviews[index].sizeThatFits(heightProposal)
                if size.width > 0.5 {
                    leadingFixed.append((index, size.width))
                } else {
                    subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                }
            case .modeSwitcher:
                modeIndex = index
            case .trailing:
                let size = subviews[index].sizeThatFits(heightProposal)
                if size.width > 0.5 {
                    trailingFixed.append((index, size.width))
                } else {
                    subviews[index].place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: 0, height: 0))
                }
            }
        }

        let fixedItems = leadingFixed + trailingFixed
        let fixedWidth = fixedItems.reduce(0) { $0 + $1.width }
        let modePresent = modeIndex != nil
        let nonEditorCount = fixedItems.count + (modePresent ? 1 : 0)
        let gapCount = (editorIndex != nil && nonEditorCount > 0 ? 1 : 0) + max(0, nonEditorCount - 1)
        let gaps = CGFloat(gapCount) * spacing

        var modeWidth: CGFloat = 0
        if let modeIndex {
            let modeBudget = max(36, bounds.width - fixedWidth - gaps - minEditorWidth)
            modeWidth = subviews[modeIndex].sizeThatFits(ProposedViewSize(width: modeBudget, height: bounds.height)).width
        }

        let editorWidth = max(0, bounds.width - fixedWidth - modeWidth - gaps)
        var x = bounds.minX

        if let editorIndex {
            subviews[editorIndex].place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: editorWidth, height: bounds.height)
            )
            x += editorWidth
        }

        for item in leadingFixed {
            if x > bounds.minX { x += spacing }
            subviews[item.index].place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: item.width, height: bounds.height)
            )
            x += item.width
        }

        if let modeIndex {
            if x > bounds.minX { x += spacing }
            subviews[modeIndex].place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: modeWidth, height: bounds.height)
            )
            x += modeWidth
        }

        for item in trailingFixed {
            if x > bounds.minX { x += spacing }
            subviews[item.index].place(
                at: CGPoint(x: x, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: item.width, height: bounds.height)
            )
            x += item.width
        }
    }
}

/// Shared conversation audience control for iPhone and Mac.
///
/// In a room, `agentLabel` names its pinned chats ("Release", "Release +1"):
/// in Agent mode they get every message, and the room has no agent of its own
/// to @, so there is no Agent button.
@available(iOS 16.0, macOS 14.0, *)
public struct RipulConversationModeControl: View {
    let mode: String
    let pending: Bool
    let typingLabel: String
    let agentLabel: String?
    let onChange: (String) -> Void
    let onMention: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isGroupMode: Bool { mode == "group" }
    /// The pill keeps its size to its words: a long chat title is shortened there, whole in the menu.
    private var agentName: String {
        guard let agentLabel else { return "Agent" }
        return agentLabel.count > 24 ? String(agentLabel.prefix(23)) + "…" : agentLabel
    }

    public init(mode: String, pending: Bool = false, typingLabel: String = "", agentLabel: String? = nil,
                onChange: @escaping (String) -> Void, onMention: @escaping () -> Void) {
        self.mode = mode; self.pending = pending; self.onChange = onChange; self.onMention = onMention
        self.typingLabel = typingLabel
        self.agentLabel = agentLabel
    }

    public var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 0) {
                modeMenu
                    .fixedSize()
                if !typingLabel.isEmpty {
                    Text(typingLabel)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.trailing, 12)
                        .accessibilityIdentifier("conversation.typing")
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 36)
            .background { ConversationPillBacking() }
            .opacity(ConversationPillLookStore.shared.look == .hidden ? 0 : 1)
            if isGroupMode && agentLabel == nil {
                Button(action: onMention) {
                    Label("Agent", systemImage: "at").font(.ripul(.subheadline))
                        .padding(.horizontal, 10).frame(minHeight: 36)
                }
                .fixedSize()
                .accessibilityLabel("Mention the current agent")
                .accessibilityIdentifier("conversation.mentionAgent")
            }
            Spacer(minLength: 0)
            if pending { ProgressView().controlSize(.small).frame(height: 36) }
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: typingLabel.isEmpty)
    }

    private var modeMenu: some View {
        RipulMenu { MenuIcons {
            Button { onChange("agent") } label: {
                Label(agentLabel.map { "\($0) — gets every message" } ?? "Agent — replies by default",
                      systemImage: isGroupMode ? "circle" : "checkmark.circle.fill")
            }
            Button { onChange("group") } label: {
                Label("Group — agents reply when @mentioned", systemImage: isGroupMode ? "checkmark.circle.fill" : "circle")
            }
            Text(agentLabel == nil
                 ? "Mentioned agents can read the preceding group discussion. This mode applies to everyone."
                 : "Pinned chats get every message while the room is in this mode. This mode applies to everyone in the room.")
        }} label: {
            HStack(spacing: 5) {
                Image(systemName: isGroupMode ? "person.2" : (agentLabel == nil ? "sparkles" : "pin.fill"))
                Text(isGroupMode ? "Group" : agentName)
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.ripulIcon(.caption2))
            }
            .font(.ripul(.subheadline, weight: .medium))
            .padding(.horizontal, 12).frame(minHeight: 36)
        }
        .disabled(pending)
        .accessibilityLabel("Conversation mode: " + (isGroupMode ? "Group" : agentLabel ?? "Agent"))
        .accessibilityIdentifier("conversation.mode")
    }

}

/// How the audience pill above a room's composer ("📌 Release ⌄", "Group ⌄") draws its capsule.
/// `material` is a backdrop the render server captures and blurs in every frame messages
/// scroll under it; Peter found rooms choppier than one-to-one chats (17 November 2026), and
/// this is the one glass a room adds there. `fill` draws it as the composer's buttons are
/// drawn (`ComposerButtonBacking`), with no backdrop; `hidden` is for measuring only. In
/// Central Command on the 15 Pro Max fill drew 51 offscreen passes a frame against 56, and
/// flicks had 43 late frames against 64 (456 ms against 816). Peter chose it, so it is the
/// default (17 November 2026). `ripul://perf?conversationPill=material|fill|hidden` sets it, live.
public enum ConversationPillLook: String, CaseIterable, Sendable {
    case material, fill, hidden

    /// A new key with the default, so a look stored from the perf link while it was measured
    /// (`ripul.conversationPillLook`) does not outlast Peter's choice.
    public static let storageKey = "ripul.conversationPillLook.chosen"
    public static let defaultLook: ConversationPillLook = .fill

    /// Stores a look by name; an unknown name goes back to the default.
    @MainActor
    public static func set(_ name: String) {
        let look = ConversationPillLook(rawValue: name) ?? defaultLook
        UserDefaults.standard.set(look.rawValue, forKey: storageKey)
        ConversationPillLookStore.shared.look = look
    }

    static var stored: ConversationPillLook {
        UserDefaults.standard.string(forKey: storageKey).flatMap(ConversationPillLook.init(rawValue:)) ?? defaultLook
    }
}

/// The pill's look as views read it, so a change redraws it at once.
@MainActor
@Observable
public final class ConversationPillLookStore {
    public static let shared = ConversationPillLookStore()
    public var look: ConversationPillLook = ConversationPillLook.stored

    private init() {}
}

@available(iOS 16.0, macOS 14.0, *)
private struct ConversationPillBacking: View {
    var body: some View {
        if ConversationPillLookStore.shared.look == .material {
            Capsule().fill(.regularMaterial)
        } else {
            ComposerButtonBacking(shape: Capsule())
        }
    }
}
