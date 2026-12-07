import Foundation
import SwiftUI

/// A recently `@`-mentioned person or chat surfaced as a one-tap composer shortcut
/// when the composer has enough horizontal room.
@available(iOS 16.0, macOS 14.0, *)
public struct RipulRecentAtMention: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case person
        case chat
    }

    public let key: String
    public let kind: Kind
    public let name: String
    public let participantID: String?
    public let inviteEmail: String?
    public let token: String?
    public let chatID: String?
    public let sessionID: String?
    public let machineID: String?
    public let icon: String?

    public var id: String { key }

    public init(
        key: String,
        kind: Kind,
        name: String,
        participantID: String? = nil,
        inviteEmail: String? = nil,
        token: String? = nil,
        chatID: String? = nil,
        sessionID: String? = nil,
        machineID: String? = nil,
        icon: String? = nil
    ) {
        self.key = key
        self.kind = kind
        self.name = name
        self.participantID = participantID
        self.inviteEmail = inviteEmail
        self.token = token
        self.chatID = chatID
        self.sessionID = sessionID
        self.machineID = machineID
        self.icon = icon
    }

    public static func person(id: String, name: String, inviteEmail: String? = nil) -> RipulRecentAtMention {
        let trimmedEmail = inviteEmail?.trimmingCharacters(in: .whitespacesAndNewlines)
        return RipulRecentAtMention(
            key: "person:\(id)",
            kind: .person,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            participantID: id,
            inviteEmail: (trimmedEmail?.isEmpty == false) ? trimmedEmail : nil
        )
    }

    public static func chat(
        name: String,
        token: String,
        chatID: String? = nil,
        sessionID: String? = nil,
        machineID: String? = nil,
        icon: String? = nil
    ) -> RipulRecentAtMention {
        let decoded = (chatID == nil && sessionID == nil) ? decodeChatReference(from: token) : nil
        let resolvedChatID = nonEmpty(chatID) ?? decoded?.chatId
        let resolvedSessionID = nonEmpty(sessionID) ?? decoded?.sessionId
        let resolvedMachineID = nonEmpty(machineID) ?? decoded?.machineId
        let canonicalID = normalizedChatIdentifier(resolvedChatID ?? resolvedSessionID)
        let dedupKey: String
        if let canonicalID, !canonicalID.isEmpty {
            dedupKey = "chat:\(resolvedMachineID ?? "local"):\(canonicalID)"
        } else {
            dedupKey = "chat-token:\(token)"
        }
        return RipulRecentAtMention(
            key: dedupKey,
            kind: .chat,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            token: token,
            chatID: resolvedChatID,
            sessionID: resolvedSessionID,
            machineID: resolvedMachineID,
            icon: nonEmpty(icon)
        )
    }

    /// Employment conversations stay isolated from device-wide composer history/shortcuts.
    public static func isExcludedSession(_ sessionID: String?) -> Bool {
        sessionID?.hasPrefix("ecv_") == true
    }

    /// True when this shortcut refers to the chat currently open in the composer.
    public func matchesChat(_ currentSessionID: String?) -> Bool {
        guard kind == .chat, let current = Self.nonEmpty(currentSessionID) else { return false }
        let normalizedCurrent = Self.normalizedChatIdentifier(current) ?? current
        for candidate in [chatID, sessionID].compactMap(Self.nonEmpty) {
            if candidate == current { return true }
            if let normalizedCandidate = Self.normalizedChatIdentifier(candidate),
               normalizedCandidate == normalizedCurrent {
                return true
            }
        }
        return false
    }

    func preservingInviteEmail(from previous: RipulRecentAtMention?) -> RipulRecentAtMention {
        guard kind == .person, inviteEmail == nil, let previousEmail = previous?.inviteEmail else {
            return self
        }
        return RipulRecentAtMention(
            key: key,
            kind: kind,
            name: name,
            participantID: participantID,
            inviteEmail: previousEmail,
            token: token,
            chatID: chatID,
            sessionID: sessionID,
            machineID: machineID,
            icon: icon
        )
    }

    private static let chatsTokenRegex = try? NSRegularExpression(
        pattern: #"^\[context:\s*ripul\.chats/([A-Za-z0-9_-]+)"#
    )

    private static let jsonFieldRegexes: [String: NSRegularExpression] = {
        var map: [String: NSRegularExpression] = [:]
        for field in ["chatId", "sessionId", "machineId"] {
            if let re = try? NSRegularExpression(pattern: #""\#(field)"\s*:\s*"((?:\\.|[^"\\])*)""#) {
                map[field] = re
            }
        }
        return map
    }()

    nonisolated static func decodeChatReference(from token: String) -> (chatId: String?, sessionId: String?, machineId: String?)? {
        guard let regex = chatsTokenRegex else { return nil }
        let ns = token as NSString
        guard let match = regex.firstMatch(in: token, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        let rawRef = ns.substring(with: match.range(at: 1))
        var base64 = rawRef
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder != 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        let nsJSON = json as NSString
        let fullRange = NSRange(location: 0, length: nsJSON.length)
        func extract(_ field: String) -> String? {
            guard let re = jsonFieldRegexes[field],
                  let m = re.firstMatch(in: json, range: fullRange),
                  m.numberOfRanges > 1 else { return nil }
            let raw = nsJSON.substring(with: m.range(at: 1))
                .replacingOccurrences(of: #"\/"#, with: "/")
                .replacingOccurrences(of: #"\""#, with: "\"")
                .replacingOccurrences(of: #"\\"#, with: "\\")
            return nonEmpty(raw)
        }
        let cid = extract("chatId")
        let sid = extract("sessionId")
        let mid = extract("machineId")
        guard cid != nil || sid != nil || mid != nil else { return nil }
        return (cid, sid, mid)
    }

    /// Strips `cli_` or `<provider>:` prefixes so `cli_<uuid>`, `claude:<uuid>`, and `<uuid>` match.
    nonisolated static func normalizedChatIdentifier(_ value: String?) -> String? {
        guard var trimmed = nonEmpty(value) else { return nil }
        if trimmed.hasPrefix("cli_") {
            trimmed = String(trimmed.dropFirst(4))
        } else if let colon = trimmed.firstIndex(of: ":") {
            let prefix = trimmed[..<colon]
            let rest = trimmed[trimmed.index(after: colon)...]
            if !prefix.isEmpty, !rest.isEmpty,
               prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                trimmed = String(rest)
            }
        }
        return trimmed.isEmpty ? nil : trimmed
    }

    private nonisolated static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

// MARK: - Off-Main Persistence

@available(iOS 16.0, macOS 14.0, *)
public struct RipulChatScopedRecentAtEntry: Codable, Equatable, Sendable {
    public var sessionKey: String
    public var items: [RipulRecentAtMention]

    public init(sessionKey: String, items: [RipulRecentAtMention]) {
        self.sessionKey = sessionKey
        self.items = items
    }
}

@available(iOS 16.0, macOS 14.0, *)
private actor RecentAtMentionsPersistence {
    private let explicitURL: URL?

    init(fileURL: URL?) {
        self.explicitURL = fileURL
    }

    func load() async -> [RipulChatScopedRecentAtEntry] {
        let explicitURL = self.explicitURL
        return await Task.detached(priority: .utility) {
            let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Ripul/ComposerRecentAtMentions", isDirectory: true)
            let url = explicitURL ?? baseDir.appendingPathComponent("recent-by-chat.json")
            guard FileManager.default.fileExists(atPath: url.path),
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([RipulChatScopedRecentAtEntry].self, from: data) else {
                return []
            }
            return decoded
        }.value
    }

    nonisolated func save(_ entries: [RipulChatScopedRecentAtEntry], explicitURL: URL?) async {
        await Task.detached(priority: .utility) {
            let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Ripul/ComposerRecentAtMentions", isDirectory: true)
            let url = explicitURL ?? baseDir.appendingPathComponent("recent-by-chat.json")
            let directory = url.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(entries)
                try data.write(to: url, options: .atomic)
                if explicitURL == nil {
                    let legacyURL = baseDir.appendingPathComponent("recent.json")
                    try? FileManager.default.removeItem(at: legacyURL)
                }
            } catch {
                NSLog("[RecentAtMentions] Could not persist shortcuts: %@", error.localizedDescription)
            }
        }.value
    }

    func persist(_ entries: [RipulChatScopedRecentAtEntry]) async {
        await save(entries, explicitURL: explicitURL)
    }
}

// MARK: - Store

@available(iOS 16.0, macOS 14.0, *)
@MainActor
public final class RipulRecentAtMentionsStore: ObservableObject {
    public static let shared = RipulRecentAtMentionsStore()

    @Published public private(set) var entries: [RipulChatScopedRecentAtEntry] = []

    private let persistence: RecentAtMentionsPersistence?
    private let maxItemsPerSession: Int
    private let maxStoredSessions: Int
    private let debounceNanoseconds: UInt64
    private var saveTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?

    public init(
        fileURL: URL? = nil,
        persistToDisk: Bool = true,
        maxItemsPerSession: Int = 4,
        maxStoredSessions: Int = 64,
        debounceNanoseconds: UInt64 = 400_000_000
    ) {
        self.maxItemsPerSession = max(2, maxItemsPerSession)
        self.maxStoredSessions = max(1, maxStoredSessions)
        self.debounceNanoseconds = debounceNanoseconds
        if persistToDisk {
            let actor = RecentAtMentionsPersistence(fileURL: fileURL)
            self.persistence = actor
            self.loadTask = Task { [weak self] in
                let diskEntries = await actor.load()
                guard !Task.isCancelled, let self else { return }
                self.mergeLoadedEntries(diskEntries)
            }
        } else {
            self.persistence = nil
        }
    }

    /// Waits for initial off-main disk load to finish (useful in tests).
    public func waitUntilLoaded() async {
        await loadTask?.value
    }

    /// Flushes any pending debounced write immediately (useful in tests).
    public func flush() async {
        saveTask?.cancel()
        saveTask = nil
        guard let persistence else { return }
        await persistence.persist(entries)
    }

    public static func canonicalSessionKey(_ sessionID: String?) -> String? {
        guard !RipulRecentAtMention.isExcludedSession(sessionID) else { return nil }
        return RipulRecentAtMention.normalizedChatIdentifier(sessionID)
    }

    public func items(forSession sessionID: String?) -> [RipulRecentAtMention] {
        guard let sessionKey = Self.canonicalSessionKey(sessionID) else { return [] }
        return entries.first(where: { $0.sessionKey == sessionKey })?.items ?? []
    }

    public func record(_ item: RipulRecentAtMention, inSession sessionID: String?) {
        guard let sessionKey = Self.canonicalSessionKey(sessionID) else { return }
        guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if item.kind == .chat, item.matchesChat(sessionID) { return }

        let currentBucket = entries.first(where: { $0.sessionKey == sessionKey })?.items ?? []
        let existing = currentBucket.first { $0.key == item.key }
        let merged = item.preservingInviteEmail(from: existing)
        if entries.first?.sessionKey == sessionKey, currentBucket.first == merged { return }

        var nextBucket = currentBucket.filter { $0.key != merged.key }
        nextBucket.insert(merged, at: 0)
        if nextBucket.count > maxItemsPerSession {
            nextBucket = Array(nextBucket.prefix(maxItemsPerSession))
        }

        var nextEntries = entries.filter { $0.sessionKey != sessionKey }
        nextEntries.insert(RipulChatScopedRecentAtEntry(sessionKey: sessionKey, items: nextBucket), at: 0)
        if nextEntries.count > maxStoredSessions {
            nextEntries = Array(nextEntries.prefix(maxStoredSessions))
        }
        entries = nextEntries
        scheduleSave(nextEntries)
    }

    public func shortcuts(forSession currentSessionID: String?, limit: Int = 2) -> [RipulRecentAtMention] {
        guard limit > 0, let sessionKey = Self.canonicalSessionKey(currentSessionID),
              let bucket = entries.first(where: { $0.sessionKey == sessionKey })?.items else {
            return []
        }
        return Array(bucket.lazy.filter { !$0.matchesChat(currentSessionID) }.prefix(limit))
    }

    private func mergeLoadedEntries(_ diskEntries: [RipulChatScopedRecentAtEntry]) {
        guard !diskEntries.isEmpty else { return }
        if entries.isEmpty {
            entries = Array(diskEntries.prefix(maxStoredSessions).map {
                RipulChatScopedRecentAtEntry(
                    sessionKey: $0.sessionKey,
                    items: Array($0.items.prefix(maxItemsPerSession))
                )
            })
            return
        }
        var byKey: [String: [RipulRecentAtMention]] = [:]
        var order: [String] = []
        for entry in entries {
            order.append(entry.sessionKey)
            byKey[entry.sessionKey] = entry.items
        }
        for diskEntry in diskEntries {
            guard let key = Self.canonicalSessionKey(diskEntry.sessionKey) else { continue }
            if var existingBucket = byKey[key] {
                for diskItem in diskEntry.items where !existingBucket.contains(where: { $0.key == diskItem.key }) {
                    existingBucket.append(diskItem)
                    if existingBucket.count >= maxItemsPerSession { break }
                }
                byKey[key] = Array(existingBucket.prefix(maxItemsPerSession))
            } else if order.count < maxStoredSessions {
                order.append(key)
                byKey[key] = Array(diskEntry.items.prefix(maxItemsPerSession))
            }
        }
        entries = order.prefix(maxStoredSessions).compactMap { key in
            guard let bucket = byKey[key], !bucket.isEmpty else { return nil }
            return RipulChatScopedRecentAtEntry(sessionKey: key, items: bucket)
        }
    }

    private func scheduleSave(_ snapshot: [RipulChatScopedRecentAtEntry]) {
        guard let persistence else { return }
        saveTask?.cancel()
        let delay = debounceNanoseconds
        saveTask = Task {
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled else { return }
            await persistence.persist(snapshot)
        }
    }
}

// MARK: - Responsive Layouts & Shortcut Views

/// Caps a pill's unconstrained (ideal) width so `ViewThatFits(in: .horizontal)`
/// treats long chat titles as compact, truncatable pills instead of 350pt banners,
/// while letting short names (`@Alice`) keep their tight natural width.
@available(iOS 16.0, macOS 14.0, *)
struct CappedIdealWidthLayout: Layout {
    var maxIdealWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let natural = subview.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        let cappedIdeal = min(natural.width, maxIdealWidth)
        let targetWidth: CGFloat
        if let proposed = proposal.width {
            targetWidth = proposed.isInfinite ? cappedIdeal : min(cappedIdeal, max(0, proposed))
        } else {
            targetWidth = cappedIdeal
        }
        let fitted = subview.sizeThatFits(ProposedViewSize(width: targetWidth, height: proposal.height))
        return CGSize(width: targetWidth, height: fitted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

/// Acts as the flexible toolbar spacer in `twoRowBody` (`minWidth = 0`, `maxWidth = .infinity`)
/// while offering `max(0, width - minimumClearance)` to the leading `@` shortcut group so
/// 2, 1, or 0 shortcut pills mount in a single layout pass without `@State` resize loops.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerToolbarShortcutsSpacerLayout: Layout {
    var minimumClearance: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let subview = subviews.first
        guard let proposedWidth = proposal.width else {
            return .zero
        }
        if proposedWidth <= 0 {
            return .zero
        }
        if proposedWidth.isInfinite {
            let naturalHeight = subview?.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height)).height ?? 0
            return CGSize(width: .infinity, height: naturalHeight)
        }
        let budget = max(0, proposedWidth - minimumClearance)
        let childSize = subview?.sizeThatFits(ProposedViewSize(width: budget, height: proposal.height)) ?? .zero
        return CGSize(width: proposedWidth, height: childSize.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let budget = max(0, bounds.width - minimumClearance)
        let childProposal = ProposedViewSize(width: budget, height: bounds.height)
        subview.place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: childProposal
        )
    }
}

