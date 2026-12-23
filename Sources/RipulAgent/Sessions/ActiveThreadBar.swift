#if os(iOS)
import Combine
import Foundation
import SwiftUI

/// Leaf-isolated store for the single bottom-of-chat Active Thread Bar.
/// Never publishes on `AgentBridge` so thread updates only re-render this bar.
@MainActor
final class ActiveThreadBarStore: ObservableObject {
    @Published private(set) var activeThreads: [QuestionThreadRecord] = []

    private var currentChatId: String?
    private var tokenProvider: (() -> String?)?
    private var fetchTask: Task<Void, Never>?
    private var debounceTask: Task<Void, Never>?

    func setChat(_ chatId: String?, tokenProvider: (() -> String?)?) {
        self.tokenProvider = tokenProvider
        let normalized = (chatId?.isEmpty == false) ? chatId : nil
        guard normalized != currentChatId else { return }
        currentChatId = normalized
        fetchTask?.cancel()
        fetchTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        if !activeThreads.isEmpty {
            activeThreads = []
        }
        guard let normalized else { return }
        refreshNow(chatId: normalized, retryIfNoToken: true)
    }

    func scheduleRefresh(for chatId: String?) {
        guard let currentChatId, let chatId, !chatId.isEmpty else { return }
        guard chatId == currentChatId else { return }
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            self?.refreshNow(chatId: currentChatId, retryIfNoToken: false)
        }
    }

    func refreshCurrent() {
        guard let currentChatId else { return }
        refreshNow(chatId: currentChatId, retryIfNoToken: false)
    }

    private func resolveToken() -> String? {
        if let provided = tokenProvider?(), !provided.isEmpty { return provided }
        if let shared = PendingQuestionStore.shared.historyToken(), !shared.isEmpty { return shared }
        return nil
    }

    private func refreshNow(chatId: String, retryIfNoToken: Bool) {
        fetchTask?.cancel()
        fetchTask = Task { [weak self] in
            var token = self?.resolveToken()
            if token == nil, retryIfNoToken {
                for delayMs in [800, 2000] {
                    try? await Task.sleep(for: .milliseconds(delayMs))
                    guard !Task.isCancelled else { return }
                    token = self?.resolveToken()
                    if token != nil { break }
                }
            }
            guard let token, !Task.isCancelled else { return }
            do {
                let fetched = try await QuestionThreadAPI.shared.listOpenThreads(chatId: chatId, token: token)
                guard !Task.isCancelled, let self, self.currentChatId == chatId else { return }
                let filtered = QuestionThreadRules.activeThreads(from: fetched)
                if self.activeThreads != filtered {
                    self.activeThreads = filtered
                }
            } catch {
                #if DEBUG
                print("[ActiveThreadBar] fetch failed chat=\(chatId.suffix(8)): \(error.localizedDescription)")
                #endif
            }
        }
    }

    deinit {
        fetchTask?.cancel()
        debounceTask?.cancel()
    }
}

/// Single pinned summary bar for active sidebar threads directly above the
/// composer inside `ComposerFoldVStack`. Shows at most ONE bar when the chat
/// has ≥ 1 open thread with messages and disappears automatically once all
/// threads close — zero tombstones in the chat stream.
struct ActiveThreadBar: View {
    let bridge: AgentBridge
    var tokenProvider: (() -> String?)? = nil

    @StateObject private var store = ActiveThreadBarStore()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingPicker = false

    private var rawChatId: String? { bridge.currentSourceChatId }
    private var resolvedChatId: String? {
        guard let canonical = bridge.canonicalHostChatId(for: rawChatId) else { return nil }
        // Room topics are surfaced by RoomTopicsOverlayView rather than the single bottom bar.
        if canonical.hasPrefix("room_") { return nil }
        return canonical
    }

