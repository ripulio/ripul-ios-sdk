import SwiftUI

private struct CompactSessionRowsKey: EnvironmentKey {
    static let defaultValue = false
}

private struct SessionRowsKeepOneHeightKey: EnvironmentKey {
    static let defaultValue = true
}

private struct SessionColumnKnownWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var compactSessionRows: Bool {
        get { self[CompactSessionRowsKey.self] }
        set { self[CompactSessionRowsKey.self] = newValue }
    }

    /// Rows that keep one height while their agents work: no third line for
    /// the tool running under a plan. Home's Jump back in (Peter, 2 November
    /// 2026: "it jumps around"), where that line came and went several times
    /// a minute and moved everything below the rows.
    var sessionRowsKeepOneHeight: Bool {
        get { self[SessionRowsKeepOneHeightKey.self] }
        set { self[SessionRowsKeepOneHeightKey.self] = newValue }
    }

    /// Pre-known column width from `SessionChatColumns`, avoiding a post-layout
    /// `onGeometryChange` pass across all mounted session rows when crossing 400pt.
    var sessionColumnKnownWidth: CGFloat {
        get { self[SessionColumnKnownWidthKey.self] }
        set { self[SessionColumnKnownWidthKey.self] = newValue }
    }
}

/// Measure the list's actual pane once, including when it sits beside a chat.
/// Accessibility text keeps its usual scale and room to grow.
struct AdaptiveSessionRowDensity: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.defaultMinListRowHeight) private var minimumRowHeight
    @Environment(\.sessionColumnKnownWidth) private var knownWidth
    @State private var isNarrow = false

    func body(content: Content) -> some View {
        let narrow = knownWidth > 0 ? (knownWidth < 400) : isNarrow
        let compact = narrow && !dynamicTypeSize.isAccessibilitySize
        let configured = content
            .environment(\.compactSessionRows, compact)
            .environment(\.defaultMinListRowHeight, compact ? 44 : minimumRowHeight)
        if knownWidth > 0 {
            configured
        } else {
            configured
                .onGeometryChange(for: Bool.self) { $0.size.width < 400 } action: { if isNarrow != $0 { isNarrow = $0 } }
        }
    }
}

// MARK: - Session Subtitle Lozenge

/// Small, subdued pill shown at the start of the session-row subtitle line
/// when the chat has a live tool call or an active TodoWrite plan. Holds
/// the icon plus the tool label or `N/M` counter; the detail (second
/// parameter, file name, activeForm) follows after on the same line.
@available(iOS 26.0, macOS 26.0, *)
struct SessionTitleLozenge: View {
    enum Content {
        case tool(AgentActivityEvent)
        case plan(TodoState)

        /// Whether the lozenge renders its glyph. A `.tool` lozenge is only
        /// ever on screen while that same tool is live (both call sites gate
        /// on `latestToolActivity != nil`), and the row's bottom-right slot
        /// already renders the identical `ToolIconMap` glyph for a live tool —
        /// so the lozenge carries just the name. The plan glyph appears
        /// nowhere else on the row, so `.plan` keeps its icon.
        var showsIcon: Bool {
            if case .tool = self { return false }
            return true
        }
    }

    let content: Content

    private var iconName: String {
        switch content {
        case .tool(let a):
            return ToolIconMap.symbol(for: a.toolNameForIcon)
        case .plan(let plan):
            let completed = plan.todos.filter { $0.status == "completed" }.count
            let allDone = completed == plan.todos.count && plan.todos.count > 0
            return allDone ? "checkmark.circle.fill" : "list.bullet.clipboard"
        }
    }

    private var label: String {
        switch content {
        case .tool(let a):
            return a.displayName ?? "Tool"
        case .plan(let plan):
            let completed = plan.todos.filter { $0.status == "completed" }.count
            return "\(completed)/\(plan.todos.count)"
        }
    }

    public var body: some View {
        HStack(spacing: 3) {
            if content.showsIcon {
                Image(systemName: iconName)
                    .font(.ripulIcon(.caption2))
                    .contentTransition(.symbolEffect(.replace))
                    .uiKitIdentifier("SessionTitleLozenge.icon")
            }
            Text(label)
                .font(.ripul(.caption2).monospacedDigit())
                .lineLimit(1)
                .contentTransition(.opacity)
                .uiKitIdentifier("SessionTitleLozenge.label")
        }
        .foregroundStyle(.ripul(.textSecondary))
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(Color.ripul(.textSecondary).opacity(0.12))
        )
        .uiKitIdentifier("SessionTitleLozenge.container")
        // A new tool or count animates in: see the row's subtitle.
        .animationWhileSessionListSeen(.easeInOut(duration: 0.175), value: iconName)
        .animationWhileSessionListSeen(.easeInOut(duration: 0.175), value: label)
    }
}

/// A user-authored tag, rendered as a small accent-tinted pill after the
/// repo/branch on the subtitle line. Mirrors the web session-row lozenges.
///
/// Availability deliberately tracks the OLDEST surface that renders tags, not
/// the session row's — this is Text + Capsule + Color and touches no iOS 26
/// API.
@available(iOS 17.0, macOS 14.0, *)
struct TagLozenge: View {
    let text: String
    public var body: some View {
        Text(text)
            .font(.ripul(.caption2, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                #if canImport(UIKit)
                CapsulePillSurface(color: Color.accentColor.opacity(0.14))
                #else
                Capsule().fill(Color.accentColor.opacity(0.14))
                #endif
            }
            .uiKitIdentifier("UnifiedSessionRow.tagLozenge")
    }
}

/// Shared callback box owned in `@State` by `GlassSessionsList` so `UnifiedSessionRow`
/// can conform to `Equatable` and skip unchanged rows without fresh per-row closures.
@MainActor
final class SessionRowActionBox {
    var onToggleStartedChats: ((UnifiedSession, Bool) -> Void)?
    var onSessionAction: ((SessionRowAction, UnifiedSession) -> Void)?
    init() {}
}

@available(iOS 26.0, macOS 26.0, *)
public struct UnifiedSessionRow: View, Equatable {
    /// Row observes only the session-list leaf store so body re-runs are
    /// scoped to session-list data changes (activity, phases, todo states).
    /// Where this row is being rendered. Same identity resolution, same
    /// subtitle state machine, same live activity — only the chrome and the
    /// type scale differ.
    ///
    /// `.lozenge` is the chat screen's top-bar pill. It exists so the header
    /// and the session list cannot drift: the header used to derive its model
    /// from the picker cache alone, which falls back to the provider's DEFAULT
    /// model when the user has never picked one, and so routinely named a
    /// model the session wasn't running.
    public enum Presentation: Equatable {
        case list
        case lozenge

        var isLozenge: Bool { self == .lozenge }
    }

    @Environment(\.compactSessionRows) private var compactSessionRows
    var sessionStore: SessionListStore
    var navigationStore: NavigationStore? = nil
    var listVisibility: SessionListVisibility? = nil
    var actionBox: SessionRowActionBox? = nil
    let session: UnifiedSession
    var presentation: Presentation = .list
    /// The user's explicit model pick for this session, when there is one.
    /// Beats `session.model` (the model of the last assistant message in the
    /// transcript, which lags a fresh pick by a whole turn) — but only if it
    /// resolves to a known family, so an unrecognised catalog id can't replace
    /// a good scanned value with a raw string.
    var modelIdOverride: String? = nil
    /// Resolved last-active time from the session-id cache (survives cold start).
    var cachedLastActive: Date? = nil
    var isOpening: Bool = false
    var isArchiving: Bool = false
    var isDeleting: Bool = false
    var isDeletingFromHost: Bool = false
    var machineIcon: String? = nil
    /// When true, the project name is omitted from the detail row — used when
    /// the list is already filtered to a single project so repeating the label
    /// on every row would be redundant.
    var hideProjectName: Bool = false
    /// When true, the branch is omitted from the detail row — used for a
    /// started chat on the same branch as the chat it sits under.
    var hideBranch: Bool = false
    var isSelectMode: Bool = false
    var isSelected: Bool = false
    /// Another person is in this chat. Shown as a group icon under the time.
    var isGroupChat: Bool = false
    /// On a team's Mac, shared with the team by whoever started it.
    var isTeamShared: Bool = false
    /// Lines the title may occupy. 1 everywhere except the agent screen's
    /// EXPANDED title lozenge, where showing more of a long title is the
    /// point of expanding — and growing this row's line count (rather than
    /// swapping in a different title view) is what keeps the expansion a
    /// height animation on one view instead of a snap between two.
    var titleLineLimit: Int = 1
    /// How far under the chat that started it this row sits: 0 for a row by
    /// itself or at the head of a family. The list decides; see `SessionFamilies`.
    var familyDepth: Int = 0
    /// For a chat that has started others: how many, whether the person has
    /// put them away, and whether one of those put away is working or asking.
    var startedChats: Int = 0
    var startedChatsClosed: Bool = false
    var startedChatsNeedLooking: Bool = false
    /// The chats put away under this one. A family put away is one row, so
    /// this row says what theirs would: that one is mid-turn, and when one of
    /// them was last active.
    var startedChatsPutAway: [UnifiedSession] = []
    /// Tapping the row's icon puts the started chats away, or brings them back.
    var onToggleStartedChats: (() -> Void)? = nil
    var onSessionAction: ((SessionRowAction) -> Void)? = nil
    /// What is waiting on you in this chat, worked out by the list and handed
    /// in. A row in the session `List` was not redrawn when the store changed,
    /// so a mention showed only once the filter rebuilt the rows; a value
    /// that changes always redraws. Nil `attention` with `attentionGiven`
    /// false means the row reads the store itself (the other screens).
    var attention: PendingAgentQuestion? = nil
    var attentionGiven = false
    /// Passed separately so another mention redraws the row even when its
    /// earliest attention item stays the same. Nil reads the store directly.
    var unreadMentionCount: Int? = nil