/// `ComposerSingleRowShortcutsLayout` with its spacing closing as the composer folds:
/// the fold is read here, so a frame of it redraws this and not the composer around it.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerFoldShortcuts<Content: View>: View {
    @Environment(\.composerCollapse) private var progress
    private let minimumLeadingWidth: CGFloat
    private let spacing: CGFloat
    private let content: Content
    init(minimumLeadingWidth: CGFloat, spacing: CGFloat, @ViewBuilder content: () -> Content) {
        self.minimumLeadingWidth = minimumLeadingWidth; self.spacing = spacing; self.content = content()
    }
    var body: some View {
        ComposerSingleRowShortcutsLayout(minimumLeadingWidth: minimumLeadingWidth, spacing: spacing * (1 - progress)) {
            content
        }
    }
}

/// Keeps `textInputView` permanently mounted as subview 0 in `singleRowBody` while
/// offering any horizontal room above `minimumLeadingWidth` to optional `@` shortcuts.
@available(iOS 16.0, macOS 14.0, *)
struct ComposerSingleRowShortcutsLayout: Layout {
    var minimumLeadingWidth: CGFloat
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 2 else {
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }
        guard let proposedWidth = proposal.width else {
            let leading = subviews[0].sizeThatFits(proposal)
            return leading
        }
        if proposedWidth <= 0 {
            let leading = subviews[0].sizeThatFits(ProposedViewSize(width: 0, height: proposal.height))
            return CGSize(width: 0, height: leading.height)
        }
        if proposedWidth.isInfinite {
            let leading = subviews[0].sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
            return CGSize(width: .infinity, height: leading.height)
        }
        let budget = max(0, proposedWidth - minimumLeadingWidth - spacing)
        let shortcutsSize = subviews[1].sizeThatFits(ProposedViewSize(width: budget, height: proposal.height))
        let shortcutsTake = shortcutsSize.width > 0 ? shortcutsSize.width + spacing : 0
        let editorWidth = max(0, proposedWidth - shortcutsTake)
        let editorSize = subviews[0].sizeThatFits(ProposedViewSize(width: editorWidth, height: proposal.height))
        return CGSize(width: proposedWidth, height: max(editorSize.height, shortcutsSize.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        if subviews.count < 2 {
            subviews[0].place(
                at: CGPoint(x: bounds.minX, y: bounds.midY),
                anchor: .leading,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
            return
        }
        let budget = max(0, bounds.width - minimumLeadingWidth - spacing)
        let shortcutsProposal = ProposedViewSize(width: budget, height: bounds.height)
        let shortcutsSize = subviews[1].sizeThatFits(shortcutsProposal)
        let shortcutsTake = shortcutsSize.width > 0 ? shortcutsSize.width + spacing : 0
        let editorWidth = max(0, bounds.width - shortcutsTake)

        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.midY),
            anchor: .leading,
            proposal: ProposedViewSize(width: editorWidth, height: bounds.height)
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + editorWidth + (shortcutsSize.width > 0 ? spacing : 0), y: bounds.midY),
            anchor: .leading,
            proposal: shortcutsProposal
        )
    }
}