    var body: some View {
        let threads = store.activeThreads
        // Concrete VStack (never Group): an empty Group forwards .task/.onReceive
        // to zero children so the initial fetch and live push listeners never run.
        VStack(spacing: 0) {
            if let primary = threads.first {
                barContent(primary: primary, allThreads: threads)
                    .padding(.horizontal, 2)
                    .padding(.top, 2)
                    .padding(.bottom, 8)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: threads.map(\.id))
        .onAppear {
            store.setChat(resolvedChatId, tokenProvider: tokenProvider)
        }
        .task(id: resolvedChatId) {
            store.setChat(resolvedChatId, tokenProvider: tokenProvider)
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulThreadEvent)) { note in // perf-ok: fires only on live WebSocket/APNs thread events
            guard let event = note.object as? ThreadLivePushEvent else { return }
            if event.chatId == resolvedChatId || event.chatId == rawChatId {
                store.scheduleRefresh(for: resolvedChatId)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ripulThreadWindowDidClose)) { note in // perf-ok: fires only when a thread modal dismisses
            let closedChatId = note.object as? String
            if closedChatId == nil || closedChatId == resolvedChatId || closedChatId == rawChatId {
                store.refreshCurrent()
            }
        }
        .ripulSheet(isPresented: $showingPicker, size: .form) { // theme-mapping: active thread picker sheet
            ActiveThreadsPickerSheet(threads: threads) { selected in
                showingPicker = false
                openThread(selected)
            }
        }
    }

    @ViewBuilder
    private func barContent(primary: QuestionThreadRecord, allThreads: [QuestionThreadRecord]) -> some View {
        let extraCount = allThreads.count > 1 ? allThreads.count - 1 : 0
        if extraCount > 0 {
            ActiveThreadGlassRow {
                HStack(spacing: 6) {
                    primaryButton(primary)
                    moreButton(extraCount: extraCount)
                }
            }
            .accessibilityIdentifier("ActiveThreadBar")
        } else {
            primaryButton(primary)
                .accessibilityIdentifier("ActiveThreadBar")
        }
    }

    @ViewBuilder
    private func primaryButton(_ thread: QuestionThreadRecord) -> some View {
        let isLive = thread.activeState != nil
        let isForked = thread.isForked
        let subtitle = QuestionThreadRules.activeThreadSubtitle(for: thread)
        Button {
            openThread(thread)
        } label: {
            HStack(spacing: 8) {
                if isLive {
                    ActiveThreadPulseDot(reduceMotion: reduceMotion, isForked: isForked)
                } else {
                    Image(systemName: isForked ? "arrow.triangle.branch" : "bubble.left.and.text.bubble.right.fill")
                        .font(.ripulIcon(.caption))
                        .foregroundStyle(.ripul(isForked ? .warning : .accent))
                }
                Text(thread.title)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(.ripul(.text))
                    .lineLimit(1)
                    .layoutPriority(1)
                if isForked {
                    HStack(spacing: 3) {
                        if isLive {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.ripulIcon(.caption2, weight: .bold))
                        }
                        Text("Forked")
                            .font(.ripul(.caption2, weight: .bold))
                    }
                    .foregroundStyle(.ripul(.warning))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.ripul(.warning).opacity(0.16), in: Capsule())
                    .accessibilityIdentifier("ActiveThreadBar.forkBadge")
                }
                Text(subtitle)
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(isLive ? (isForked ? .warning : .accent) : .textSecondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("\(thread.messageCount)")
                    .font(.ripul(.caption2, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.ripul(.textSecondary))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.ripul(.textQuaternary), in: Capsule())
                Image(systemName: "chevron.right")
                    .font(.ripulIcon(.caption2, weight: .semibold))
                    .foregroundStyle(.ripul(.textTertiary))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 36)
            .contentShape(Capsule())
        }
        .buttonStyle(ActiveThreadCapsuleButtonStyle(isLive: isLive, isForked: isForked))
        .accessibilityLabel("\(thread.title)\(isForked ? ", forked context" : ""), \(subtitle), \(thread.messageCount) \(thread.messageCount == 1 ? "message" : "messages")")
        .accessibilityHint("Opens active discussion thread")
        .accessibilityIdentifier("ActiveThreadBar.primary")
    }

    @ViewBuilder
    private func moreButton(extraCount: Int) -> some View {
        Button {
            showingPicker = true
        } label: {
            Text("+\(extraCount)")
                .font(.ripul(.caption, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.ripul(.accent))
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .frame(minHeight: 36)
                .contentShape(Capsule())
        }
        .buttonStyle(ActiveThreadCapsuleButtonStyle(isLive: false, isForked: false))
        .accessibilityLabel("\(extraCount) more active \(extraCount == 1 ? "thread" : "threads")")
        .accessibilityHint("Shows all active threads in this chat")
        .accessibilityIdentifier("ActiveThreadBar.more")
    }

    private func openThread(_ record: QuestionThreadRecord) {
        QuestionThreadWindow.show(bridge: bridge, request: QuestionThreadOpenRequest(record: record)) {
            store.refreshCurrent()
        }
    }
}