    public init(
        sessionStore: SessionListStore,
        session: UnifiedSession,
        presentation: Presentation = .list,
        modelIdOverride: String? = nil,
        cachedLastActive: Date? = nil,
        isOpening: Bool = false,
        isArchiving: Bool = false,
        isDeleting: Bool = false,
        isDeletingFromHost: Bool = false,
        machineIcon: String? = nil,
        hideProjectName: Bool = false,
        hideBranch: Bool = false,
        isSelectMode: Bool = false,
        isSelected: Bool = false,
        isGroupChat: Bool = false,
        isTeamShared: Bool = false,
        titleLineLimit: Int = 1,
        familyDepth: Int = 0,
        startedChats: Int = 0,
        startedChatsClosed: Bool = false,
        startedChatsNeedLooking: Bool = false,
        startedChatsPutAway: [UnifiedSession] = [],
        onToggleStartedChats: (() -> Void)? = nil,
        onSessionAction: ((SessionRowAction) -> Void)? = nil,
        attention: PendingAgentQuestion?? = .none,
        unreadMentionCount: Int? = nil
    ) {
        if case .some(let given) = attention {
            self.attention = given
            self.attentionGiven = true
        }
        self.sessionStore = sessionStore
        self.session = session
        self.presentation = presentation
        self.modelIdOverride = modelIdOverride
        self.cachedLastActive = cachedLastActive
        self.isOpening = isOpening
        self.isArchiving = isArchiving
        self.isDeleting = isDeleting
        self.isDeletingFromHost = isDeletingFromHost
        self.machineIcon = machineIcon
        self.hideProjectName = hideProjectName
        self.hideBranch = hideBranch
        self.isSelectMode = isSelectMode
        self.isSelected = isSelected
        self.isGroupChat = isGroupChat
        self.isTeamShared = isTeamShared
        self.titleLineLimit = titleLineLimit
        self.familyDepth = familyDepth
        self.startedChats = startedChats
        self.startedChatsClosed = startedChatsClosed
        self.startedChatsNeedLooking = startedChatsNeedLooking
        self.startedChatsPutAway = startedChatsPutAway
        self.onToggleStartedChats = onToggleStartedChats
        self.onSessionAction = onSessionAction
        self.unreadMentionCount = unreadMentionCount
    }

    func listWired(
        navigationStore: NavigationStore,
        listVisibility: SessionListVisibility?,
        actionBox: SessionRowActionBox
    ) -> Self {
        var copy = self
        copy.navigationStore = navigationStore
        copy.listVisibility = listVisibility
        copy.actionBox = actionBox
        return copy
    }

    nonisolated public static func == (lhs: UnifiedSessionRow, rhs: UnifiedSessionRow) -> Bool {
        // Off the main thread: unequal, as `RipulSessionsView.==` (a crash on the 15 when SwiftUI
        // compared the list off the main thread, 17 November 2026).
        guard Thread.isMainThread else { return false }
        return MainActor.assumeIsolated {
            guard lhs.onToggleStartedChats == nil, rhs.onToggleStartedChats == nil,
                  lhs.onSessionAction == nil, rhs.onSessionAction == nil else {
                return false
            }
            guard lhs.session == rhs.session,
                  lhs.session.ripulSession?.sourceChatId == rhs.session.ripulSession?.sourceChatId,
                  lhs.session.ripulSession?.typingNames == rhs.session.ripulSession?.typingNames,
                  lhs.session.ripulSession?.latestReplyAuthorName == rhs.session.ripulSession?.latestReplyAuthorName,
                  lhs.presentation == rhs.presentation,
                  lhs.modelIdOverride == rhs.modelIdOverride,
                  lhs.cachedLastActive == rhs.cachedLastActive,
                  lhs.isOpening == rhs.isOpening,
                  lhs.isArchiving == rhs.isArchiving,
                  lhs.isDeleting == rhs.isDeleting,
                  lhs.isDeletingFromHost == rhs.isDeletingFromHost,
                  lhs.machineIcon == rhs.machineIcon,
                  lhs.hideProjectName == rhs.hideProjectName,
                  lhs.hideBranch == rhs.hideBranch,
                  lhs.isSelectMode == rhs.isSelectMode,
                  lhs.isSelected == rhs.isSelected,
                  lhs.isGroupChat == rhs.isGroupChat,
                  lhs.isTeamShared == rhs.isTeamShared,
                  lhs.titleLineLimit == rhs.titleLineLimit,
                  lhs.familyDepth == rhs.familyDepth,
                  lhs.startedChats == rhs.startedChats,
                  lhs.startedChatsClosed == rhs.startedChatsClosed,
                  lhs.startedChatsNeedLooking == rhs.startedChatsNeedLooking,
                  lhs.startedChatsPutAway == rhs.startedChatsPutAway,
                  lhs.attention == rhs.attention,
                  lhs.attentionGiven == rhs.attentionGiven,
                  lhs.unreadMentionCount == rhs.unreadMentionCount,
                  lhs.sessionStore === rhs.sessionStore,
                  lhs.navigationStore === rhs.navigationStore,
                  lhs.listVisibility === rhs.listVisibility,
                  lhs.actionBox === rhs.actionBox else {
                return false
            }
            if !lhs.startedChatsPutAway.isEmpty {
                for (leftChild, rightChild) in zip(lhs.startedChatsPutAway, rhs.startedChatsPutAway)
                    where leftChild.ripulSession?.sourceChatId != rightChild.ripulSession?.sourceChatId {
                    return false
                }
            }
            return true
        }
    }

    private var observesLiveCells: Bool {
        listVisibility?.observesLiveCells(for: session.id) ?? true
    }

    /// Whether this session's last agent turn has gone unlooked-at.
    ///
    /// Deliberately NOT derived from `phase`, and now the row's only
    /// "your move" signal: the phase says the agent is waiting on you, this
    /// says you have not seen what it said. A session you opened, read, and
    /// left without replying is still awaiting input but is no longer unread
    /// — which is the distinction worth the row's ink.
    ///
    /// Every alias is offered because CLI sessions are keyed inconsistently
    /// (`cli_<uuid>` live, bare uuid from the scanner) and matchKeys is exactly
    /// the set of names this row answers to.
    private var pendingAttention: PendingAgentQuestion? {
        attentionGiven ? attention : PendingQuestionStore.shared.first(anyOf: session.attentionKeys)
    }

    private var pendingMentionCount: Int {
        unreadMentionCount ?? PendingQuestionStore.shared.unreadMentionCount(anyOf: session.attentionKeys)
    }

    /// Resolved identity of the MODEL in use (glyph, colour, label) — e.g. a
    /// Kimi-via-env-swap session inside the Claude Code harness resolves to
    /// ☾ teal "Kimi K3", not the harness identity. nil when the model is
    /// unknown → the row falls back to the harness icon/label.
    private var modelIdentity: ModelIdentity? {
        session.modelIdentity(modelIdOverride: modelIdOverride)
    }

    // MARK: - Presentation metrics

    /// How a new tool comes in, in the session list and the chat's top-bar
    /// pill alike. See the subtitle.
    private var toolChangeAnimation: Animation? { .easeInOut(duration: 0.175) }

    /// How much the row's own sizes grow with the text, where the screen asks for it
    /// (`ripulScalesWithText`: the iPhone's monitor, whose large text is Dynamic Type). There the
    /// icon, its badges and the gaps kept their phone sizes beside text half as large again (Peter,
    /// 19 November 2026: "the rows look cramped… compare the icon size of the row to the title").
    /// Elsewhere 1: a phone's rows look as they always have, at any text size.
    @Environment(\.ripulScalesWithText) private var scalesWithText
    @ScaledMetric(relativeTo: .body) private var bodyScale: CGFloat = 100
    private var metric: CGFloat { scalesWithText ? max(1, bodyScale / 100) : 1 }

    private var iconSize: CGFloat { (presentation.isLozenge ? 13 : 16) * metric }
    private var iconWidth: CGFloat { (presentation.isLozenge ? 20 : 28) * metric }
    /// The row's own top and bottom padding: with the list's 4-point insets, 6 points of room above
    /// and below that grow with `metric`.
    private var rowVerticalPadding: CGFloat {
        (presentation.isLozenge || compactListRow ? 0 : 2 * metric) + 4 * (metric - 1)
    }
    private func titleFont(isUnread: Bool) -> Font {
        presentation.isLozenge ? .ripul(.caption, weight: .semibold)
            : .ripul(compactSessionRows ? .subheadline : .body, weight: isUnread ? .bold : .regular)
    }
    /// Reference font for sizing a single-line title slot: constant `.regular`
    /// weight in list presentation so toggling `isUnread` never changes height.
    private var titleStrutFont: Font {
        presentation.isLozenge ? .ripul(.caption, weight: .semibold) // theme-mapping: lozenge strut matches titleFont
            : .ripul(compactSessionRows ? .subheadline : .body, weight: .regular) // theme-mapping: regular strut matches titleFont
    }
    private var compactListRow: Bool { compactSessionRows && !presentation.isLozenge }
    private var detailFont: Font { presentation.isLozenge ? .ripul(.caption2) : .ripul(.caption) }
    /// The title line's least height, and the gap between the row's lines. The
    /// trailing column's two lines take both, so they line up with the text's.
    private var titleSlotMinHeight: CGFloat { (presentation.isLozenge ? 16 : (compactListRow ? 19 : 21)) * metric }
    private var lineSpacing: CGFloat { (compactListRow ? 2 : 3) * metric }
    /// The subtitle line's least height in the list.
    fileprivate static let listSubtitleMinHeight: CGFloat = 19

