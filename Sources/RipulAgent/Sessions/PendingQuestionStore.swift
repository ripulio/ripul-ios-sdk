import Foundation
import Observation
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(UserNotifications)
import UserNotifications
#endif

/// An account's unanswered questions, independent of which chat is mounted or
/// has been read. One that came with how it is answered is answered in the
/// Waiting on You screen (WaitingOnYou.swift); any other in its chat.
public struct PendingAgentQuestion: Codable, Equatable, Identifiable, Sendable {
    public let chatId: String
    public let questionId: String
    public let title: String
    public let question: String
    public let blocking: Int
    public let createdAt: Double
    public let expiresAt: Double?
    /// "mention" when a person @'d this account (questionId is the message);
    /// "reply" when an agent ended a narrative turn with a prose question (CTA to come back to chat);
    /// "question", or nil from an older server, for an agent's question card.
    public var kind: String? = nil
    /// Who mentioned this account.
    public var fromName: String? = nil
    /// "owner" for a permission request only this account, the chat's owner,
    /// may answer. The Waiting on You screen comes forward for one as it
    /// arrives, and sends the answer to `machineId`, the Mac that asked.
    public var answerPolicy: String? = nil
    /// How it is answered, for a question in this account's own chat: its
    /// choices, whether several may be chosen, typed words or a date.
    public var options: [PendingQuestionOption]? = nil
    public var multiSelect: Bool? = nil
    public var allowsText: Bool? = nil
    public var passwordInput: Bool? = nil
    public var dateInput: PendingQuestionDateInput? = nil
    public var header: String? = nil
    public var machineId: String? = nil
    public var threadId: String? = nil
    public var actionId: String? = nil
    /// Timeline correlationId of the assistant message this card points back to (e.g. a narrative reply CTA).
    public var messageId: String? = nil
    /// Epoch ms timestamp of that assistant message, for exact-location jumps even after many newer messages.
    public var messageTs: Double? = nil
    /// The project the question is filed under, by name.
    public var project: String? = nil
    /// The agent marked it as a decision (D10 in Projects): the card says so, and its answer is kept as one as given.
    public var decision: PendingQuestionDecision? = nil
    /// Sidebar discussion thread anchored to this question card, when one has been started.
    public var discussionThreadId: String? = nil
    public var discussionMessageCount: Int? = nil
    /// Display names of the people this question is addressed to.
    public var recipients: [String]? = nil
    /// Linked CMS Artefact id when this card opens a cms/v1 decision board.
    public var artefactId: String? = nil
    /// Number of open unresolved `ripulQuestion` items in the linked CMS Artefact.
    public var artefactOpenCount: Int? = nil
    public var id: String { chatId + ":" + questionId }
    public var isMention: Bool { kind == "mention" }
    /// A narrative "Reply in chat" CTA surfaced automatically from a closing prose question.
    public var isReplyCta: Bool { kind == "reply" }
    /// A grouped CMS Artefact review card surfaced from open `ripulQuestion` blocks.
    public var isArtefactReview: Bool {
        !(artefactId?.isEmpty ?? true) && questionId.hasPrefix("artefact_review:")
    }
    /// Timeline correlationId to jump to when opening this item in its chat.
    /// A narrative reply CTA's `questionId` (`reply_cta_*`) is synthetic and never appears
    /// in the chat timeline, so prefer its captured assistant reply `messageId` (falling back
    /// to `anchorTimestamp` when an older host omitted `messageId`).
    public var anchorCorrelationId: String? {
        if let messageId, !messageId.isEmpty { return messageId }
        if isReplyCta || questionId.hasPrefix("reply_cta_") { return nil }
        return questionId.isEmpty ? nil : questionId
    }
    /// Best epoch-ms timestamp to fall back to (and page older history to) when jumping to this item in chat.
    public var anchorTimestamp: Double? {
        if let messageTs, messageTs.isFinite, messageTs > 0 { return messageTs }
        return (createdAt.isFinite && createdAt > 0) ? createdAt : nil
    }
    /// A narrative "Reply in chat" CTA that can accept a free-text reply directly inside the Waiting on You card.
    public var canReplyInCard: Bool {
        isReplyCta && !isArtefactReview && !(machineId?.isEmpty ?? true)
    }
    /// Answered in two steps: a choice is picked, then sent with OK, which shows what is being committed to (Peter,
    /// 24 November 2026: "Tap answers, card shows an ok or cancel, then tap ok"). A permission request stays one tap.
    public var confirmsAnswer: Bool { !isPermission }
    /// A question macOS is asking on one of the owner's Macs (WaitingDialogNotifier.swift), which has no chat.
    public var isMacDialog: Bool { chatId.hasPrefix("mac-dialog:") }
    /// The machine id encoded in a `mac-dialog:<machineId>` chat id.
    public var macDialogMachineId: String? {
        guard isMacDialog else { return nil }
        let id = String(chatId.dropFirst("mac-dialog:".count))
        return id.isEmpty ? nil : id
    }
    /// A yes or no one of the owner's Macs asks about itself (a Trainyard readiness need, such as a diverged
    /// checkout to reset), published by that Mac's host page (fleetAlerts.ts). No chat: the app answers it
    /// from the Mac's live need (FleetAsk.swift).
    public var isFleetAsk: Bool { chatId.hasPrefix("mac-fleet:") }
    /// A Mac host whose web page lost its Ripul (Clerk) session while staying online on its machine token
    /// (HostSignInNotifier.swift). No chat: the Waiting on You card offers a one-tap Sign In button that
    /// grants a one-time sign-in ticket for that Mac.
    public var isMacSignIn: Bool { chatId.hasPrefix("mac-signin:") }
    /// The machine id encoded in a `mac-signin:<machineId>` chat id.
    public var macSignInMachineId: String? {
        guard isMacSignIn else { return nil }
        let id = String(chatId.dropFirst("mac-signin:".count))
        return id.isEmpty ? nil : id
    }
    /// A permission request: an owner approval card, by its policy or, from an older server, its key.
    public var isPermission: Bool { !isMention && !isReplyCta && (answerPolicy == "owner" || questionId.hasPrefix("owner_browser_access_")) }
    /// A password or secret elicitation card whose input must be masked and never echoed.
    public var isPassword: Bool { passwordInput == true || questionId.hasPrefix("owner_browser_access_secret_") }
    /// The agent that asked has stopped waiting, and an answer still reaches it: a question it did not
    /// stop for, or a Claude question or permission request whose call was handed back. Claude's calls go
    /// back after about four minutes (CLI_QUESTION_HANDOFF_MS, 255 s) and the card stays open: a late
    /// answer starts the agent's next turn (lateAnswers.ts). Nothing closes one by age (Peter, 28 October
    /// 2026: it "should not time out").
    public func agentMovedOn(now: Date = Date()) -> Bool {
        guard !isMention, !isReplyCta, !isMacDialog, !isFleetAsk, !isMacSignIn else { return false }
        if blocking == 0 { return true }
        let handedBack = questionId.hasPrefix("cli_ask_user_") || questionId.hasPrefix("cli_interaction_") || isPermission
        return handedBack && now.timeIntervalSince1970 * 1000 - createdAt > 5 * 60_000
    }
    /// It came with how it is answered and where the answer goes, so it can be answered where it is shown.
    public var isAnswerableHere: Bool {
        guard !isMention, !isReplyCta, !isArtefactReview, !isMacDialog, !isFleetAsk, !isMacSignIn else { return false }
        let form = !(options ?? []).isEmpty || allowsText == true || isPassword || dateInput != nil
        // A permission request's ids follow from its key; any other question's come with it.
        return form && (isPermission || (threadId?.isEmpty == false && actionId?.isEmpty == false))
    }
    /// Eligible to jump into a sidebar discussion thread before answering (agent questions, not permissions/secrets/mentions/reply CTAs/host dialogs).
    public var canDiscuss: Bool {
        !isMention && !isReplyCta && !isArtefactReview && !isMacDialog && !isFleetAsk && !isMacSignIn && !isPermission && !isPassword
    }
}

