import SwiftUI

/// Resolved by the shared web policy. Native renders actions without provider
/// names or a second copy of provider/turn eligibility rules.
public struct RipulComposerAction: Codable, Identifiable, Equatable {
    public let id: String
    public let label: String
    public let description: String
    public let sfSymbol: String
}

struct RipulComposerState: Codable, Equatable {
    let actions: [RipulComposerAction]
    let runningSendLabel: String
}

/// One chat's value in a store kept for every chat, observed on its own: a view that reads
/// one chat's entry redraws when that entry changes, not when another chat's does.
@MainActor
@Observable
final class RipulComposerChatEntry<Value: Equatable> {
    var value: Value?
    init() {}
}

/// Each chat's composer actions. Kept per chat as entries: with one published dictionary,
/// every working agent's change to its own chat redrew the composer of the chat on screen,
/// 86 times a minute on Peter's Duo while he scrolled (15 November 2026).
@MainActor
@Observable
public final class RipulComposerActionStore {
    @ObservationIgnored private var byChat: [String: RipulComposerChatEntry<RipulComposerState>] = [:]
    @ObservationIgnored private var pendingByChat: [String: RipulComposerState] = [:]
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

    /// Made on first read too, so a view reading a chat before its first update observes
    /// the entry that update fills.
    private func entry(_ chatId: String) -> RipulComposerChatEntry<RipulComposerState> {
        if let entry = byChat[chatId] { return entry }
        let entry = RipulComposerChatEntry<RipulComposerState>()
        byChat[chatId] = entry
        return entry
    }
    public func actions(for chatId: String?) -> [RipulComposerAction] {
        guard let chatId else { return [] }
        return entry(chatId).value?.actions ?? []
    }
    public func runningSendLabel(for chatId: String?) -> String {
        guard let chatId else { return "Send" }
        return entry(chatId).value?.runningSendLabel ?? "Send"
    }
    func update(chatId: String, state: RipulComposerState) {
        if isHolding {
            pendingByChat[chatId] = state
            deferUntilRest("composerActions.\(chatId)") { [weak self] in
                self?.flushPending(chatId: chatId)
            }
            return
        }
        pendingByChat.removeValue(forKey: chatId)
        let entry = entry(chatId)
        guard entry.value != state else { return }
        entry.value = state
    }
    private func flushPending(chatId: String) {
        guard let state = pendingByChat.removeValue(forKey: chatId) else { return }
        let entry = entry(chatId)
        guard entry.value != state else { return }
        entry.value = state
    }
    func clear() {
        pendingByChat.removeAll()
        for entry in byChat.values where entry.value != nil { entry.value = nil }
    }
}

/// Each chat's composer goal, kept per chat as entries for the same reason.
@MainActor
@Observable
public final class RipulComposerGoalStore {
    @ObservationIgnored private var byChat: [String: RipulComposerChatEntry<String>] = [:]
    @ObservationIgnored private var pendingByChat: [String: String?] = [:]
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

    private func entry(_ chatId: String) -> RipulComposerChatEntry<String> {
        if let entry = byChat[chatId] { return entry }
        let entry = RipulComposerChatEntry<String>()
        byChat[chatId] = entry
        return entry
    }
    public func goal(for chatId: String?) -> String? {
        guard let chatId, let text = entry(chatId).value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
    func update(chatId: String, goal: String?) {
        let trimmed = goal?.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = (trimmed?.isEmpty == false) ? trimmed : nil
        if isHolding {
            pendingByChat.updateValue(next, forKey: chatId)
            deferUntilRest("composerGoals.\(chatId)") { [weak self] in
                self?.flushPending(chatId: chatId)
            }
            return
        }
        pendingByChat.removeValue(forKey: chatId)
        let entry = entry(chatId)
        guard entry.value != next else { return }
        entry.value = next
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

/// Shared by all native composer layouts and platforms.
struct ComposerActionButtons: View {
    let actions: [RipulComposerAction]
    let pending: Bool
    let onAction: ((String) -> Void)?
    /// The buttons' glass, as the composer's other buttons have it ("clear" unless a
    /// composer switch says otherwise).
    var glassStyle: String = "clear"
    /// As tall as the composer's other buttons in the same row.
    var size: CGFloat = 36
    var body: some View {
        ForEach(actions) { action in
            Button { onAction?(action.id) } label: {
                Image(systemName: action.sfSymbol)
                    .font(.ripulIcon(size: size >= 40 ? 18 : size >= 36 ? 16 : 14, weight: .semibold))
                    .frame(width: size, height: size)
                    .contentShape(Circle())
                    .modifier(GlassCircleModifier(glassStyle: glassStyle))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .disabled(pending || onAction == nil)
            .accessibilityLabel(action.label)
            .accessibilityHint(action.description)
            .help(action.description)
        }
    }
}

/// The message a person is replying to. The web transcript sets it (swipe or
/// Reply), mirrors it here, and attaches it on send; native only shows and
/// cancels it, so the two composers can never disagree about what is quoted.
public struct RipulReplyTarget: Codable, Equatable {
    public let correlationId: String
    public let senderDisplayName: String?
    public let excerpt: String
    public let role: String

    public init(correlationId: String, senderDisplayName: String?, excerpt: String, role: String) {
        self.correlationId = correlationId
        self.senderDisplayName = senderDisplayName
        self.excerpt = excerpt
        self.role = role
    }

    public var label: String {
        senderDisplayName ?? (role == "assistant" ? "Agent" : "Message")
    }
}

/// Quote strip above the native text field while a reply is pending.
struct ReplyTargetStrip: View {
    let target: RipulReplyTarget
    let onCancel: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Color.accentColor)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(target.label)
                    .font(.ripul(.caption, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                Text(target.excerpt)
                    .font(.ripul(.footnote))
                    .foregroundStyle(.ripul(.textSecondary))
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button {
                onCancel?()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.ripulIcon(.body))
                    .foregroundStyle(.ripul(.textSecondary))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel reply")
            .accessibilityIdentifier("ReplyTargetStrip.cancel")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .accessibilityIdentifier("ReplyTargetStrip")
    }
}