    private var effectiveToggleStartedChats: (() -> Void)? {
        guard startedChats > 0 && !isSelectMode && !presentation.isLozenge else { return nil }
        if let onToggleStartedChats { return onToggleStartedChats }
        guard let actionBox else { return nil }
        let session = self.session
        let isClosed = self.startedChatsClosed
        return { actionBox.onToggleStartedChats?(session, isClosed) }
    }

    public var body: some View {
        // Counted, not marked: a mark records why each row redrew, too dear
        // for every row of a list (the perf journal's counts).
        let _ = MainThreadSampler.count("UnifiedSessionRow.body")
        let observesLive = observesLiveCells
        let pending = pendingAttention
        // Bold for an unread reply, and for a question or mention waiting on you.
        let isUnread = sessionStore.isUnread(session, observed: observesLive) || pending != nil
        let isPinned = !presentation.isLozenge && pending == nil && !isUnread
            ? sessionStore.isPinned(session, observed: observesLive)
            : false
        let resolvedIdentity = modelIdentity
        let resolvedProvider = ProviderConstants.resolve(provider: session.provider, providerLabel: session.providerLabel)
        let resolvedProviderIcon = resolvedProvider?.sfSymbol ?? "message.fill"
        let resolvedProviderColor = resolvedProvider?.resolvedColor ?? ProviderConstants.color(for: nil, providerLabel: nil)
        // Text for the leading slot of the idle detail row: the model in use
        // (e.g. "Opus 4.6", "Kimi K3") when one resolved, else the harness
        // label. The leading icon is model-aligned too, so both slots agree.
        let resolvedName = resolvedIdentity?.label
            ?? session.modelDisplayName
            ?? resolvedProvider?.label
            ?? ProviderConstants.defaultLabel
        HStack(spacing: presentation.isLozenge ? 6 : 12 * metric) {
            // Selection checkmark
            if isSelectMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.ripulIcon(.title3))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.ripul(.textSecondary))
                    .frame(height: 20)
                    .animation(.easeInOut(duration: 0.15), value: isSelected)
                    .uiKitIdentifier("UnifiedSessionRow.selectionCheckmark")
            }