/// One choice, as its card offers it. Its answer is its value, or the label when it has none.
public struct PendingQuestionOption: Codable, Equatable, Hashable, Sendable {
    public let label: String
    public let description: String?
    public var value: String? = nil
    public var answer: String { value ?? label }
}

/// A question its agent marked as a decision: its level ("strategic", "release" or "working"), the title it is kept under
/// in the project's decision log, and what was being decided and why.
public struct PendingQuestionDecision: Codable, Equatable, Hashable, Sendable {
    public let level: String
    public var title: String? = nil
    public var context: String? = nil
    /// The level as the decision log names it.
    public var levelName: String {
        switch level {
        case "strategic": return "Strategic decision"
        case "release": return "Release call"
        default: return "Working ruling"
        }
    }
    /// What the card says of where its answer goes, under the answer it is about to send.
    public func keptNote(project: String?) -> String {
        let kind = levelName.lowercased()
        let place = project.map { "in \($0)" } ?? "in the project's decision log"
        guard let title, !title.isEmpty else { return "Kept as a \(kind) \(place)." }
        return "Kept as a \(kind) \(place): \(title)"
    }
}

/// A question's date picker. Dates are local days ("2026-10-30") or local times ("2026-10-30T14:05").
public struct PendingQuestionDateInput: Codable, Equatable, Hashable, Sendable {
    public var includeTime: Bool? = nil
    public var minDate: String? = nil
    public var maxDate: String? = nil
    public var defaultDate: String? = nil
}

/// A question its agent withdrew before anyone answered it (the `question_card` tool), shown to this account until
/// it is dismissed: what was asked, and why it went. Peter, 23 November 2026: "that withdrawn state still needs to be
/// surfaced to end users". The server lists the last week's under `withdrawn` (GET /v1/notifications/questions).
public struct WithdrawnAgentQuestion: Codable, Equatable, Identifiable, Sendable {
    public let chatId: String
    public let questionId: String
    public let title: String
    public let question: String
    /// The agent's reason, in its words.
    public var reason: String? = nil
    public let withdrawnAt: Double
    public var header: String? = nil
    public var machineId: String? = nil
    public var project: String? = nil
    /// The id the question had while it waited, so its card turns into this one where it is.
    public var id: String { chatId + ":" + questionId }
}

@MainActor @Observable
public final class PendingQuestionStore {
    public static let shared = PendingQuestionStore()
    public private(set) var questions: [PendingAgentQuestion] = [] {
        didSet { noteWaitingCount() }
    }
    /// How many items wait (`waiting.count`), assigned only when it changes: a
    /// badge reads this, not the list. The shell's tab bar read `waiting` for
    /// its badge, so every change to any question (a push, a refresh, a
    /// reading) redrew the whole shell, Home and its lists with it (120 ms on
    /// Peter's Duo, 5 November 2026; docs/main-thread.md, rule 4).
    public private(set) var waitingCount = 0
    public private(set) var accountId: String?
    public private(set) var mentionActivityRevision = 0 {
        didSet { mentionActivityRevisionUnobserved = mentionActivityRevision }
    }
    /// The same, read without observing it (a session list arranging its rows).
    @ObservationIgnored public private(set) var mentionActivityRevisionUnobserved = 0
    @ObservationIgnored private var mentionActivity: [String: Double] = [:]
    @ObservationIgnored private var tokenProvider: (() -> String?)?
    @ObservationIgnored private var refreshTask: Task<Bool, Never>?
    /// When the list was last read from the server: the Waiting on You screen waits for a fresh list before it comes forward.
    /// Not observed: the list is read every ten seconds, and each read redrew whatever had read this, the shell's
    /// tab bar among them, in the middle of a scroll (iPhone 17 Pro Max, 15 November 2026). Watch `freshReads`.
    @ObservationIgnored public private(set) var refreshedAt: Date?
    /// Moves when a read from the server brings a changed list, or brings the fresh list someone is waiting for
    /// (`awaitFreshRead()`): what the Waiting on You screen watches instead of every read.
    public private(set) var freshReads = 0
    @ObservationIgnored private var freshReadAwaited = false