@available(iOS 16.0, macOS 14.0, *)
@MainActor
final class ComposerRecentAtProbe {
    struct Entry {
        let identifier: String
        let name: String
        var size: CGSize
        let trigger: () -> Void
    }

    private(set) var mounted: [String: Entry] = [:]
    var submitAction: (() -> Void)?

    var visibleIdentifiers: [String] {
        mounted.values
            .filter { $0.size.width > 1 && $0.size.height > 1 }
            .map(\.identifier)
            .sorted()
    }

    func update(identifier: String, name: String, size: CGSize, trigger: @escaping () -> Void) {
        mounted[identifier] = Entry(identifier: identifier, name: name, size: size, trigger: trigger)
    }

    func remove(identifier: String) {
        mounted.removeValue(forKey: identifier)
    }

    @discardableResult
    func tap(_ identifier: String) -> Bool {
        guard let entry = mounted[identifier] else { return false }
        entry.trigger()
        return true
    }
}

@available(iOS 16.0, macOS 14.0, *)
private struct ComposerRecentAtProbeKey: EnvironmentKey {
    static let defaultValue: ComposerRecentAtProbe? = nil
}

@available(iOS 16.0, macOS 14.0, *)
extension EnvironmentValues {
    var composerRecentAtProbe: ComposerRecentAtProbe? {
        get { self[ComposerRecentAtProbeKey.self] }
        set { self[ComposerRecentAtProbeKey.self] = newValue }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct ComposerRecentAtPill: View {
    @Environment(\.composerRecentAtProbe) private var probe
    let item: RipulRecentAtMention
    let index: Int
    let height: CGFloat
    let glassStyle: String
    let onSelect: (RipulRecentAtMention) -> Void

    private var symbolName: String {
        switch item.kind {
        case .person:
            return "person.fill"
        case .chat:
            return item.icon ?? "bubble.left.and.bubble.right"
        }
    }

    private var identifier: String {
        "NativeChatInput.recentAt.\(index)"
    }

    var body: some View {
        CappedIdealWidthLayout(maxIdealWidth: 148) {
            let button = Button {
                onSelect(item)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: symbolName)
                        .font(.ripulIcon(size: 11, weight: .semibold))
                        .foregroundStyle(.ripul(.textSecondary))
                    Text("@\(item.name)")
                        .font(.ripul(size: 13, weight: .medium))
                        .foregroundStyle(.ripul(.text))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 10)
                .frame(height: height)
                .modifier(GlassPillModifier(glassStyle: glassStyle))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Mention \(item.name)")
            .accessibilityIdentifier(identifier)
            .help("Mention @\(item.name)")

            if let probe {
                button
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                        probe.update(identifier: identifier, name: item.name, size: newSize) {
                            onSelect(item)
                        }
                    }
                    .onDisappear {
                        probe.remove(identifier: identifier)
                    }
            } else {
                button
            }
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct ComposerRecentAtFittingPills: View {
    let shortcuts: [RipulRecentAtMention]
    let height: CGFloat
    let glassStyle: String
    let onSelect: (RipulRecentAtMention) -> Void

    var body: some View {
        if shortcuts.isEmpty {
            Color.clear
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        } else if shortcuts.count >= 2 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    ComposerRecentAtPill(item: shortcuts[0], index: 0, height: height, glassStyle: glassStyle, onSelect: onSelect)
                    ComposerRecentAtPill(item: shortcuts[1], index: 1, height: height, glassStyle: glassStyle, onSelect: onSelect)
                }
                ComposerRecentAtPill(item: shortcuts[0], index: 0, height: height, glassStyle: glassStyle, onSelect: onSelect)
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                ComposerRecentAtPill(item: shortcuts[0], index: 0, height: height, glassStyle: glassStyle, onSelect: onSelect)
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct ComposerRecentAtToolbarSpacer: View {
    let shortcuts: [RipulRecentAtMention]
    let minimumClearance: CGFloat
    let height: CGFloat
    let glassStyle: String
    let onSelect: (RipulRecentAtMention) -> Void

    var body: some View {
        if shortcuts.isEmpty {
            Spacer()
        } else {
            ComposerToolbarShortcutsSpacerLayout(minimumClearance: minimumClearance) {
                ComposerRecentAtFittingPills(
                    shortcuts: shortcuts,
                    height: height,
                    glassStyle: glassStyle,
                    onSelect: onSelect
                )
            }
        }
    }
}