            // Leading icon — shows the active tool's icon for 8 seconds when a
            // tool starts or changes, then fades back to the user-configured
            // session icon, model family glyph, or harness provider icon.
            ZStack(alignment: .bottomTrailing) {
                LeadingSessionIconHost(
                    sessionStore: sessionStore,
                    listVisibility: listVisibility,
                    session: session,
                    startedChatsPutAway: startedChatsPutAway,
                    modelIdentity: resolvedIdentity,
                    providerIcon: resolvedProviderIcon,
                    providerColor: resolvedProviderColor,
                    iconSize: iconSize,
                    iconWidth: iconWidth,
                    animation: toolChangeAnimation
                )

                // Unread reply badge, using the same read state as the
                // bold title. The top-bar pill is the chat being read.
                // One slot: unread outranks pinned, because it asks for
                // action and a pin is already shown by the row's position.
                // Drawn directly with solid/palette glyphs and no opaque
                // rectangular backing so badges stay clean over glass, solid,
                // grouped, and highlighted row surfaces alike.
                if !presentation.isLozenge {
                    if let pending {
                        Image(systemName: pending.isMention ? "at.circle.fill" : pending.isReplyCta ? "text.bubble.fill" : "questionmark.bubble.fill")
                            .font(.ripulIcon(size: 12 * metric, weight: .medium))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(Color.ripul(.onAccent), Color.accentColor)
                            .offset(x: 4 * metric, y: 4 * metric)
                            .accessibilityLabel(pending.isMention
                                ? "\(pending.fromName ?? "Someone") mentioned you"
                                : pending.isReplyCta ? "Reply in chat" : "Needs your answer")
                            .uiKitIdentifier("UnifiedSessionRow.questionIndicator")
                    } else if isUnread {
                        Image(systemName: "envelope.fill")
                            .font(.ripulIcon(size: 11 * metric, weight: .medium))
                            .foregroundStyle(.ripul(.text))
                            .offset(x: 4 * metric, y: 4 * metric)
                            .accessibilityLabel("Unread reply")
                            .uiKitIdentifier("UnifiedSessionRow.unreadIndicatorEnvelope")
                    } else if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.ripulIcon(size: 10 * metric, weight: .medium))
                            .foregroundStyle(.ripul(.text))
                            .offset(x: 4 * metric, y: 4 * metric)
                            .accessibilityLabel("Pinned")
                            .uiKitIdentifier("UnifiedSessionRow.pinnedIndicator")
                    }
                }
            }
            .frame(width: iconWidth, height: iconSize)
            .modifier(StartedChatsToggle(
                count: startedChats, isClosed: startedChatsClosed,
                // Selecting rows owns the tap; the top-bar pill has no family to show.
                action: effectiveToggleStartedChats))

            // The text and the trailing column level on the title line, so the
            // time sits level with the title and its lozenges however many
            // lines are under them. The icon stays centred on both lines: the
            // trailing column is never taller than the text beside it.
            HStack(alignment: .sessionRowTitleLine, spacing: presentation.isLozenge ? 6 : 12 * metric) {
                VStack(alignment: .leading, spacing: lineSpacing) {
                    // Unread replies use a bold title alongside the envelope.
                    HStack(spacing: 6) {
                        Text(session.title).ripulText()
                            .font(titleFont(isUnread: isUnread))
                            .lineLimit(titleLineLimit)
                            .truncationMode(.tail)
                            .layoutPriority(presentation.isLozenge ? 2 : 0)
                            .uiKitIdentifier("UnifiedSessionRow.title")
                        // Started chats that are put away: how many, so the row
                        // does not look like a chat by itself. Tinted when one of
                        // them is working or asking.
                        if startedChatsClosed, startedChats > 0, !presentation.isLozenge {
                            let tint: Color = startedChatsNeedLooking ? .accentColor : Color.ripul(.textSecondary)
                            Text("+\(startedChats)")
                                .font(.ripul(.caption2, weight: .semibold).monospacedDigit())
                                .foregroundStyle(tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    #if canImport(UIKit)
                                    CapsulePillSurface(color: tint.opacity(0.14))
                                    #else
                                    Capsule().fill(tint.opacity(0.14))
                                    #endif
                                }
                                .fixedSize()
                                .accessibilityLabel("\(startedChats) \(startedChats == 1 ? "chat" : "chats") under it put away")
                                .uiKitIdentifier("UnifiedSessionRow.startedChatsCount")
                        }
                        let typingNames = session.ripulSession?.typingNames ?? []
                        let isTyping = !typingNames.isEmpty
                        let personName = isTyping ? typingNames.joined(separator: ", ") : session.ripulSession?.latestReplyAuthorName
                        // Inside the chat top-bar pill (`.lozenge`), static "latest reply from X"
                        // duplicates the messages right below the header and crushes narrow titles
                        // down to a sliver. Keep live typing indicators only.
                        if (!presentation.isLozenge || isTyping), let author = personName, !author.isEmpty {
                            Spacer(minLength: 0)
                            SessionReplyAuthorLayout {
                                HStack(spacing: 2) {
                                    Text(author)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                    if isTyping {
                                        Text("…").fixedSize()
                                    }
                                }
                                .font(.ripul(.caption2, weight: .semibold))
                                .foregroundStyle(isTyping ? Color.accentColor : Color.ripul(.textSecondary))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    // Avoid `.shadow(color: .clear, radius: 0)` when idle: even a
                                    // clear shadow with radius 0 triggers an offscreen `shadowClear`
                                    // compositing pass on the badge's PortalGroupMarkerView.
                                    if isTyping {
                                        Capsule()
                                            .fill(Color.accentColor.opacity(0.18))
                                            .shadow(color: Color.accentColor.opacity(0.55), radius: 5)
                                    } else {
                                        Capsule()
                                            .fill(Color.ripul(.textSecondary).opacity(0.12))
                                    }
                                }
                            }
                            .layoutPriority(1)
                            .accessibilityLabel(isTyping ? "\(author) typing" : "Latest reply from \(author)")
                            .uiKitIdentifier("UnifiedSessionRow.replyAuthorLozenge")
                        }
                    }
                    .singleLineSlot(
                        font: titleStrutFont,
                        minHeight: titleSlotMinHeight,
                        fillsProposedWidth: !presentation.isLozenge,
                        enabled: titleLineLimit == 1
                    )
                    .alignmentGuide(.sessionRowTitleLine) { $0[VerticalAlignment.center] }

                    SessionRowSubtitleSlot(
                        sessionStore: sessionStore,
                        listVisibility: listVisibility,
                        session: session,
                        presentation: presentation,
                        compactListRow: compactListRow,
                        detailFont: detailFont,
                        familyDepth: familyDepth,
                        machineIcon: machineIcon,
                        resolvedName: resolvedName,
                        resolvedIdentityColor: resolvedIdentity?.color ?? resolvedProviderColor,
                        hideProjectName: hideProjectName,
                        hideBranch: hideBranch,
                        toolChangeAnimation: toolChangeAnimation
                    )
                }
                .frame(maxWidth: presentation.isLozenge ? nil : .infinity, alignment: .leading)
                // The divider under the row starts where the text does, not under
                // the icon (Peter, 23 October 2026). Without this the list lines
                // it up with the first text in the row, which is the model's
                // glyph when the icon is one. A family's dividers read it too
                // (`glassRowGroupDivider`).
                .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                // List-only trailing chrome. The top-bar pill hugs its content and
                // sits between two 44pt buttons — there is no room for a running
                // indicator, tool action buttons or a timestamp, and the chat
                // screen states all three itself.
                if !presentation.isLozenge {
                    listTrailingChrome(pendingAttentionCreatedAt: pending?.createdAt)
                }
            }
        }
        .padding(.vertical, rowVerticalPadding)
        .uiKitIdentifier("UnifiedSessionRow.container")
    }

    /// SF Symbol for the busy indicator: the icon of the machine the chat is
    /// running on. `machineIcon` is only the user's own pick, so a host
    /// without one gets the default host icon, and a chat with no host is
    /// running on this device.
    private var runningIndicatorIcon: String {
        if let machineIcon { return machineIcon }
        if session.machineName != nil { return RemoteMachine.defaultHostIconName }
        #if os(iOS)
        if ProcessInfo.processInfo.isMacCatalystApp { return RemoteMachine.defaultHostIconName }
        return UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        #else
        return RemoteMachine.defaultHostIconName
        #endif
    }

    /// Color of the busy indicator: aligns with the model in use (or the CLI
    /// provider fallback), matching the row's model identity so the pulsing
    /// machine glyph communicates both which Mac is running and which model is
    /// running. When the row itself is idle and only a put-away started chat is
    /// running, uses that running child's model/provider color.
    var runningIndicatorColor: Color {
        Self.resolveRunningIndicatorColor(
            sessionStore: sessionStore,
            session: session,
            startedChatsPutAway: startedChatsPutAway,
            modelIdOverride: modelIdOverride,
            observed: observesLiveCells
        )
    }

    fileprivate static func resolveRunningIndicatorColor(
        sessionStore: SessionListStore,
        session: UnifiedSession,
        startedChatsPutAway: [UnifiedSession],
        modelIdOverride: String?,
        observed: Bool
    ) -> Color {
        if !sessionStore.isRunning(session, observed: observed),
           let runningChild = startedChatsPutAway.first(where: { sessionStore.isRunning($0, observed: observed) }) {
            return runningChild.iconColor()
        }
        return session.iconColor(modelIdOverride: modelIdOverride)
    }

    fileprivate static func liveToolActivity(
        of session: UnifiedSession,
        in sessionStore: SessionListStore,
        observed: Bool
    ) -> AgentActivityEvent? {
        guard let ripul = session.ripulSession else { return nil }
        if let byTab = sessionStore.latestToolActivityForList(for: ripul.id, observed: observed) { return byTab }
        return sessionStore.latestToolActivityForList(for: ripul.sourceChatId, observed: observed)
    }

    @ViewBuilder
    private func listTrailingChrome(pendingAttentionCreatedAt: Double?) -> some View {
        // Buttons a tool puts on the row, on the title line before the column.
        SessionRowActionButtonsSlot(
            sessionStore: sessionStore,
            listVisibility: listVisibility,
            session: session,
            onSessionAction: onSessionAction,
            actionBox: actionBox
        )

        // The time over the row's rightmost icon, both on one centre line:
        // Peter, 17 November 2026, of a time over the group icon ("neither
        // vertically centered with [the person lozenge] or horizontally centred
        // with the person icon"), and 19 November 2026, of a row with three
        // icons ("I want the timer to always stay in the same place, above the
        // right-hand side icon, but centered above it"). The column's two lines
        // take the struts and the gap of the title and subtitle beside it, and
        // the time's is the row's title line. Each item is measured by what it
        // draws (`TrailingColumnTime`, `TrailingColumnSymbol`,
        // `RunningIndicatorSymbol`), so the time centres over the rightmost
        // icon's drawn centre and stays put as tool and running icons come and
        // go to its left.
        VStack(alignment: .sessionRowTrailingAnchor, spacing: lineSpacing) {
            Group {
                if isArchiving {
                    HStack(spacing: 6) {
                        Text("Archiving")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.warning))
                            .uiKitIdentifier("UnifiedSessionRow.archivingLabel")
                        RenderServerSpinner(size: Self.busySpinnerSize)
                            .uiKitIdentifier("UnifiedSessionRow.archivingSpinner")
                    }
                    .uiKitIdentifier("UnifiedSessionRow.archivingIndicator")
                } else if isDeleting {
                    HStack(spacing: 6) {
                        Text(isDeletingFromHost ? "Removing from host" : "Removing")
                            .font(.ripul(.caption))
                            .foregroundStyle(.ripul(.danger))
                            .uiKitIdentifier("UnifiedSessionRow.deletingLabel")
                        RenderServerSpinner(size: Self.busySpinnerSize)
                            .uiKitIdentifier("UnifiedSessionRow.deletingSpinner")
                    }
                    .uiKitIdentifier("UnifiedSessionRow.deletingIndicator")
                } else {
                    // Keep the time text in layout while opening (invisible) so
                    // the trailing slot's width is unchanged when the spinner
                    // replaces it — otherwise the whole row reflows around the
                    // narrower spinner as it appears. The spinner is centred
                    // where the time was, on the trailing anchor.
                    TrailingTimeOrOpeningSpinner(
                        sessionStore: sessionStore,
                        navigationStore: navigationStore,
                        listVisibility: listVisibility,
                        session: session,
                        startedChatsPutAway: startedChatsPutAway,
                        cachedLastActive: cachedLastActive,
                        pendingAttentionCreatedAt: pendingAttentionCreatedAt,
                        isOpening: isOpening
                    )
                }
            }
            .singleLineSlot(
                font: titleStrutFont,
                minHeight: titleSlotMinHeight,
                alignment: .trailing
            )
            .alignmentGuide(.sessionRowTitleLine) { $0[VerticalAlignment.center] }
            // Archiving and removing put their spinner where the time was, on
            // the trailing anchor; the words before it hang out to the leading side.
            .alignmentGuide(.sessionRowTrailingAnchor) { dimensions in
                isArchiving || isDeleting
                    ? dimensions[.trailing] - Self.busySpinnerSize / 2
                    : dimensions[HorizontalAlignment.center]
            }

            RunningIndicatorSlot(
                sessionStore: sessionStore,
                listVisibility: listVisibility,
                session: session,
                startedChatsPutAway: startedChatsPutAway,
                modelIdOverride: modelIdOverride,
                runningIndicatorIcon: runningIndicatorIcon,
                pendingMentionCount: pendingMentionCount,
                isGroupChat: isGroupChat,
                isTeamShared: isTeamShared,
                toolChangeAnimation: toolChangeAnimation
            )
            .singleLineSlot(
                font: detailFont,
                minHeight: Self.listSubtitleMinHeight,
                alignment: .trailing
            )
        }
        // Room for a time of two letters, so the text beside the column keeps
        // its width while the first minute's seconds tick ("9s", "10s").
        .frame(minWidth: 28, alignment: .trailing)
    }

    private static let busySpinnerSize: CGFloat = 15
}

/// Live leading-icon host so tool activity or custom icon updates only
/// re-evaluate the leading icon leaf, and park cleanly while the list is hidden.
@available(iOS 26.0, macOS 26.0, *)
private struct LeadingSessionIconHost: View {
    let sessionStore: SessionListStore
    let listVisibility: SessionListVisibility?
    let session: UnifiedSession
    let startedChatsPutAway: [UnifiedSession]
    let modelIdentity: ModelIdentity?
    let providerIcon: String
    let providerColor: Color
    let iconSize: CGFloat
    let iconWidth: CGFloat
    let animation: Animation?

    @State private var debouncedTool: AgentActivityEvent?
    @State private var hasSyncedInitialTool = false

    var body: some View {
        let observesLive = listVisibility?.observesLiveCells(for: session.id) ?? true
        let ownTool = UnifiedSessionRow.liveToolActivity(of: session, in: sessionStore, observed: observesLive)
        let rawTool = ownTool ?? startedChatsPutAway.lazy.compactMap {
            UnifiedSessionRow.liveToolActivity(of: $0, in: sessionStore, observed: observesLive)
        }.first
        let activeTool = hasSyncedInitialTool ? debouncedTool : rawTool
        let customIcon = sessionStore.customIcon(for: session, observed: observesLive)
        LeadingSessionIcon(
            toolActivity: activeTool,
            customSessionIcon: customIcon,
            modelIdentity: modelIdentity,
            providerIcon: providerIcon,
            providerColor: providerColor,
            iconSize: iconSize,
            iconWidth: iconWidth,
            animation: animation,
            canAnimate: listVisibility?.isSeen ?? true
        )
        .modifier(UnifiedRowToolActivityDebounce(
            raw: rawTool,
            displayed: $debouncedTool,
            hasSyncedInitial: $hasSyncedInitialTool
        ))
    }
}