    /// The next read from the server moves `freshReads` even if it brings nothing new.
    public func awaitFreshRead() { freshReadAwaited = true }
    @ObservationIgnored public var visibleChatId: String?
    @ObservationIgnored public var openQuestion: ((PendingAgentQuestion) -> Void)?
    @ObservationIgnored private var dismissed: [PendingAgentQuestion] = []
    /// Questions their agents withdrew, newest first, until this account dismisses them. Never counted as waiting.
    public private(set) var withdrawn: [WithdrawnAgentQuestion] = []
    /// Withdrawn questions dismissed here, sent with each read until the server's list no longer has them.
    @ObservationIgnored private var withdrawnDismissals: [WithdrawnAgentQuestion] = []
    @ObservationIgnored private var firstByCanonicalChatId: [String: PendingAgentQuestion] = [:]
    @ObservationIgnored private var mentionIdsByCanonicalChatId: [String: Set<String>] = [:]
    private let defaults: UserDefaults
    private nonisolated static let persistenceQueue = DispatchQueue(
        label: "io.ripul.pending-questions.persist",
        qos: .utility
    )

    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    public func configure(accountId: String?, tokenProvider: @escaping () -> String?) {
        self.tokenProvider = tokenProvider
        guard self.accountId != accountId else { return }
        refreshTask?.cancel()
        refreshTask = nil
        self.accountId = accountId
        questions = []
        held = []
        withdrawn = []
        withdrawnDismissals = []
        firstByCanonicalChatId = [:]
        mentionIdsByCanonicalChatId = [:]
        let loadedActivity = accountId.flatMap { defaults.dictionary(forKey: "ripul.mentionActivity.\($0)") as? [String: Double] } ?? [:]
        if loadedActivity != mentionActivity {
            mentionActivity = loadedActivity
            mentionActivityRevision &+= 1
        }
        dismissed = accountId.flatMap { defaults.data(forKey: "ripul.dismissedQuestions.\($0)") }
            .flatMap { try? JSONDecoder().decode([PendingAgentQuestion].self, from: $0) } ?? []
        if let accountId, let data = defaults.data(forKey: cacheKey(accountId)),
           let cached = try? JSONDecoder().decode([PendingAgentQuestion].self, from: data) {
            replace(cached)
        }
    }

    /// True when any item is a mention or reply CTA, so the list says "for you", not "to answer".
    public var hasMentions: Bool { waiting.contains { $0.isMention || $0.isReplyCta } }

    /// Everything waiting on this account: what the Waiting on You screen shows and the Agents screen counts.
    public var waiting: [PendingAgentQuestion] { questions + held.filter { kept in !questions.contains { $0.id == kept.id } } + previewItems }

    /// The open permission requests that come with their choices, oldest first: the Waiting on You screen
    /// comes forward for each as it arrives. One without them (asked before requests carried them) is never
    /// brought forward as a link to its chat (Peter, 29 October 2026: "permissions need to be surfaced outside
    /// the chat, not just a link to it inside the chat"): the Mac that asked it asks it again with its choices
    /// (browserAccessPrompt.settleOwnerApprovals), and that one comes forward.
    public var permissionRequests: [PendingAgentQuestion] { waiting.filter { $0.isPermission && $0.isAnswerableHere } }

    /// What brings the Waiting on You screen forward as it arrives: those permission requests, macOS
    /// questions on one of the owner's Macs, and a Mac host that has been signed out of Ripul.
    public var broughtForward: [PendingAgentQuestion] {
        waiting.filter { ($0.isPermission && $0.isAnswerableHere) || $0.isMacDialog || $0.isMacSignIn }
    }

    /// Wired by the host app (QuestionNotifications.swift) to grant a one-time
    /// Clerk sign-in ticket for a signed-out Mac (`mac-signin:<machineId>`).
    /// Returns nil on success, or a human-readable error message on failure.
    @ObservationIgnored public var signInMac: ((_ machineId: String, _ machineName: String) async -> String?)?

    #if canImport(SwiftUI)
    /// Wired by the host app: its card for a question macOS asks on one of the owner's Macs, to be answered on it, and what
    /// it calls once the question has gone. Nil for one it can't show, which is told in words as before.
    @ObservationIgnored public var macQuestionCard: ((_ question: PendingAgentQuestion, _ ended: @escaping () -> Void) -> AnyView?)?
    #endif

    /// A question that was answered, or that nothing waits for any more: let it
    /// go here and in the account's list, as a dismissal does.
    public func settle(_ question: PendingAgentQuestion) {
        held.removeAll { $0.id == question.id }
        if previewItems.contains(question) { previewItems.removeAll { $0 == question }; return }
        dismiss(where: { $0.id == question.id }, includingPermissions: true)
    }

    /// Clear one item from the list without answering it (a permission request is cleared only by an answer).
    public func dismiss(_ question: PendingAgentQuestion) {
        held.removeAll { $0.id == question.id }
        if previewItems.contains(question) { if !question.isPermission { previewItems.removeAll { $0 == question } }; return }
        dismiss(where: { $0.id == question.id })
    }

    /// Number of items currently shown in Waiting on You that can be cleared at once
    /// (every waiting item except permission requests, plus withdrawn notices).
    public var clearableCount: Int {
        waiting.filter { !$0.isPermission }.count + withdrawn.count
    }

    /// Clear every clearable waiting item (questions, reply CTAs, mentions, artefact reviews,
    /// macOS notices) and dismiss all withdrawn notices at once. Permission requests stay
    /// until explicitly allowed or denied.
    public func dismissAllClearable() {
        held.removeAll()
        previewItems.removeAll { !$0.isPermission }
        let clearable = questions.filter { !$0.isPermission }
        let existingDismissed = Set(dismissed.map(\.id))
        let newlyDismissed = clearable.filter { !existingDismissed.contains($0.id) }
        let withdrawnToDismiss = withdrawn
        if !newlyDismissed.isEmpty {
            dismissed += newlyDismissed
            if let account = accountId {
                Self.persistEncodable(dismissed, forKey: "ripul.dismissedQuestions.\(account)", defaults: defaults)
            }
        }
        if !withdrawnToDismiss.isEmpty {
            let existingWithdrawn = Set(withdrawnDismissals.map(\.id))
            withdrawnDismissals += withdrawnToDismiss.filter { !existingWithdrawn.contains($0.id) }
            withdrawn = []
        }
        let removedIds = Set(clearable.map(\.id) + withdrawnToDismiss.map(\.id))
        if !removedIds.isEmpty {
            Self.removeDeliveredNotifications(forItemIds: removedIds)
        }
        replace(questions)
        if !newlyDismissed.isEmpty || !withdrawnToDismiss.isEmpty {
            Task { await refresh() }
        }
    }