private struct ActiveThreadPulseDot: View {
    let reduceMotion: Bool
    var isForked: Bool = false
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(Color.ripul(isForked ? .warning : .accent))
            .frame(width: 8, height: 8)
            .opacity(reduceMotion ? 1 : (pulsing ? 0.35 : 1))
            .scaleEffect(reduceMotion ? 1 : (pulsing ? 0.85 : 1))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

private struct ActiveThreadGlassRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 6) { content }
        } else {
            content
        }
    }
}

private struct ActiveThreadCapsuleButtonStyle: ButtonStyle {
    let isLive: Bool
    let isForked: Bool

    func makeBody(configuration: Configuration) -> some View {
        if #available(iOS 26.0, *) {
            configuration.label
                .ripulGlassEffect(.regular.interactive(), in: .capsule, site: "activeThreadBar")
                .overlay {
                    if isForked {
                        Capsule().strokeBorder(Color.ripul(.warning).opacity(isLive ? 0.55 : 0.4), lineWidth: 1)
                    } else if isLive {
                        Capsule().strokeBorder(Color.ripul(.accent).opacity(0.35), lineWidth: 1)
                    }
                }
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
        } else {
            configuration.label
                .background(.ripul(.surface), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(
                        isForked
                            ? Color.ripul(.warning).opacity(isLive ? 0.55 : 0.42)
                            : (isLive ? Color.ripul(.accent).opacity(0.4) : Color.ripul(.separator)),
                        lineWidth: 1
                    )
                }
                .scaleEffect(configuration.isPressed ? 0.985 : 1)
        }
    }
}

private struct ActiveThreadsPickerSheet: View {
    let threads: [QuestionThreadRecord]
    let onSelect: (QuestionThreadRecord) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(threads) { thread in
                        let isLive = thread.activeState != nil
                        let isForked = thread.isForked
                        let subtitle = QuestionThreadRules.activeThreadSubtitle(for: thread)
                        Button {
                            onSelect(thread)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isForked ? "arrow.triangle.branch" : (isLive ? "circle.fill" : "bubble.left.and.text.bubble.right.fill"))
                                    .font(.ripulIcon(isLive && !isForked ? .caption2 : .subheadline))
                                    .foregroundStyle(.ripul(isForked ? .warning : .accent))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(thread.title)
                                            .font(.ripul(.subheadline, weight: .semibold))
                                            .foregroundStyle(.ripul(.text))
                                            .lineLimit(1)
                                        if isForked {
                                            Text("Forked")
                                                .font(.ripul(.caption2, weight: .bold))
                                                .foregroundStyle(.ripul(.warning))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(Color.ripul(.warning).opacity(0.16), in: Capsule())
                                        }
                                    }
                                    Text(subtitle)
                                        .font(.ripul(.caption))
                                        .foregroundStyle(.ripul(isLive ? (isForked ? .warning : .accent) : .textSecondary))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Text("\(thread.messageCount)")
                                    .font(.ripul(.caption2, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.ripul(.textSecondary))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(.ripul(.textQuaternary), in: Capsule())
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .ripulThemedListRows()
            }
            .ripulThemedList()
            .navigationTitle("Active Threads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
#endif