/// Live subtitle + optional inline-tool line leaf so TodoWrite plans and tool
/// streaming update only this slot instead of `UnifiedSessionRow.body`.
@available(iOS 26.0, macOS 26.0, *)
private struct SessionRowSubtitleSlot: View {
    @Environment(\.sessionRowsKeepOneHeight) private var keepsOneHeight
    let sessionStore: SessionListStore
    let listVisibility: SessionListVisibility?
    let session: UnifiedSession
    let presentation: UnifiedSessionRow.Presentation
    let compactListRow: Bool
    let detailFont: Font
    let familyDepth: Int
    let machineIcon: String?
    let resolvedName: String
    let resolvedIdentityColor: Color
    let hideProjectName: Bool
    let hideBranch: Bool
    let toolChangeAnimation: Animation?

    @State private var debouncedTool: AgentActivityEvent?
    @State private var hasSyncedInitialTool = false

    var body: some View {
        let observesLive = listVisibility?.observesLiveCells(for: session.id) ?? true
        let activePlan: TodoState? = {
            guard let ripul = session.ripulSession else { return nil }
            if let byTab = sessionStore.visibleTodoState(for: ripul.id, observed: observesLive) { return byTab }
            return sessionStore.visibleTodoState(for: ripul.sourceChatId, observed: observesLive)
        }()
        let listPlan: TodoState? = {
            guard let ripul = session.ripulSession else { return nil }
            if let byTab = sessionStore.visibleTodoStateForList(for: ripul.id, observed: observesLive) { return byTab }
            return sessionStore.visibleTodoStateForList(for: ripul.sourceChatId, observed: observesLive)
        }()
        let rawToolActivity = UnifiedSessionRow.liveToolActivity(of: session, in: sessionStore, observed: observesLive)
        let latestToolActivity = hasSyncedInitialTool ? debouncedTool : rawToolActivity
        let subtitleState = SessionSubtitleState.resolve(
            activePlan: activePlan,
            listPlan: listPlan,
            latestToolActivity: latestToolActivity
        )
        let lozengeContent: SessionTitleLozenge.Content? = {
            switch subtitleState {
            case .planInProgress(let plan): return .plan(plan)
            case .toolActivity(let activity): return .tool(activity)
            case .planCompleted(let plan): return .plan(plan)
            default: return nil
            }
        }()
        let subtitleDetail = subtitleState.detailText
        let inlineToolActivity: AgentActivityEvent? = subtitleState.planIsInProgress ? latestToolActivity : nil
        let subtitleKey = subtitleState.subtitleKey(inlineToolActivity: inlineToolActivity)

        Group {
            if lozengeContent != nil || subtitleDetail != nil {
                HStack(spacing: 6) {
                    if let lozengeContent {
                        SessionTitleLozenge(content: lozengeContent)
                    }
                    if let subtitleDetail {
                        Text(subtitleDetail)
                            .font(detailFont)
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .contentTransition(.opacity)
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.detailText")
                    }
                }
            } else {
                HStack(spacing: 4) {
                    if familyDepth == 0, !presentation.isLozenge, let starter = session.startedBy?.title {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.ripulIcon(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                            .accessibilityLabel("Started by")
                        Text(starter)
                            .font(detailFont)
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                            .layoutPriority(0.5)
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.startedBy")
                        Text("·").foregroundStyle(.ripul(.textSecondary))
                    }
                    if let machineIcon {
                        Image(systemName: machineIcon)
                            .font(.ripulIcon(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.machineIcon")
                    }
                    Text(resolvedName)
                        .font(detailFont)
                        .foregroundStyle(resolvedIdentityColor)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .uiKitIdentifier("UnifiedSessionRow.subtitle.providerName")

                    if let project = session.projectName, !hideProjectName,
                       !(familyDepth == 0 && !presentation.isLozenge && session.startedBy?.title != nil) {
                        Text("·").foregroundStyle(.ripul(.textSecondary))
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.projectSeparator")
                        Text(project)
                            .font(detailFont)
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.projectName")
                    }

                    if let branch = session.gitBranch, !hideBranch {
                        Text("·").foregroundStyle(.ripul(.textSecondary))
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.branchSeparator")
                        Image(systemName: "arrow.triangle.branch")
                            .font(.ripulIcon(.caption2))
                            .foregroundStyle(.ripul(.textSecondary))
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.branchIcon")
                        Text(branch)
                            .font(detailFont)
                            .foregroundStyle(.ripul(.textSecondary))
                            .lineLimit(1)
                            .uiKitIdentifier("UnifiedSessionRow.subtitle.branchName")
                    }

                    if !presentation.isLozenge {
                        ForEach(SessionTagVisibility.userTags(session.tags), id: \.self) { tag in
                            TagLozenge(text: tag)
                                .layoutPriority(0.6)
                        }
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)
            }
        }
        .font(compactListRow ? detailFont : nil)
        .singleLineSlot(
            font: detailFont,
            minHeight: presentation.isLozenge ? 16 : UnifiedSessionRow.listSubtitleMinHeight,
            fillsProposedWidth: !presentation.isLozenge
        )
        .animationWhileSessionListSeen(toolChangeAnimation, value: subtitleKey)
        .modifier(UnifiedRowToolActivityDebounce(
            raw: rawToolActivity,
            displayed: $debouncedTool,
            hasSyncedInitial: $hasSyncedInitialTool
        ))

        if let inlineToolActivity, !presentation.isLozenge, !keepsOneHeight {
            HStack(spacing: 6) {
                SessionTitleLozenge(content: .tool(inlineToolActivity))
                if let toolDetail = inlineToolActivity.detail, !toolDetail.isEmpty {
                    Text(toolDetail)
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .contentTransition(.opacity)
                        .uiKitIdentifier("UnifiedSessionRow.inlineTool.detailText")
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            .animationWhileSessionListSeen(toolChangeAnimation, value: subtitleKey)
        }
    }
}

/// Live tool-declared action buttons slot so action updates don't re-evaluate `UnifiedSessionRow.body`.
@available(iOS 26.0, macOS 26.0, *)
private struct SessionRowActionButtonsSlot: View {
    let sessionStore: SessionListStore
    let listVisibility: SessionListVisibility?
    let session: UnifiedSession
    let onSessionAction: ((SessionRowAction) -> Void)?
    let actionBox: SessionRowActionBox?

    var body: some View {
        let observesLive = listVisibility?.observesLiveCells(for: session.id) ?? true
        let actions: [SessionRowAction] = {
            guard let ripul = session.ripulSession else { return [] }
            return sessionStore.sessionActions(for: ripul.id, observed: observesLive)
                ?? sessionStore.sessionActions(for: ripul.sourceChatId, observed: observesLive)
                ?? []
        }()
        ForEach(actions) { action in
            Button {
                if let onSessionAction {
                    onSessionAction(action)
                } else {
                    actionBox?.onSessionAction?(action, session)
                }
            } label: {
                HStack(spacing: 4) {
                    if let icon = action.icon {
                        Image(systemName: icon)
                            .font(.ripulIcon(.caption2, weight: .semibold))
                            .uiKitIdentifier("UnifiedSessionRow.actionButton.icon")
                    }
                    Text(action.label)
                        .font(.ripul(.caption2, weight: .semibold))
                        .uiKitIdentifier("UnifiedSessionRow.actionButton.label")
                }
                .foregroundStyle(action.style == .primary ? Color.accentColor : action.style == .destructive ? Color.ripul(.danger) : Color.ripul(.textSecondary))
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .modifier(GlassCapsuleBackground())
            }
            .uiKitIdentifier("UnifiedSessionRow.actionButton")
            .buttonStyle(.plain)
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
    }
}

/// Trailing time + opening spinner leaf. Reads per-row `NavigationStore` cell
/// locally so setting or clearing `navigatingToSessionId` only touches this leaf.
@available(iOS 26.0, macOS 26.0, *)
private struct TrailingTimeOrOpeningSpinner: View {
    let sessionStore: SessionListStore
    let navigationStore: NavigationStore?
    let listVisibility: SessionListVisibility?
    let session: UnifiedSession
    let startedChatsPutAway: [UnifiedSession]
    let cachedLastActive: Date?
    let pendingAttentionCreatedAt: Double?
    let isOpening: Bool

    var body: some View {
        let observesLive = listVisibility?.observesLiveCells(for: session.id) ?? true
        let navigating = navigationStore?.isNavigating(
            sessionId: session.id,
            ripulSessionId: session.ripulSession?.id,
            observed: observesLive
        ) ?? false
        let effectiveOpening = isOpening || navigating
        ZStack {
            TrailingColumnTime(
                sessionStore: sessionStore,
                listVisibility: listVisibility,
                session: session,
                startedChatsPutAway: startedChatsPutAway,
                cachedLastActive: cachedLastActive,
                pendingAttentionCreatedAt: pendingAttentionCreatedAt
            )
                .opacity(effectiveOpening ? 0 : 1)
                .accessibilityHidden(effectiveOpening)
                .uiKitIdentifier("UnifiedSessionRow.timeText")
            if effectiveOpening {
                RenderServerSpinner(size: 15)
                    .uiKitIdentifier("UnifiedSessionRow.openingSpinner")
            }
        }
    }
}

/// Trailing bottom slot (live tool glyph, running host indicator, mention badge, group/team icons).
@available(iOS 26.0, macOS 26.0, *)
private struct RunningIndicatorSlot: View {
    let sessionStore: SessionListStore
    let listVisibility: SessionListVisibility?
    let session: UnifiedSession
    let startedChatsPutAway: [UnifiedSession]
    let modelIdOverride: String?
    let runningIndicatorIcon: String
    let pendingMentionCount: Int
    let isGroupChat: Bool
    let isTeamShared: Bool
    let toolChangeAnimation: Animation?
    @ScaledMetric(relativeTo: .caption2) private var symbolPointSize: CGFloat = 11
    @State private var debouncedTool: AgentActivityEvent?
    @State private var hasSyncedInitialTool = false

    var body: some View {
        let observesLive = listVisibility?.observesLiveCells(for: session.id) ?? true
        let ownRunning = sessionStore.isRunning(session, observed: observesLive)
        let startedRunning = startedChatsPutAway.reduce(0) {
            sessionStore.isRunning($1, observed: observesLive) ? $0 + 1 : $0
        }
        let isRunning = ownRunning || startedRunning > 0
        let count = pendingMentionCount
        let ownTool = UnifiedSessionRow.liveToolActivity(of: session, in: sessionStore, observed: observesLive)
        let rawToolActivity = ownTool ?? startedChatsPutAway.lazy.compactMap {
            UnifiedSessionRow.liveToolActivity(of: $0, in: sessionStore, observed: observesLive)
        }.first
        let activeToolActivity = hasSyncedInitialTool ? debouncedTool : rawToolActivity
        let toolIcon: String? = activeToolActivity != nil
            ? ToolIconMap.symbol(for: activeToolActivity?.toolNameForIcon)
            : nil
        let indicatorColor = isRunning ? UnifiedSessionRow.resolveRunningIndicatorColor(
            sessionStore: sessionStore,
            session: session,
            startedChatsPutAway: startedChatsPutAway,
            modelIdOverride: modelIdOverride,
            observed: observesLive
        ) : .clear
        // Drawn width of the rightmost icon in the line (whose ink meets the
        // line's trailing edge), so the time above centres over it rather than
        // over the whole row of icons.
        let rightmostInkWidth: CGFloat? = {
            if isTeamShared {
                return SymbolInk.measure("person.3.fill", pointSize: symbolPointSize).inkWidth
            }
            if count > 0 {
                return 18
            }
            if isGroupChat {
                return SymbolInk.measure("person.2.fill", pointSize: symbolPointSize).inkWidth
            }
            if isRunning {
                return RenderServerPulsingSymbol.inkWidth(runningIndicatorIcon)
            }
            if let toolIcon {
                return SymbolInk.measure(toolIcon, pointSize: symbolPointSize).inkWidth
            }
            return nil
        }()
        // The first and last icons give up the blank outside what they draw,
        // so the rightmost icon's drawing ends on the trailing edge.
        HStack(spacing: 4) {
            if let toolIcon {
                TrailingColumnSymbol(
                    systemName: toolIcon,
                    startsColumn: true,
                    endsColumn: !isRunning && count == 0 && !isGroupChat && !isTeamShared
                )
                .modifier(SymbolReplaceWhileSessionListSeen())
                .transition(.opacity)
                .accessibilityLabel(activeToolActivity?.displayName ?? "Tool in use")
                .uiKitIdentifier("UnifiedSessionRow.toolIcon")
            }
            if isRunning {
                RunningIndicatorSymbol(systemName: runningIndicatorIcon, color: indicatorColor,
                                       startsColumn: toolIcon == nil)
                    .accessibilityElement()
                    .accessibilityLabel(ownRunning ? "Running"
                        : "\(startedRunning) \(startedRunning == 1 ? "chat" : "chats") under it running")
                    .transition(.opacity)
                    .uiKitIdentifier("UnifiedSessionRow.phaseIndicator.running")
            }
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.ripul(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.ripul(system: .white))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 2)
                    .frame(width: 18, height: 18)
                    .background(.ripul(system: .systemRed), in: Circle())
                    .accessibilityLabel("Group chat, \(count) unread \(count == 1 ? "mention" : "mentions")")
                    .uiKitIdentifier("UnifiedSessionRow.unreadMentionBadge")
            } else if isGroupChat {
                TrailingColumnSymbol(systemName: "person.2.fill",
                                     startsColumn: toolIcon == nil && !isRunning, endsColumn: !isTeamShared)
                    .accessibilityLabel("Group chat")
                    .uiKitIdentifier("UnifiedSessionRow.groupChatIcon")
            }
            if isTeamShared {
                TrailingColumnSymbol(systemName: "person.3.fill",
                                     startsColumn: toolIcon == nil && !isRunning && count == 0 && !isGroupChat,
                                     endsColumn: true)
                    .accessibilityLabel("Shared with team")
                    .uiKitIdentifier("UnifiedSessionRow.teamSharedIcon")
            }
        }
        .frame(height: 16)
        .alignmentGuide(.sessionRowTrailingAnchor) { dimensions in
            guard let rightmostInkWidth, rightmostInkWidth > 0 else {
                return dimensions[HorizontalAlignment.center]
            }
            return dimensions[.trailing] - rightmostInkWidth / 2
        }
        .animationWhileSessionListSeen(.easeInOut(duration: 0.175), value: isRunning)
        .animationWhileSessionListSeen(toolChangeAnimation, value: toolIcon)
        .modifier(UnifiedRowToolActivityDebounce(
            raw: rawToolActivity,
            displayed: $debouncedTool,
            hasSyncedInitial: $hasSyncedInitialTool
        ))
    }
}

/// Minimum-dwell debouncer for native `UnifiedSessionRow` leaves (matching
/// `SessionToolActivityCoalescer`'s 750ms dwell so native list fallback and the
/// chat title-bar lozenge also stay calm during rapid tool bursts).
private struct UnifiedRowToolActivityDebounce: ViewModifier {
    let raw: AgentActivityEvent?
    @Binding var displayed: AgentActivityEvent?
    @Binding var hasSyncedInitial: Bool

    @State private var lastCommitUptime: TimeInterval = 0
    @State private var pendingTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onAppear {
                if !hasSyncedInitial {
                    displayed = raw
                    hasSyncedInitial = true
                    lastCommitUptime = raw != nil ? ProcessInfo.processInfo.systemUptime : 0
                }
            }
            .onChange(of: raw) { _, next in
                let dwell = SessionToolActivityCoalescer.defaultDwellInterval
                guard let next, next.toolDisplayKey != nil else {
                    pendingTask?.cancel()
                    pendingTask = nil
                    displayed = nil
                    hasSyncedInitial = true
                    lastCommitUptime = 0
                    return
                }
                let current = hasSyncedInitial ? displayed : nil
                guard let current else {
                    pendingTask?.cancel()
                    pendingTask = nil
                    displayed = next
                    hasSyncedInitial = true
                    lastCommitUptime = ProcessInfo.processInfo.systemUptime
                    return
                }
                if current.toolDisplayKey == next.toolDisplayKey {
                    pendingTask?.cancel()
                    pendingTask = nil
                    displayed = next
                    return
                }
                let now = ProcessInfo.processInfo.systemUptime
                let elapsed = now - lastCommitUptime
                if elapsed >= dwell {
                    pendingTask?.cancel()
                    pendingTask = nil
                    displayed = next
                    lastCommitUptime = now
                    return
                }
                let remainingMs = max(1, Int(((dwell - elapsed) * 1000.0).rounded()))
                pendingTask?.cancel()
                pendingTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(remainingMs))
                    guard !Task.isCancelled else { return }
                    displayed = next
                    lastCommitUptime = ProcessInfo.processInfo.systemUptime
                    pendingTask = nil
                }
            }
            .onDisappear {
                pendingTask?.cancel()
                pendingTask = nil
            }
    }
}

/// Sizes a single-line row slot to the height of its reference font strut
/// (at least `minHeight`), so pills, icons, spinners, bold weight changes, or
/// emojis never alter the line's height.
@available(iOS 17.0, macOS 14.0, *)
private struct SingleLineSlotModifier: ViewModifier {
    let font: Font
    var minHeight: CGFloat = 0
    var alignment: Alignment = .leading
    var fillsProposedWidth: Bool = false
    var enabled: Bool = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        if enabled {
            SingleLineSlotLayout(minHeight: minHeight, alignment: alignment,
                                 fillsProposedWidth: fillsProposedWidth,
                                 strutKey: SingleLineStrutHeights.Key(font: font, size: dynamicTypeSize,
                                                                     bold: legibilityWeight == .bold)) {
                Text("Ag")
                    .font(font)
                    .lineLimit(1)
                    .fixedSize()
                    .hidden()
                    .accessibilityHidden(true)
                content
            }
        } else {
            content
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
private extension View {
    func singleLineSlot(
        font: Font,
        minHeight: CGFloat = 0,
        alignment: Alignment = .leading,
        fillsProposedWidth: Bool = false,
        enabled: Bool = true
    ) -> some View {
        modifier(SingleLineSlotModifier(
            font: font,
            minHeight: minHeight,
            alignment: alignment,
            fillsProposedWidth: fillsProposedWidth,
            enabled: enabled
        ))
    }
}

private extension VerticalAlignment {
    /// The middle of a session row's title line. The row's trailing column puts
    /// the time on it, level with the lozenges beside the title.
    enum SessionRowTitleLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    static let sessionRowTitleLine = VerticalAlignment(SessionRowTitleLine.self)
}

private extension HorizontalAlignment {
    /// The drawn centre of the rightmost icon in a session row's trailing
    /// column. The time (or opening/archiving spinner) aligns to it so the
    /// time stays put above the rightmost icon as tool and running icons
    /// appear and disappear beside it.
    enum SessionRowTrailingAnchor: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[HorizontalAlignment.center] }
    }

    static let sessionRowTrailingAnchor = HorizontalAlignment(SessionRowTrailingAnchor.self)
}

@available(iOS 17.0, macOS 14.0, *)
struct SingleLineSlotLayout: Layout {
    let minHeight: CGFloat
    let alignment: Alignment
    /// When true (list-row title and subtitle inside a full-width VStack), accept
    /// a finite proposed width directly without measuring `subviews[1]` or caching
    /// a content width that would go stale when tags, titles, or tool activity change.
    let fillsProposedWidth: Bool
    let strutKey: SingleLineStrutHeights.Key

    struct Cache {
        var strutKey: SingleLineStrutHeights.Key?
        var minHeight: CGFloat?
        var strutHeight: CGFloat?
        var lastProposedWidth: CGFloat?
        var hasMeasuredWidth = false
        var lastContentWidth: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        // Keep the cached strut height when font/Dynamic Type/minHeight are unchanged;
        // invalidate measured content width on subview updates so trailing slots never
        // hold a stale width when text or icons change, while still caching across
        // repeated same-width layout passes during scrolling.
        if cache.strutKey != strutKey || cache.minHeight != minHeight {
            cache = Cache()
        } else {
            cache.hasMeasuredWidth = false
            cache.lastProposedWidth = nil
            cache.lastContentWidth = 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        guard let strut = subviews.first else { return .zero }
        let strutHeight: CGFloat
        if let cached = cache.strutHeight, cache.strutKey == strutKey, cache.minHeight == minHeight {
            strutHeight = cached
        } else {
            let h = max(minHeight, SingleLineStrutHeights.height(for: strutKey) {
                strut.sizeThatFits(.unspecified).height
            })
            cache.strutKey = strutKey
            cache.minHeight = minHeight
            cache.strutHeight = h
            strutHeight = h
        }
        if fillsProposedWidth, let proposedWidth = proposal.width, proposedWidth.isFinite {
            return CGSize(width: proposedWidth, height: strutHeight)
        }
        let contentWidth: CGFloat
        if cache.hasMeasuredWidth && cache.lastProposedWidth == proposal.width {
            contentWidth = cache.lastContentWidth
        } else {
            #if DEBUG
            // Beside `row.strut`: what measuring the slot's content costs (Peter's Duo put 15 s of
            // stalls a day in this function, 21 November 2026; the strut was at most 130 ms a minute).
            let measured = MainThreadSampler.time("row.slotContent") {
                subviews.dropFirst().first?.sizeThatFits(
                    ProposedViewSize(width: proposal.width, height: strutHeight)
                ).width ?? 0
            }
            #else
            let measured = subviews.dropFirst().first?.sizeThatFits(
                ProposedViewSize(width: proposal.width, height: strutHeight)
            ).width ?? 0
            #endif
            cache.hasMeasuredWidth = true
            cache.lastProposedWidth = proposal.width
            cache.lastContentWidth = measured
            contentWidth = measured
        }
        return CGSize(width: contentWidth, height: strutHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        guard let strut = subviews.first else { return }
        strut.place(at: bounds.origin, proposal: .unspecified)
        guard subviews.count > 1 else { return }
        let contentProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        let anchor: UnitPoint = alignment == .trailing ? .trailing : .leading
        let x: CGFloat = alignment == .trailing ? bounds.maxX : bounds.minX
        subviews[1].place(
            at: CGPoint(x: x, y: bounds.midY),
            anchor: anchor,
            proposal: contentProposal
        )
    }

    func explicitAlignment(
        of guide: HorizontalAlignment,
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout Cache
    ) -> CGFloat? {
        guard subviews.count > 1 else { return nil }
        let contentProposal = ProposedViewSize(width: bounds.width, height: bounds.height)
        let dimensions = subviews[1].dimensions(in: contentProposal)
        guard let value = dimensions[explicit: guide] else { return nil }
        let originX: CGFloat = alignment == .trailing ? bounds.maxX - dimensions.width : bounds.minX
        return originX + value
    }
}

/// The "Ag" strut's height, measured once per font, Dynamic Type size and bold-text setting
/// (`NativeChatPerformance.rowStrutCache`). Every layout pass of every row measured it again:
/// `SingleLineSlotLayout.sizeThatFits` was in 15 s of stalls on Peter's Duo in a day
/// (21 November 2026), the most of any Ripul frame. The height is the strut's own, so the
/// pixels are the same.
enum SingleLineStrutHeights {
    struct Key: Hashable {
        let font: Font
        let size: DynamicTypeSize
        let bold: Bool
    }

    /// Layout runs on the main thread.
    nonisolated(unsafe) private static var heights: [Key: CGFloat] = [:]

    static func height(for key: Key, measure: () -> CGFloat) -> CGFloat {
        #if DEBUG
        // For the A/B: what the strut's height costs, measured or cached.
        return MainThreadSampler.time("row.strut") { resolve(key, measure: measure) }
        #else
        return resolve(key, measure: measure)
        #endif
    }

    private static func resolve(_ key: Key, measure: () -> CGFloat) -> CGFloat {
        guard NativeChatPerformance.isEnabled(.rowStrutCache) else { return measure() }
        if let known = heights[key] { return known }
        let measured = measure()
        // A strut measured before its font resolved (zero) is not kept.
        if measured > 0 { heights[key] = measured }
        return measured
    }
}

/// Makes the icon of a chat that has started others the switch for them: a tap
/// puts them away, another brings them back. A small chevron at the icon's
/// corner says which way it stands.
private struct StartedChatsToggle: ViewModifier {
    let count: Int
    let isClosed: Bool
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        if let action {
            Button(action: action) {
                content
                    // Where a disclosure chevron sits: before the icon, level with it.
                    .overlay(alignment: .leading) {
                        Image(systemName: "chevron.right")
                            .font(.ripulIcon(size: 8, weight: .bold))
                            .foregroundStyle(.ripul(.textSecondary))
                            .rotationEffect(.degrees(isClosed ? 0 : 90))
                            .offset(x: -8)
                            .animation(.easeInOut(duration: 0.2), value: isClosed)
                            .accessibilityHidden(true)
                    }
                    // The icon is 28 points wide: reach a finger's width around it.
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(isClosed ? "Show" : "Hide") \(count) \(count == 1 ? "chat" : "chats") under it")
            .uiKitIdentifier("UnifiedSessionRow.startedChatsToggle")
        } else {
            content
        }
    }
}

/// The row's leading icon: shows the active tool's icon for 8 seconds when a
/// tool call starts or changes, then fades back to the user-chosen session
/// icon, model glyph, or provider fallback while the bottom-right slot keeps
/// showing the tool icon. A view of its own so the 8-second fade re-evaluates
/// only the icon and not the whole row.
@available(iOS 26.0, macOS 26.0, *)
struct LeadingSessionIcon: View {
    struct ToolKey: Equatable {
        let toolId: String
        let icon: String
        let detail: String?

        init?(activity: AgentActivityEvent?) {
            guard let activity else { return nil }
            let icon = ToolIconMap.symbol(for: activity.toolNameForIcon)
            switch activity {
            case .toolStart(_, let toolId, _, let detail),
                 .toolEnd(_, let toolId, _, _, let detail):
                self.toolId = toolId
                self.icon = icon
                self.detail = detail
            default:
                return nil
            }
        }
    }

    static let toolDisplayDuration: Duration = .seconds(8)

    let toolActivity: AgentActivityEvent?
    let customSessionIcon: String?
    let modelIdentity: ModelIdentity?
    let providerIcon: String
    let providerColor: Color
    let iconSize: CGFloat
    let iconWidth: CGFloat
    let animation: Animation?
    var canAnimate: Bool = true

    @State private var expiredToolKey: ToolKey?

    private var currentToolKey: ToolKey? {
        ToolKey(activity: toolActivity)
    }

    var activeToolIcon: String? {
        guard let key = currentToolKey, key != expiredToolKey else { return nil }
        return key.icon
    }

    var body: some View {
        ZStack {
            if let toolIcon = activeToolIcon {
                Image(systemName: toolIcon)
                    .font(.ripulIcon(size: iconSize))
                    .foregroundStyle(.ripul(.textSecondary))
                    .frame(width: iconWidth, height: iconSize)
                    .modifier(SymbolReplaceWhileSessionListSeen())
                    .transition(.opacity)
                    .uiKitIdentifier("UnifiedSessionRow.leadingIcon")
            } else if let customIcon = customSessionIcon {
                Image(systemName: customIcon)
                    .font(.ripulIcon(size: iconSize))
                    .foregroundStyle(modelIdentity?.color ?? providerColor)
                    .frame(width: iconWidth, height: iconSize)
                    .modifier(SymbolReplaceWhileSessionListSeen())
                    .transition(.opacity)
                    .uiKitIdentifier("UnifiedSessionRow.leadingIcon")
            } else if let identity = modelIdentity {
                // Model-aligned: family glyph + colour, matching the
                // chat-stream respondent lozenges (web
                // modelIdentity.ts) — keyed off the model, not the
                // CLI harness that carried it.
                Text(identity.glyph)
                    .font(.ripul(size: iconSize))
                    .foregroundStyle(identity.color)
                    .frame(width: iconWidth, height: iconSize)
                    .transition(.opacity)
                    .uiKitIdentifier("UnifiedSessionRow.leadingIcon")
            } else {
                Image(systemName: providerIcon)
                    .font(.ripulIcon(size: iconSize))
                    .foregroundStyle(providerColor)
                    .frame(width: iconWidth, height: iconSize)
                    .modifier(SymbolReplaceWhileSessionListSeen())
                    .transition(.opacity)
                    .uiKitIdentifier("UnifiedSessionRow.leadingIcon")
            }
        }
        .frame(width: iconWidth, height: iconSize)
        .animationWhileSessionListSeen(animation, value: activeToolIcon)
        .task(id: currentToolKey) {
            guard let key = currentToolKey else {
                expiredToolKey = nil
                return
            }
            guard key != expiredToolKey else { return }
            try? await Task.sleep(for: Self.toolDisplayDuration)
            guard !Task.isCancelled else { return }
            withAnimation(canAnimate ? animation : nil) {
                expiredToolKey = key
            }
        }
    }
}

/// The time at the top of a row's trailing column, as wide as what it draws.
///
/// The column is lined up by what is drawn, not by boxes: a letter draws
/// inside its box with blank either side (`TextInk`: 1.53 points before a "1",
/// 0.64 to 0.99 after "s", "m", "h" and "d" in the caption2 system font), and a
/// symbol's image carries blank space of its own (`SymbolInk`). Lined up by
/// their boxes, the icons under the times ended up to a point short of them on
/// Peter's phone (23 October 2026), and a time centred over an icon by its box
/// stood a third of a point off it.
/// Views of their own, so the row itself still reads nothing from the environment,
/// and live `lastActive` updates redraw only this timestamp leaf instead of `UnifiedSessionRow.body`.
private struct TrailingColumnTime: View {
    let sessionStore: SessionListStore
    var listVisibility: SessionListVisibility? = nil
    let session: UnifiedSession
    let startedChatsPutAway: [UnifiedSession]
    let cachedLastActive: Date?
    let pendingAttentionCreatedAt: Double?

    /// Best-known "last active" time. Checks live bridge events, the
    /// resolved session-id cache (for cold start), and scanner file mtime.
    ///
    /// With its started chats put away, the time is the family's: that of
    /// whichever chat in it was active last. Each is read through its own
    /// cell, as this row's is, so the time moves with a chat that is working.
    private var effectiveLastActive: Date {
        let observesLive = listVisibility?.observesLiveCells(for: session.id) ?? true
        var best = liveLastActive(of: session, observed: observesLive)
        for started in startedChatsPutAway { best = max(best, liveLastActive(of: started, observed: observesLive)) }
        if let t = cachedLastActive { best = max(best, t) }
        let mentionTime = observesLive
            ? PendingQuestionStore.shared.latestMentionAt(anyOf: session.attentionKeys)
            : PendingQuestionStore.shared.latestMentionAtUnobserved(anyOf: session.attentionKeys)
        if let t = mentionTime { best = max(best, t) }
        if let createdAt = pendingAttentionCreatedAt { best = max(best, Date(timeIntervalSince1970: createdAt / 1000)) }
        return best
    }

    /// A chat's scanned time, moved on by a live event under any of its names.
    private func liveLastActive(of session: UnifiedSession, observed: Bool) -> Date {
        var best = session.lastUsed
        if let ripul = session.ripulSession {
            if let t = sessionStore.lastActive(for: ripul.id, observed: observed) { best = max(best, t) }
            if let t = sessionStore.lastActive(for: ripul.sourceChatId, observed: observed) { best = max(best, t) }
        }
        for key in session.matchKeys {
            if let t = sessionStore.lastActive(for: key, observed: observed) { best = max(best, t) }
        }
        return best
    }

    var body: some View {
        // The column keeps its own least width (`listTrailingChrome`).
        RelativeTimeText(date: effectiveLastActive, minWidth: nil, inkRole: .caption2)
            .font(.ripul(.caption2))
            .foregroundStyle(.ripul(.textTertiary))
    }
}

/// A symbol under the time in a row's trailing column. The first and last in
/// the line let their image's blank hang outside it, so the line is as wide as
/// what it draws; see `TrailingColumnTime`.
private struct TrailingColumnSymbol: View {
    let systemName: String
    /// Nothing comes before it in the line.
    var startsColumn = false
    /// Nothing follows it in the line.
    let endsColumn: Bool
    /// The size `.caption2` gives a symbol.
    @ScaledMetric(relativeTo: .caption2) private var pointSize: CGFloat = 11
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        Image(systemName: systemName)
            .font(.ripulIcon(.caption2))
            .foregroundStyle(.ripul(.textTertiary))
            .padding(.leading, startsColumn
                     ? -SymbolInk.leadingBlank(systemName, pointSize: pointSize, layoutDirection: layoutDirection) : 0)
            .padding(.trailing, endsColumn
                     ? -SymbolInk.trailingBlank(systemName, pointSize: pointSize, layoutDirection: layoutDirection) : 0)
    }
}

/// The running indicator, pulsing only while the session list can be seen.
///
/// On an iPhone the list stays in place behind an open chat. Its indicators
/// pulsed there unseen, and one moving layer makes the render server compose
/// the whole screen every refresh: 32% of a core on a simulator, measured
/// 8 October 2026, with nothing else animating. A view of its own, so a change
/// re-evaluates the indicators and not the rows.
private struct RunningIndicatorSymbol: View {
    let systemName: String
    let color: Color
    /// Nothing comes before it in the line of icons under the time.
    var startsColumn = false
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @Environment(\.screenIsShown) private var screenIsShown

    /// With `pulsesFollowTab`, the pulse also stops while the Agents tab is behind another: the
    /// list stays mounted and drawn there, and its pulses drew 30 frames a second under a still
    /// Settings on the 17 Pro Max (18 November 2026). Re-read when `screenIsShown` changes.
    private var animates: Bool {
        listCanBeSeen && (screenIsShown || !NativeChatPerformance.isEnabled(.pulsesFollowTab))
    }

    var body: some View {
        // Drawn against its box's trailing edge, so all its blank is before
        // it: first in the line, it gives that up too, and is as wide as what
        // it draws.
        RenderServerPulsingSymbol(systemName: systemName, color: color, animates: animates, hugsTrailingEdge: true)
            .padding(.leading, startsColumn
                     ? -RenderServerPulsingSymbol.leadingBlankHuggingTrailingEdge(systemName) : 0)
    }
}

/// An animation that runs only while the session list can be seen: a new tool
/// coming into a row, rows changing places. On an iPhone the list stays in
/// place behind an open chat, where it would animate every tool event unseen
/// (on 18 October 2026 a phone saw 43-83 a minute). A modifier of its own, so
/// that the list being covered or uncovered re-evaluates this and not the rows.
struct WhileSessionListSeenAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen
    @State private var wasSeen = false

    func body(content: Content) -> some View {
        // Require `wasSeen` as well as `listCanBeSeen`: when a hidden list is
        // uncovered (e.g. a deep link landing on the sessions list, or swiping
        // back from a chat), `listCanBeSeen` flips false -> true in the same
        // pass that `ListWhileHidden` flushes every row change accumulated
        // while hidden. Animating that catch-up pass runs a 350-row animated
        // `UICollectionView` batch diff on the uncover frame; snapping on
        // uncover and arming `wasSeen` afterwards keeps live seen animations.
        content
            .animation(listCanBeSeen && wasSeen ? animation : nil, value: value)
            .onAppear { wasSeen = listCanBeSeen }
            .onChange(of: listCanBeSeen) { _, seen in wasSeen = seen }
    }
}

extension View {
    /// `animation(_:value:)`, while the session list can be seen.
    func animationWhileSessionListSeen<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(WhileSessionListSeenAnimation(animation: animation, value: value))
    }
}

/// A symbol that changes replaces itself with the symbol effect, while the
/// session list can be seen. The effect runs on every change whatever the
/// transaction says, and behind an open chat on an iPhone it ran unseen on every
/// tool event: in the families harness, three rows getting a tool every 0.75 s
/// cost 2.2 s of the app's processor and 1.7 s of the render server's in 30 s
/// (23 October 2026). A modifier of its own, like the animations above.
struct SymbolReplaceWhileSessionListSeen: ViewModifier {
    @Environment(\.ripulSessionListCanBeSeen) private var listCanBeSeen