    /// Dismiss any `mac-dialog:` questions whose Mac was re-enrolled under a
    /// new machine id with the same name, or whose Mac is no longer in the
    /// account's online machine list past the 3-minute presence window.
    public func pruneMacDialogs(activeMachines: [(machineId: String, displayName: String)], now: Date = Date()) {
        guard !activeMachines.isEmpty else { return }
        let activeIds = Set(activeMachines.map(\.machineId))
        let nowMs = now.timeIntervalSince1970 * 1000
        func normalizedName(_ s: String) -> String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return lower.hasSuffix(".local") ? String(lower.dropLast(6)) : lower
        }
        let activeNames = Set(activeMachines.map { normalizedName($0.displayName) }.filter { !$0.isEmpty })
        let stale = questions.filter { item in
            guard let mid = item.macDialogMachineId ?? item.macSignInMachineId else { return false }
            if activeIds.contains(mid) { return false }
            if activeNames.contains(normalizedName(item.title)) { return true }
            return nowMs - item.createdAt > 3 * 60_000
        }
        guard !stale.isEmpty else { return }
        let staleIds = Set(stale.map(\.id))
        dismiss(where: { staleIds.contains($0.id) })
    }

    /// Keeps a question's card until the person has done with it, though nothing waits for its answer any more: it was
    /// answered, and there is something to say about how that went. `settle` and `dismiss` let it go.
    public func hold(_ question: PendingAgentQuestion) {
        if !held.contains(where: { $0.id == question.id }) { held.append(question) }
    }
    private var held: [PendingAgentQuestion] = [] {
        didSet { noteWaitingCount() }
    }

    /// Samples for checking the Waiting on You screen on a simulator, which no Mac waits for.
    private var previewItems: [PendingAgentQuestion] = [] {
        didSet { noteWaitingCount() }
    }

    @ObservationIgnored public private(set) var questionsRevision = 0

    private func noteWaitingCount() {
        questionsRevision &+= 1
        let count = waiting.count
        if count != waitingCount { waitingCount = count }
    }

    #if DEBUG
    /// Put a sample of each kind of item in the list: a permission request from a member's chat, questions
    /// with choices, several choices, typed words and a date, one answered only in its chat, a mention, and one macOS asks.
    /// Debug builds only: the app does it when launched with RIPUL_PREVIEW_PERMISSION_REQUEST=1. Answering
    /// one says no Mac can be reached, which shows the card's other state.
    public func showPreviewItems() {
        let now = Date().timeIntervalSince1970 * 1000
        func item(_ id: String, _ title: String, _ question: String, minutesAgo: Double) -> PendingAgentQuestion {
            var sample = PendingAgentQuestion(chatId: "preview-\(id)", questionId: id, title: title, question: question,
                blocking: 1, createdAt: now - minutesAgo * 60_000, expiresAt: nil)
            sample.kind = "question"
            sample.threadId = "preview-thread-\(id)"
            sample.actionId = "preview-action-\(id)"
            sample.machineId = "preview-mac"
            return sample
        }
        var permission = item("owner_browser_access_preview", "App 3.0 review", "Sam Rivers asked the agent for something that changes files or runs "
            + "commands in the repo acme-app (/Users/you/Documents/acme-app) on your Mac. Commands run as you. "
            + "The agent is held to that repo and its worktrees by a check on each command, which is not a sandbox. Allow it?", minutesAgo: 3)
        permission.answerPolicy = "owner"
        permission.header = "Folder access"
        permission.options = [
            .init(label: "Allow for one hour", description: "For Sam Rivers's requests in this chat, in this folder only."),
            .init(label: "Allow once", description: "For the one action that is waiting."),
            .init(label: "Always, for Sam Rivers in this chat", description: "Sam Rivers's requests use this folder without asking you again."),
            .init(label: "Permanently for this repo", description: "Sam Rivers's requests in any of your chats on this Mac read and change this repo and its worktrees."),
            .init(label: "Don't allow", description: "Nothing is read or changed there."),
        ]
        var colour = item("cli_ask_user_preview_0", "Website refresh", "Which **colour** should the new header use?", minutesAgo: 42)
        colour.header = "Header colour"
        colour.allowsText = true
        colour.options = [.init(label: "Navy", description: "Matches the logo"), .init(label: "Teal", description: "The accent we use for links"),
                          .init(label: "Paper", description: "Warm off-white, no contrast change")]
        var checks = item("cli_ask_user_preview_1", "Release 3.1", "Which checks should run before the release?", minutesAgo: 90)
        checks.multiSelect = true
        checks.options = [.init(label: "Unit tests", description: nil), .init(label: "Simulator run", description: "About ten minutes"),
                          .init(label: "Phone install", description: nil)]
        var decision = item("cli_ask_user_preview_2", "Release 3.1", "Ship the pay-in-advance fix in 3.1, or wait for 3.2?", minutesAgo: 60)
        decision.project = "App 3.1"
        decision.decision = PendingQuestionDecision(level: "release", title: "Pay-in-advance fix in 3.1")
        decision.options = [.init(label: "In 3.1", description: "It goes out with this release, tested with the rest."),
                            .init(label: "Wait for 3.2", description: "3.1 ships without it; the workaround stays.")]
        var date = item("ask_date_preview", "Rota planner", "When should the rota start?", minutesAgo: 130)
        date.dateInput = PendingQuestionDateInput(includeTime: false, minDate: nil, maxDate: nil, defaultDate: nil)
        let table = item("ask_table_preview", "Data clean-up", "Which of these rows should be merged? The table is in the chat.", minutesAgo: 200)
        var mention = item("msg_preview", "Design review", "Can you look at the new settings screen before I send it round?", minutesAgo: 15)
        mention.kind = "mention"
        mention.fromName = "Sam"
        // A question macOS asks, whose Mac the host app plays (MacQuestionPreview.swift).
        let macDialog = PendingAgentQuestion(chatId: "mac-dialog:preview-mac", questionId: "dialog-2149-1", title: "MacBook",
            question: "xcodebuild wants to use your confidential information stored in “github.com” in your keychain. To allow this, enter the “login” keychain password. Password: (Always Allow / Deny / Allow)",
            blocking: 1, createdAt: now - 60_000, expiresAt: nil)
        previewItems = [permission, colour, checks, decision, date, table, mention, macDialog]
    }
    #endif

    /// Kept after reading a mention: reading must not move the chat backwards.
    public func latestMentionAt(anyOf keys: @autoclosure () -> [String]) -> Date? {
        _ = mentionActivityRevision
        return latestMentionAtUnobserved(anyOf: keys())
    }

    func latestMentionAtUnobserved(anyOf keys: @autoclosure () -> [String]) -> Date? {
        guard !mentionActivity.isEmpty else { return nil }
        let keys = keys()
        var latest: Double?
        for key in keys {
            if let ts = mentionTimestamp(for: key), ts > (latest ?? -.infinity) {
                latest = ts
            }
        }
        return latest.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    /// Allocation-free mention timestamp lookup across a session's aliases and tab host ids.
    func latestMentionAt(for session: UnifiedSession, extraHosts: @autoclosure () -> [String] = []) -> Date? {
        _ = mentionActivityRevision
        guard !mentionActivity.isEmpty else { return nil }
        var latest: Double?
        @inline(__always)
        func consider(_ key: String) {
            if let ts = mentionTimestamp(for: key), ts > (latest ?? -.infinity) {
                latest = ts
            }
        }
        session.forEachReadStateKey(consider)
        if let hostChatId = session.ripulSession?.hostChatId { consider(hostChatId) }
        for host in extraHosts() { consider(host) }
        return latest.map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    @inline(__always)
    private func mentionTimestamp(for key: String) -> Double? {
        if let direct = mentionActivity[key] { return direct }
        guard key.hasPrefix("cli_") else { return nil }
        return mentionActivity[String(key.dropFirst(4))]
    }

    /// Show the account-scoped attention row as soon as its push arrives,
    /// including when a token refresh or a network read is temporarily failing.
    @discardableResult public func receivePush(_ payload: [AnyHashable: Any]) -> Bool {
        guard let accountId, payload["userId"] as? String == accountId,
              payload["type"] as? String == "agentQuestion",
              let chatId = payload["chatId"] as? String, !chatId.isEmpty,
              let questionId = payload["questionId"] as? String, !questionId.isEmpty,
              let title = payload["title"] as? String,
              let aps = payload["aps"] as? [String: Any],
              let alert = aps["alert"] as? [String: Any],
              let question = alert["body"] as? String,
              let createdAt = payload["createdAt"] as? Double, createdAt.isFinite, createdAt > 0,
              let expiresAt = payload["expiresAt"] as? Double, expiresAt.isFinite,
              expiresAt > Date().timeIntervalSince1970 * 1000 else { return false }
        let itemId = "\(chatId):\(questionId)"
        let known = questions.first(where: { $0.id == itemId })
        // Keep the full question text already loaded from the API; APNs alert bodies are truncated for push payloads.
        let preservedQuestion = (known != nil && !known!.question.isEmpty) ? known!.question : question
        var item = PendingAgentQuestion(chatId: chatId, questionId: questionId, title: title,
            question: preservedQuestion, blocking: payload["blocking"] as? Int ?? 0,
            createdAt: createdAt, expiresAt: expiresAt)
        // What the list already knows of it (its choices, the Mac that asked, discussion badge) is not lost to the push.
        if let known {
            item.options = known.options; item.header = known.header; item.machineId = known.machineId
            item.threadId = known.threadId; item.actionId = known.actionId
            item.messageId = known.messageId; item.messageTs = known.messageTs
            item.multiSelect = known.multiSelect; item.allowsText = known.allowsText; item.dateInput = known.dateInput
            item.project = known.project; item.decision = known.decision; item.recipients = known.recipients
            item.artefactId = known.artefactId; item.artefactOpenCount = known.artefactOpenCount
            item.discussionThreadId = known.discussionThreadId; item.discussionMessageCount = known.discussionMessageCount
        }
        if let messageId = payload["messageId"] as? String, !messageId.isEmpty {
            item.messageId = messageId
        }
        if let messageTs = payload["messageTs"] as? Double, messageTs.isFinite, messageTs > 0 {
            item.messageTs = messageTs
        }
        let pushKind = payload["kind"] as? String
        item.kind = (pushKind == "mention" || pushKind == "reply") ? pushKind : "question"
        item.fromName = payload["fromName"] as? String
        item.answerPolicy = payload["answerPolicy"] as? String
        if ChatSlideProbe.isHolding {
            let isDismissed = dismissed.contains { $0.id == item.id }
            ChatSlideProbe.afterSlide("pendingQuestions.push.\(item.id)") { [weak self] in
                guard let self, self.accountId == accountId else { return }
                if self.questions.first(where: { $0.id == item.id })?.options == nil {
                    Task { await self.refresh() }
                }
                self.replace(self.questions.filter { $0.id != item.id } + [item])
                Self.persistEncodable(self.questions, forKey: self.cacheKey(accountId), defaults: self.defaults)
            }
            return !isDismissed
        }
        // A push carries no choices: the list has them, so read it now and the question can be answered.
        if questions.first(where: { $0.id == item.id })?.options == nil { Task { await refresh() } }
        replace(questions.filter { $0.id != item.id } + [item])
        Self.persistEncodable(questions, forKey: cacheKey(accountId), defaults: defaults)
        return questions.contains { $0.id == item.id }
    }

    /// A mention is answered by reading it: opening the chat clears it.
    /// Agent questions and reply CTAs stay until answered/replied to or dismissed.
    public func clearMentions(anyOf keys: [String]) {
        let aliases = Set(keys.map(Self.canonical))
        guard questions.contains(where: { $0.isMention && aliases.contains(Self.canonical($0.chatId)) }) else { return }
        dismiss(where: { $0.isMention && aliases.contains(Self.canonical($0.chatId)) })
    }

    /// A narrative "Reply in chat" CTA clears once the person replies in that chat.
    public func clearReplyCtas(anyOf keys: [String]) {
        let aliases = Set(keys.map(Self.canonical))
        guard questions.contains(where: { $0.isReplyCta && aliases.contains(Self.canonical($0.chatId)) }) else { return }
        dismiss(where: { $0.isReplyCta && aliases.contains(Self.canonical($0.chatId)) })
    }

    public func first(anyOf keys: @autoclosure () -> [String]) -> PendingAgentQuestion? {
        guard !questions.isEmpty else { return nil }
        let keys = keys()
        var earliest: PendingAgentQuestion?
        for key in keys {
            if let match = firstQuestion(for: key) {
                if let current = earliest {
                    if match.createdAt < current.createdAt { earliest = match }
                } else {
                    earliest = match
                }
            }
        }
        return earliest
    }

    /// `observed: false` for a list that observes the questions through a watcher of
    /// its own (`GlassSessionsList`'s `ListOrderWatcher`) rather than in its body.
    func first(for session: UnifiedSession, extraHosts: @autoclosure () -> [String] = [],
               observed: Bool = true) -> PendingAgentQuestion? {
        if observed { guard !questions.isEmpty else { return nil } }
        guard !firstByCanonicalChatId.isEmpty else { return nil }
        var earliest: PendingAgentQuestion?
        @inline(__always)
        func consider(_ key: String) {
            guard let match = firstQuestion(for: key) else { return }
            if let current = earliest {
                if match.createdAt < current.createdAt { earliest = match }
            } else {
                earliest = match
            }
        }
        session.forEachReadStateKey(consider)
        if let hostChatId = session.ripulSession?.hostChatId { consider(hostChatId) }
        for host in extraHosts() { consider(host) }
        return earliest
    }

    @inline(__always)
    private func firstQuestion(for key: String) -> PendingAgentQuestion? {
        if let direct = firstByCanonicalChatId[key] { return direct }
        guard key.hasPrefix("cli_") else { return nil }
        return firstByCanonicalChatId[String(key.dropFirst(4))]
    }

    /// Unread mentions for this row, excluding agent questions. A shared chat
    /// can have several local/owner aliases, and push plus inbox delivery can
    /// repeat a message; count each message only once across all of them.
    public func unreadMentionCount(anyOf keys: @autoclosure () -> [String]) -> Int {
        // Observe the live list even though the lookup index itself is ignored.
        guard !questions.isEmpty else { return 0 }
        let keys = keys()
        var ids = Set<String>()
        for key in keys {
            if let mentions = mentionIdsByCanonicalChatId[Self.canonical(key)] {
                ids.formUnion(mentions)
            }
        }
        return ids.count
    }

    public func isViewing(_ chatId: String) -> Bool {
        visibleChatId.map { Self.canonical($0) == Self.canonical(chatId) } ?? false
    }

    public static func canonical(_ id: String) -> String {
        id.hasPrefix("cli_") ? String(id.dropFirst(4)) : id
    }

    /// Clears attention only; never submits an answer or cancels the agent.
    /// A permission request stays: it is cleared only by being answered.
    public func dismiss(anyOf keys: [String]) {
        let aliases = Set(keys.map(Self.canonical))
        dismiss(where: { aliases.contains(Self.canonical($0.chatId)) })
    }

    private func dismiss(where matches: (PendingAgentQuestion) -> Bool, includingPermissions: Bool = false) {
        guard let account = accountId else { return }
        dismissed += questions.filter { matches($0) && (includingPermissions || !$0.isPermission) }
        Self.persistEncodable(dismissed, forKey: "ripul.dismissedQuestions.\(account)", defaults: defaults)
        replace(questions)
        Task { await refresh() }
    }

    @discardableResult public func refresh() async -> Bool {
        // Expiry is known locally even when offline or signed out, but skip synchronous
        // mutations mid-scroll; the fetched reply below waits for scroll rest before applying.
        if !ChatSlideProbe.isHolding {
            replace(questions)
        }
        if let refreshTask { return await refreshTask.value }
        let transport = Self.standaloneApiTransport
        let account: String
        let token: String?
        if transport != nil {
            account = accountId ?? "standalone-local"
            token = tokenProvider?()
        } else {
            guard let acc = accountId, let tok = tokenProvider?() else { return false }
            account = acc
            token = tok
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return false }
            do {
                // Persisted dismissals also act as an offline retry queue. The
                // server's closed tombstone makes retries idempotent.
                let sentDismissals = Set(self.dismissed.map(\.id))
                var usedBatch = false
                if self.dismissed.count + self.withdrawnDismissals.count > 1 {
                    let closeChunks = stride(from: 0, to: self.dismissed.count, by: 200).map {
                        Array(self.dismissed[$0..<min($0 + 200, self.dismissed.count)])
                    }
                    let withdrawnChunks = stride(from: 0, to: self.withdrawnDismissals.count, by: 200).map {
                        Array(self.withdrawnDismissals[$0..<min($0 + 200, self.withdrawnDismissals.count)])
                    }
                    let rounds = max(closeChunks.count, withdrawnChunks.count)
                    var batchSucceeded = true
                    var fallbackToSingle = false
                    for round in 0..<rounds {
                        var payload: [String: Any] = [:]
                        if round < closeChunks.count {
                            payload["batchClose"] = closeChunks[round].map { ["chatId": $0.chatId, "questionId": $0.questionId] }
                        }
                        if round < withdrawnChunks.count {
                            payload["batchDismissWithdrawn"] = withdrawnChunks[round].map { ["chatId": $0.chatId, "questionId": $0.questionId] }
                        }
                        let batchBody = try JSONSerialization.data(withJSONObject: payload)
                        let statusCode: Int
                        if let transport {
                            statusCode = (await transport("POST", "/v1/notifications/questions", ["Content-Type": "application/json"], batchBody))?.0 ?? 500
                        } else {
                            var batchReq = URLRequest(url: AgentConfiguration.defaultBaseURL
                                .appendingPathComponent("api/v1/notifications/questions"))
                            batchReq.httpMethod = "POST"
                            batchReq.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
                            batchReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
                            batchReq.timeoutInterval = 15
                            batchReq.httpBody = batchBody
                            let (_, response) = try await URLSession.shared.data(for: batchReq)
                            statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                        }
                        let currentAccount = transport != nil ? (self.accountId ?? "standalone-local") : self.accountId
                        guard !Task.isCancelled, currentAccount == account else { return false }
                        if statusCode == 400 {
                            // Older server that predates batchClose: fall back cleanly to single-item closes.
                            fallbackToSingle = true
                            batchSucceeded = false
                            break
                        }
                        if statusCode != 200 {
                            return false
                        }
                    }
                    usedBatch = batchSucceeded && !fallbackToSingle
                }
                if !usedBatch {
                    for question in self.dismissed {
                        let closeBody = try JSONSerialization.data(withJSONObject: ["chatId": question.chatId, "questionId": question.questionId, "closed": true])
                        let statusCode: Int
                        if let transport {
                            statusCode = (await transport("POST", "/v1/notifications/questions", ["Content-Type": "application/json"], closeBody))?.0 ?? 500
                        } else {
                            var close = URLRequest(url: AgentConfiguration.defaultBaseURL
                                .appendingPathComponent("api/v1/notifications/questions"))
                            close.httpMethod = "POST"
                            close.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
                            close.setValue("application/json", forHTTPHeaderField: "Content-Type")
                            close.timeoutInterval = 15
                            close.httpBody = closeBody
                            let (_, response) = try await URLSession.shared.data(for: close)
                            statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
                        }
                        let currentAccount = transport != nil ? (self.accountId ?? "standalone-local") : self.accountId
                        guard !Task.isCancelled, currentAccount == account, statusCode == 200 else { return false }
                    }
                    // Withdrawn questions seen here: best effort, so a failure never holds up the read.
                    for item in self.withdrawnDismissals {
                        _ = await Self.sendWithdrawnDismissal(item, token: token ?? "")
                    }
                }
                let data: Data
                if let transport {
                    guard let reply = await transport("GET", "/v1/notifications/questions", [:], nil), !Task.isCancelled, (self.accountId ?? "standalone-local") == account, reply.0 == 200 else { return false }
                    data = reply.1
                } else {
                    var request = URLRequest(url: AgentConfiguration.defaultBaseURL
                        .appendingPathComponent("api/v1/notifications/questions"))
                    request.setValue("Bearer \(token ?? "")", forHTTPHeaderField: "Authorization")
                    request.cachePolicy = .reloadIgnoringLocalCacheData
                    request.timeoutInterval = 15
                    let (fetched, response) = try await URLSession.shared.data(for: request)
                    guard !Task.isCancelled, self.accountId == account,
                          (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
                    data = fetched
                }
                // Never decode JSON or mutate observed `questions` / `waitingCount`
                // on @MainActor while a scroll or slide gesture is active (caused
                // 42 ms mid-scroll `WorkspaceBar.body` hitches on Home and Chat).
                await ChatSlideProbe.waitForScrollRest()
                let stillSameAccount = transport != nil
                    ? ((self.accountId ?? "standalone-local") == account)
                    : (self.accountId == account)
                guard !Task.isCancelled, stillSameAccount else { return false }
                // `withdrawn` is absent from a server older than 23 November 2026.
                struct Reply: Decodable { let questions: [PendingAgentQuestion]; let withdrawn: [WithdrawnAgentQuestion]? }
                let reply = try JSONDecoder().decode(Reply.self, from: data)
                self.applyServerSnapshot(
                    questions: reply.questions,
                    withdrawn: reply.withdrawn ?? [],
                    sentDismissals: sentDismissals,
                    account: account
                )
            } catch {
                // A failed read is unknown, not evidence that questions closed.
                return false
            }
            return true
        }
        refreshTask = task
        let success = await task.value
        let currentAccount = transport != nil ? (accountId ?? "standalone-local") : accountId
        if currentAccount == account { refreshTask = nil }
        return success
    }

    func applyServerSnapshot(
        questions incomingQuestions: [PendingAgentQuestion],
        withdrawn incomingWithdrawn: [WithdrawnAgentQuestion],
        sentDismissals: Set<String>,
        account: String
    ) {
        receiveWithdrawn(incomingWithdrawn)
        let before = questions
        let dismissedBefore = dismissed
        replace(incomingQuestions)
        refreshedAt = Date()
        if freshReadAwaited || questions != before {
            freshReadAwaited = false
            freshReads &+= 1
        }
        // A successful list after the closes confirms they cannot return.
        let liveIds = Set(incomingQuestions.map(\.id))
        dismissed.removeAll { sentDismissals.contains($0.id) && !liveIds.contains($0.id) }
        if dismissed != dismissedBefore {
            Self.persistEncodable(dismissed, forKey: "ripul.dismissedQuestions.\(account)", defaults: defaults)
        }
        if questions != before {
            Self.persistEncodable(questions, forKey: cacheKey(account), defaults: defaults)
        }
    }

    /// Testable entry point verifying that server question snapshots defer observed
    /// `waitingCount` / `questions` mutations while a scroll is held and flush at rest.
    func applyServerSnapshotWhenIdle(
        questions incomingQuestions: [PendingAgentQuestion],
        withdrawn incomingWithdrawn: [WithdrawnAgentQuestion] = [],
        sentDismissals: Set<String> = [],
        account: String,
        queue: ScrollDeferredWorkQueue
    ) {
        queue.enqueue("pendingQuestions.refresh") { [weak self] in
            guard let self else { return }
            self.applyServerSnapshot(
                questions: incomingQuestions,
                withdrawn: incomingWithdrawn,
                sentDismissals: sentDismissals,
                account: account
            )
        }
    }

    /// The server's withdrawn questions, less those dismissed here. One newly withdrawn takes its stale
    /// notification off the phone, so nobody answers what is no longer asked from the lock screen.
    func receiveWithdrawn(_ listed: [WithdrawnAgentQuestion]) {
        let listedIds = Set(listed.map(\.id))
        withdrawnDismissals.removeAll { !listedIds.contains($0.id) }
        let dismissedIds = Set(withdrawnDismissals.map(\.id))
        let shown = listed.filter { !dismissedIds.contains($0.id) }
        guard shown != withdrawn else { return }
        let knownIds = Set(withdrawn.map(\.id))
        let arrived = shown.filter { !knownIds.contains($0.id) }
        withdrawn = shown
        if !arrived.isEmpty { Self.removeDeliveredNotifications(for: arrived) }
    }

    public typealias StandaloneApiTransport = @Sendable (
        _ method: String,
        _ path: String,
        _ headers: [String: String],
        _ body: Data?
    ) async -> (Int, Data)?

    private final class StandaloneTransportBox: @unchecked Sendable {
        let lock = NSLock()
        var handler: StandaloneApiTransport?
    }

    private static let standaloneTransportBox = StandaloneTransportBox()

    /// Optional standalone API transport (set by `StandaloneWorkspace` when running on a paired Mac's
    /// local `workerd` server). Routes Projects, Decisions, Bugs, and Bug Attachments away from Ripul Cloud.
    public nonisolated static var standaloneApiTransport: StandaloneApiTransport? {
        get {
            standaloneTransportBox.lock.lock()
            defer { standaloneTransportBox.lock.unlock() }
            return standaloneTransportBox.handler
        }
        set {
            standaloneTransportBox.lock.lock()
            defer { standaloneTransportBox.lock.unlock() }
            standaloneTransportBox.handler = newValue
        }
    }

    /// The account's sign-in for a read of its list of questions (QuestionList.swift); nil when signed out.
    package func historyToken() -> String? {
        if Self.standaloneApiTransport != nil { return "standalone-local" }
        return accountId == nil ? nil : tokenProvider?()
    }

    /// Take a withdrawn question off this account's list: the person has seen that it went.
    public func dismissWithdrawn(_ item: WithdrawnAgentQuestion) {
        withdrawn.removeAll { $0.id == item.id }
        guard !withdrawnDismissals.contains(where: { $0.id == item.id }) else { return }
        withdrawnDismissals.append(item)
        let token = tokenProvider?()
        guard Self.standaloneApiTransport != nil || token != nil else { return }
        Task { _ = await Self.sendWithdrawnDismissal(item, token: token ?? "") }
    }

    nonisolated private static func sendWithdrawnDismissal(_ item: WithdrawnAgentQuestion, token: String) async -> Bool {
        let body = try? JSONSerialization.data(withJSONObject: ["chatId": item.chatId, "questionId": item.questionId, "dismissed": true])
        if let transport = Self.standaloneApiTransport {
            guard let (status, _) = await transport("POST", "/v1/notifications/questions", ["Content-Type": "application/json"], body) else { return false }
            return status == 200
        }
        var request = URLRequest(url: AgentConfiguration.defaultBaseURL
            .appendingPathComponent("api/v1/notifications/questions"))
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15
        request.httpBody = body
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }

    /// Remove the notifications a withdrawn question left on the phone, matched by the chat and question ids every
    /// question push carries. The system's calls answer on its own queue.
    nonisolated private static func removeDeliveredNotifications(for items: [WithdrawnAgentQuestion]) {
        removeDeliveredNotifications(forItemIds: Set(items.map(\.id)))
    }

    nonisolated private static func removeDeliveredNotifications(forItemIds keys: Set<String>) {
        #if canImport(UserNotifications)
        // Only an app has notifications: the system's centre throws in a process that is not one (a test runner).
        guard Bundle.main.bundleURL.pathExtension == "app", !keys.isEmpty else { return }
        UNUserNotificationCenter.current().getDeliveredNotifications { notifications in
            let ids = notifications.compactMap { notification -> String? in
                let info = notification.request.content.userInfo
                guard let chatId = info["chatId"] as? String, let questionId = info["questionId"] as? String,
                      keys.contains(chatId + ":" + questionId) else { return nil }
                return notification.request.identifier
            }
            if !ids.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids) }
        }
        #endif
    }

    func replace(_ incoming: [PendingAgentQuestion], now: Double = Date().timeIntervalSince1970 * 1000) {
        var activity = mentionActivity
        for item in incoming where item.isMention && item.createdAt.isFinite && item.createdAt > 0 {
            let key = Self.canonical(item.chatId)
            activity[key] = max(activity[key] ?? 0, item.createdAt)
        }
        if activity.count > 300 {
            activity = Dictionary(uniqueKeysWithValues: activity.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) })
        }
        if activity != mentionActivity {
            mentionActivity = activity
            mentionActivityRevision &+= 1
            if let accountId {
                Self.persistDictionary(activity, forKey: "ripul.mentionActivity.\(accountId)", defaults: defaults)
            }
        }
        let hidden = Set(dismissed.map(\.id))
        let live = incoming.filter { !hidden.contains($0.id) && ($0.expiresAt == nil || $0.expiresAt! > now) }
            .sorted { $0.createdAt < $1.createdAt }
        var byChat: [String: PendingAgentQuestion] = [:]
        var mentionsByChat: [String: Set<String>] = [:]
        for item in live {
            let key = Self.canonical(item.chatId)
            if byChat[key] == nil { byChat[key] = item }
            if item.isMention { mentionsByChat[key, default: []].insert(item.questionId) }
        }
        firstByCanonicalChatId = byChat
        mentionIdsByCanonicalChatId = mentionsByChat
        if live != questions { questions = live }
    }

    private func cacheKey(_ account: String) -> String { "ripul.pendingQuestions.\(account)" }

    private static func persistEncodable<T: Encodable & Sendable>(
        _ snapshot: T,
        forKey key: String,
        defaults: UserDefaults
    ) {
        guard defaults === UserDefaults.standard else {
            if let encoded = try? JSONEncoder().encode(snapshot) {
                defaults.set(encoded, forKey: key)
            }
            return
        }
        nonisolated(unsafe) let defaults = defaults
        // Encode FIRST off-main, then commit to UserDefaults.standard ONLY once
        // scroll/slide rests so a new flick starting mid-encode cannot be hit by
        // UserDefaults.didChangeNotification.
        persistenceQueue.async {
            if let encoded = try? JSONEncoder().encode(snapshot) {
                ScrollDeferredDefaults.writeEncodedDataWhenIdle(
                    encoded,
                    forKey: key,
                    in: defaults,
                    deferKey: "pendingQuestions.\(key)"
                )
            }
        }
    }

    private static func persistDictionary(
        _ snapshot: [String: Double],
        forKey key: String,
        defaults: UserDefaults
    ) {
        guard defaults === UserDefaults.standard else {
            defaults.set(snapshot, forKey: key)
            return
        }
        nonisolated(unsafe) let defaults = defaults
        ChatSlideProbe.afterSlide("pendingQuestions.\(key)") {
            defaults.set(snapshot, forKey: key)
        }
    }
}