    func body(content: Content) -> some View {
        content.contentTransition(listCanBeSeen ? .symbolEffect(.replace) : .identity)
    }
}

private struct SessionListCanBeSeenKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False while something covers the whole session list (a chat, on a
    /// narrow screen). Looping decorations in the list stop for that long.
    public var ripulSessionListCanBeSeen: Bool {
        get { self[SessionListCanBeSeenKey.self] }
        set { self[SessionListCanBeSeenKey.self] = newValue }
    }
}

extension UnifiedSession {
    /// The identity of the model the chat runs, from a model picked for it
    /// (`modelIdOverride`, which the row may not have caught up with) or the one
    /// its messages name. nil when neither is a known family.
    func modelIdentity(modelIdOverride: String? = nil) -> ModelIdentity? {
        ModelIdentity.resolve(modelId: modelIdOverride) ?? ModelIdentity.resolve(modelId: model)
    }

    /// The colour of the chat's icon in the list and the title pill, which its
    /// busy indicator and the composer's working star take too: the model's
    /// when it is known, else its CLI's.
    func iconColor(modelIdOverride: String? = nil) -> Color {
        modelIdentity(modelIdOverride: modelIdOverride)?.color
            ?? ProviderConstants.color(for: provider, providerLabel: providerLabel)
    }
}
