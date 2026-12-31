import Foundation
import CryptoKit

// MARK: - UnifiedSession

/// A single session entry merging the JSONL scanner (ground truth) with any
/// matching Ripul web-app tab (decoration / fast-focus path).
public struct UnifiedSession: Identifiable, Codable {
    public let id: String
    public let title: String
    /// Last time any message was written in any app — the canonical sort key.
    public let lastUsed: Date
    /// Whether `lastUsed` came from a source that actually knows when the
    /// conversation last moved (the host's JSONL scan), as opposed to a
    /// stand-in like a local tab's creation time.
    ///
    /// Without this the merge had no way to tell a real activity timestamp from
    /// "when you opened the tab", so it kept whichever was NEWER — and a chat
    /// opened minutes ago always beat its own true last-activity of weeks back.
    /// Excluded-by-default on decode: rows cached before this existed carry an
    /// unknown provenance, so the first authoritative scan replaces them.
    public let hasKnownActivity: Bool
    public let gitBranch: String?
    public let messageCount: Int?
    public let projectName: String?
    /// Absolute working directory of the session, when known — used to re-root
    /// the Folders panel to the selected project.
    public let projectPath: String?
    public let provider: String?
    public let providerLabel: String?
    /// Model of the most recent assistant message in the session JSONL
    /// (e.g. "claude-opus-4-6"), resolved by the host scanner. Session rows
    /// key both the leading icon (via `ModelIdentity`) and the detail-row
    /// text off this — the row identifies the model in use, not the harness.
    public let model: String?
    /// The machine this session lives on (for openRemoteSession routing).
    public let machineName: String?
    /// Stable machine identifier — survives display-name renames and is the only
    /// safe key for routing archive / delete / open requests to the owning host.
    public let machineId: String?
    /// All keys this session can be matched by (id, sourceChatId, hostChatId, etc.).
    /// Persisted so that rematchLocalSessions() can find matches from cache.
    public let matchKeys: [String]
    /// Non-nil when this session is already open as a Ripul web-app tab.
    /// Excluded from Codable — re-matched on each rebuild.
    public let ripulSession: ChatSession?
    /// Persisted snapshot of whether this session was open in Ripul at cache time.
    /// Allows green dots to show immediately from cache before the web view loads.
    public let cachedIsOpen: Bool
    /// User-authored labels, shown as lozenges after the repo/branch on the
    /// subtitle line. Injected at build time from the bulk `getSessionTags()` map.
    public let tags: [String]
    /// Canonical key for reading/writing this session's metadata blob (tags,
    /// notes, …) — the bare sourceChatId. Used when the user edits tags.
    public let metadataKey: String
    /// True when `title` came from the host's JSONL scan rather than from a
    /// local tab. Provenance, not decoration: `rematchLocalSessions` consults
    /// it to decide whether a local name may overwrite this one.
    ///
    /// Two writers set `title` — `build` (here) and `rematchLocalSessions` —
    /// and neither used to know which answer was better, so a row whose two
    /// sources disagreed flipped between them on every tick. Field case: a
    /// session showing `Peter_Maude_(iPhone)` from the scan and its own raw
    /// `cli_<uuid>` from the local tab, alternating.
    public let titleFromScan: Bool
    /// Nil for an automatic title; zero is a legacy, unversioned manual name.
    public let titleRenamedAt: Double?
    /// The agent that started this chat with spawn_agent, when one did. The
    /// list shows such a chat under the chat that started it, so its title
    /// does not have to say where it came from.
    public let startedBy: SessionStartedBy?
    /// Whether the chat's own Mac said it was mid-turn when its list was last
    /// read. It is all a device knows of a chat it has not opened: the live
    /// phase in `SessionListStore` only reaches chats open here as a tab. Not
    /// kept in the cache, where it would be a claim about a turn long over.
    public let runningOnHost: Bool
    /// Active simulator/emulator lease currently held by this chat on its host Mac.
    /// Live state only — omitted from persisted cache so stale icons never appear on cold start.
    public let activeSimulator: SessionActiveSimulator?

    public var isOpenInRipul: Bool { ripulSession != nil || cachedIsOpen }

    /// Strip the `cli_` prefix so local (`cli_<uuid>`) and remote (`<uuid>`)
    /// forms of the same session resolve to one canonical key.
    public static func canonicalKey(_ key: String) -> String {
        key.hasPrefix("cli_") ? String(key.dropFirst(4)) : key
    }

    private static let knownCliProviderPrefixes = [
        "claude-cli:",
        "codex-shared-cli:",
        "codex-cli:",
        "codex:",
        "antigravity-cli:",
        "shell-cli:",
    ]

    /// Strip a leading CLI provider prefix (`claude-cli:`, `codex-shared-cli:`,
    /// `antigravity-cli:`, …) if present.
    public static func stripProviderPrefix(_ raw: String) -> String {
        let lower = raw.lowercased()
        for prefix in knownCliProviderPrefixes where lower.hasPrefix(prefix) {
            return String(raw.dropFirst(prefix.count))
        }
        return raw
    }

    /// Canonical chat identity ignoring CLI provider prefixes and `cli_`,
    /// so an in-place cross-provider move maps both old and new provider rows
    /// to one identity.
    public static func canonicalChatIdentity(for raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let noProvider = stripProviderPrefix(trimmed)
        let noCli = canonicalKey(noProvider)
        return cliUuid(for: noCli)
    }

    /// Canonical chat identity for a `RemoteSessionInfo`, preferring the
    /// underlying chat/session ID over the provider-prefixed row ID.
    public static func canonicalChatIdentity(for remote: RemoteSessionInfo) -> String {
        if let host = remote.hostChatId, !host.isEmpty {
            return canonicalChatIdentity(for: host)
        }
        if !remote.sourceChatId.isEmpty {
            return canonicalChatIdentity(for: remote.sourceChatId)
        }
        return canonicalChatIdentity(for: remote.id)
    }

    /// Canonical chat identity for this unified row, ignoring CLI provider prefix.
    public var canonicalChatIdentity: String {
        if let host = ripulSession?.hostChatId, !host.isEmpty {
            return UnifiedSession.canonicalChatIdentity(for: host)
        }
        if let source = ripulSession?.sourceChatId, !source.isEmpty {
            return UnifiedSession.canonicalChatIdentity(for: source)
        }
        if !metadataKey.isEmpty {
            return UnifiedSession.canonicalChatIdentity(for: metadataKey)
        }
        return UnifiedSession.canonicalChatIdentity(for: id)
    }

    /// The CLI session uuid a chat id resolves to — the uuid its JSONL is named
    /// by, and the ONLY identifier that is 1:1 with a conversation.
    ///
    /// `canonicalKey` above equates `cli_<uuid>` with a bare `<uuid>`, but a
    /// conversation started on the host carries a THIRD form: `chat_<ts>_<n>`,
    /// related to its uuid by SHA-256 and by nothing a string comparison can
    /// see. Matching on strings alone therefore treats one conversation as two
    /// — the host reports it under whichever identity its tab happens to hold,
    /// the other identity arrives as a local tab, and the list shows both.
    ///
    /// MUST match `sessionIdToCliUuid` (cliSessionUuid.ts) and
    /// `ClaudeCliServer.sessionToUuid` — all three name the same file.
    ///
    /// Remembered per id: every row's `mergeKeys` asks for it on each key, and the
    /// open chat's row was found by asking again for every row in the list, a
    /// SHA-256 and some forty formatted strings a key, on the main thread
    /// (204-207 ms in `applyActiveRow`, Peter's Duo, 16 November 2026).
    public static func cliUuid(for sessionId: String) -> String {
        if let known = CliUuidMemo.shared.value(for: sessionId) { return known }
        let uuid = computeCliUuid(for: sessionId)
        CliUuidMemo.shared.remember(uuid, for: sessionId)
        return uuid
    }

    static func computeCliUuid(for sessionId: String) -> String {
        let candidate = canonicalKey(sessionId)
        if isUuidShaped(candidate) { return candidate.lowercased() }

        // Non-uuid id (e.g. chat_<ts>) — hash the ORIGINAL id, prefix included.
        let digits = Array("0123456789abcdef")
        var hex: [Character] = []
        hex.reserveCapacity(64)
        for byte in SHA256.hash(data: Data(sessionId.utf8)) {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0x0f)])
        }
        let p1 = String(hex[0..<8])
        let p2 = String(hex[8..<12])
        let p3 = "4" + String(hex[13..<16])
        let variantNibble = UInt8(String(hex[16]), radix: 16) ?? 0
        let variant = (variantNibble & 0x3) | 0x8
        let p4 = String(variant, radix: 16) + String(hex[17..<20])
        let p5 = String(hex[20..<32])
        return "\(p1)-\(p2)-\(p3)-\(p4)-\(p5)"
    }

    private static func isUuidShaped(_ s: String) -> Bool {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 5,
              parts[0].count == 8, parts[1].count == 4, parts[2].count == 4,
              parts[3].count == 4, parts[4].count == 12 else { return false }
        return s.allSatisfy { $0 == "-" || $0.isHexDigit }
    }

    // MARK: - Codable (exclude ripulSession)

    enum CodingKeys: String, CodingKey {
        case id, title, lastUsed, gitBranch, messageCount, projectName, projectPath
        case provider, providerLabel, model, machineName, machineId, matchKeys, cachedIsOpen
        case tags, metadataKey, hasKnownActivity, titleFromScan, titleRenamedAt, startedBy
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        lastUsed = try c.decode(Date.self, forKey: .lastUsed)
        gitBranch = try c.decodeIfPresent(String.self, forKey: .gitBranch)
        messageCount = try c.decodeIfPresent(Int.self, forKey: .messageCount)
        projectName = try c.decodeIfPresent(String.self, forKey: .projectName)
        projectPath = try c.decodeIfPresent(String.self, forKey: .projectPath)
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        providerLabel = try c.decodeIfPresent(String.self, forKey: .providerLabel)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        machineName = try c.decodeIfPresent(String.self, forKey: .machineName)
        machineId = try c.decodeIfPresent(String.self, forKey: .machineId)
        matchKeys = try c.decodeIfPresent([String].self, forKey: .matchKeys) ?? []
        cachedIsOpen = try c.decodeIfPresent(Bool.self, forKey: .cachedIsOpen) ?? false
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        metadataKey = try c.decodeIfPresent(String.self, forKey: .metadataKey) ?? id
        hasKnownActivity = try c.decodeIfPresent(Bool.self, forKey: .hasKnownActivity) ?? false
        // Same reasoning as hasKnownActivity: a row cached before this existed
        // has unknown title provenance, so assume the weaker one and let the
        // first real scan claim it.
        titleRenamedAt = try c.decodeIfPresent(Double.self, forKey: .titleRenamedAt)
        titleFromScan = try c.decodeIfPresent(Bool.self, forKey: .titleFromScan) ?? false
        startedBy = try c.decodeIfPresent(SessionStartedBy.self, forKey: .startedBy)
        runningOnHost = false
        activeSimulator = nil
        ripulSession = nil
    }

    /// - Parameter cachedIsOpen: Overrides the open flag, which otherwise
    ///   follows `ripulSession`. Only the merge path passes this — it carries a
    ///   cached "was open" across a rebuild that ran before the local tab list
    ///   was available, so the green dot doesn't blink off at launch.
    public init(
        id: String, title: String, lastUsed: Date, hasKnownActivity: Bool = true,
        gitBranch: String?,
        messageCount: Int?, projectName: String?, projectPath: String? = nil,
        provider: String?,
        providerLabel: String?, model: String? = nil, machineName: String?, machineId: String? = nil,
        matchKeys: [String] = [], tags: [String] = [], metadataKey: String? = nil,
        cachedIsOpen: Bool? = nil,
        titleFromScan: Bool = false, titleRenamedAt: Double? = nil,
        startedBy: SessionStartedBy? = nil,
        runningOnHost: Bool = false,
        activeSimulator: SessionActiveSimulator? = nil,
        ripulSession: ChatSession?
    ) {
        self.titleFromScan = titleFromScan
        self.titleRenamedAt = titleRenamedAt
        self.startedBy = startedBy
        self.runningOnHost = runningOnHost
        self.activeSimulator = activeSimulator
        self.id = id; self.title = title; self.lastUsed = lastUsed
        self.hasKnownActivity = hasKnownActivity
        self.gitBranch = gitBranch; self.messageCount = messageCount
        self.projectName = projectName; self.projectPath = projectPath
        self.provider = provider
        self.providerLabel = providerLabel; self.model = model; self.machineName = machineName
        self.machineId = machineId
        self.matchKeys = matchKeys; self.ripulSession = ripulSession
        self.cachedIsOpen = cachedIsOpen ?? (ripulSession != nil)
        self.tags = tags
        self.metadataKey = metadataKey ?? id
    }

    // MARK: - Merge

    /// Every key this row can be recognised by when merging it against the
    /// previously-displayed list: its own id, its match keys, and the canonical
    /// CLI uuid each of those resolves to. The uuid forms matter because the
    /// SAME conversation is emitted under different ids depending on which
    /// source won the rebuild (`chat_<ts>` as an orphan local, the host's id
    /// once a remote row covers it) — string keys alone can't equate those.
    public var mergeKeys: [String] {
        let base = [id] + matchKeys
        return base + base.map { UnifiedSession.cliUuid(for: $0) }
    }

    /// The id the page wakes this chat's server object by (`AgentBridge.prewarmSessions`):
    /// its tab when open here, else its host chat id. Nil when unknown, so nothing is
    /// woken by a guess.
    public var wakeChatId: String? {
        if let ripulSession { return ripulSession.id }
        if id.hasPrefix("cli_") { return id }
        if let key = matchKeys.first(where: { $0.hasPrefix("cli_") }) { return key }
        if id.hasPrefix("claude-cli:") { return "cli_" + id.dropFirst("claude-cli:".count) }
        return nil
    }

    /// Every id this row's read state may be stored under. CLI sessions are
    /// keyed inconsistently (`cli_<uuid>` live, bare uuid from the scanner),
    /// so reading and writing unread state must both consult all of them.
    public var readStateKeys: [String] {
        var keys: [String] = []
        keys.reserveCapacity(3 + matchKeys.count)
        keys.append(id)
        if let ripulSession {
            keys.append(ripulSession.sourceChatId)
            keys.append(ripulSession.id)
        }
        keys.append(contentsOf: matchKeys)
        return keys
    }

    /// Visits every alias in `readStateKeys` without allocating an array.
    @inline(__always)
    func forEachReadStateKey(_ body: (String) -> Void) {
        body(id)
        if let ripulSession {
            body(ripulSession.sourceChatId)
            body(ripulSession.id)
        }
        for key in matchKeys {
            body(key)
        }
    }

    /// True if any alias in `readStateKeys` satisfies `predicate`, without allocating.
    @inline(__always)
    func containsReadStateKey(where predicate: (String) -> Bool) -> Bool {
        if predicate(id) { return true }
        if let ripulSession {
            if predicate(ripulSession.sourceChatId) || predicate(ripulSession.id) { return true }
        }
        return matchKeys.contains(where: predicate)
    }

    /// Every id the chat is known by, for what the server names by the
    /// owner's chat id: an invited member's tab knows it only as `hostChatId`.
    /// Not used for read state, which is kept per row.
    public var attentionKeys: [String] {
        var keys: [String] = []
        keys.reserveCapacity(4 + matchKeys.count)
        keys.append(id)
        if let ripulSession {
            keys.append(ripulSession.sourceChatId)
            keys.append(ripulSession.id)
        }
        keys.append(contentsOf: matchKeys)
        if let hostChatId = ripulSession?.hostChatId {
            keys.append(hostChatId)
        }
        return keys
    }

    /// Copy of this row with a different (or no) matched Ripul tab, and
    /// optionally a refreshed title.
    ///
    /// Exists so the rematch path cannot silently drop fields: it used to
    /// re-run the memberwise init and omit `model`, `projectPath`, `tags` and
    /// `metadataKey`, all of which default to nil/empty — which is what made
    /// the row's leading icon fall back to the harness glyph mid-launch.
    public func withRipulSession(_ match: ChatSession?, title newTitle: String? = nil) -> UnifiedSession {
        UnifiedSession(
            id: id, title: newTitle ?? title, lastUsed: lastUsed,
            hasKnownActivity: hasKnownActivity, gitBranch: gitBranch,
            messageCount: messageCount, projectName: projectName, projectPath: projectPath,
            provider: provider, providerLabel: providerLabel, model: model,
            machineName: machineName, machineId: machineId,
            matchKeys: matchKeys, tags: tags, metadataKey: metadataKey,
            titleFromScan: titleFromScan,
            titleRenamedAt: newTitle == nil ? titleRenamedAt : Self.manualTitleVersion(match),
            startedBy: startedBy,
            runningOnHost: runningOnHost,
            activeSimulator: activeSimulator,
            ripulSession: match
        )
    }

    static func manualTitleVersion(_ session: ChatSession?) -> Double? {
        guard let session, ["cli", "user"].contains(session.displayNameSource ?? "") else { return nil }
        return session.displayNameRenamedAt ?? 0
    }

    func acceptsLocalTitle(_ session: ChatSession?) -> Bool {
        guard let session else { return false }
        guard let version = Self.manualTitleVersion(session) else { return !titleFromScan && titleRenamedAt == nil }
        // Unversioned (`displayNameRenamedAt == nil || 0`) local `cliDisplayName`
        // slots were populated by legacy `openRemoteSession` calls (including
        // machine-name fallbacks like "Studio"). Real user renames always stamp
        // `version > 0`, and JSONL custom titles already arrive on the scan row —
        // so an unversioned local tab must never overwrite a host scan's title.
        if titleFromScan && version <= 0 { return false }
        guard let current = titleRenamedAt else { return true }
        return version > current || (version == current && session.displayName >= title)
    }

    /// True when this row represents the given local tab — the same identity
    /// test `build` uses, so a caller holding only a `ChatSession` (the chat
    /// screen holds the active tab, not a row) can find its row.
    public func represents(_ chat: ChatSession) -> Bool {
        if ripulSession?.id == chat.id { return true }
        return !Set(mergeKeys).isDisjoint(with: Self.representedKeys(of: chat))
    }

    /// The names a row may know `chat` by: any of them among a row's `mergeKeys`
    /// makes it the chat's row.
    static func representedKeys(of chat: ChatSession) -> Set<String> {
        var keys: Set<String> = [chat.id, chat.sourceChatId]
        if chat.sourceChatId.hasPrefix("cli_") {
            keys.insert(String(chat.sourceChatId.dropFirst(4)))
        }
        if let host = chat.hostChatId {
            keys.insert(host)
            if host.hasPrefix("cli_") { keys.insert(String(host.dropFirst(4))) }
        }
        keys.insert(UnifiedSession.cliUuid(for: chat.hostChatId ?? chat.sourceChatId))
        return keys
    }

    /// True when this row's matched tab holds provider or model facts the row
    /// should adopt. An orphan-local row has no scan behind it, so any tab
    /// change applies; a scanned row only fills in fields the host omitted
    /// (nil) and never lets the tab overrule a non-nil host value.
    public func tabFactsDiffer(from tab: ChatSession) -> Bool {
        if !titleFromScan && machineId == nil {
            if let p = tab.provider, p != provider { return true }
            if let l = tab.providerLabel, l != providerLabel { return true }
            if let m = tab.model, m != model { return true }
            return false
        }
        if provider == nil, tab.provider != nil { return true }
        if providerLabel == nil, tab.providerLabel != nil { return true }
        if model == nil, tab.model != nil { return true }
        return false
    }

    /// Copy of this row taking provider, provider label and model from its tab
    /// where appropriate. For orphan-local rows the tab wins when non-nil; for
    /// scanned rows the tab only fills in nil fields.
    public func adoptingTabFacts(_ tab: ChatSession) -> UnifiedSession {
        let isOrphan = !titleFromScan && machineId == nil
        return UnifiedSession(
            id: id, title: title, lastUsed: lastUsed,
            hasKnownActivity: hasKnownActivity, gitBranch: gitBranch,
            messageCount: messageCount, projectName: projectName, projectPath: projectPath,
            provider: isOrphan ? (tab.provider ?? provider) : (provider ?? tab.provider),
            providerLabel: isOrphan ? (tab.providerLabel ?? providerLabel) : (providerLabel ?? tab.providerLabel),
            model: isOrphan ? (tab.model ?? model) : (model ?? tab.model),
            machineName: machineName, machineId: machineId,
            matchKeys: matchKeys, tags: tags, metadataKey: metadataKey,
            cachedIsOpen: cachedIsOpen,
            titleFromScan: titleFromScan, titleRenamedAt: titleRenamedAt,
            startedBy: startedBy,
            runningOnHost: runningOnHost,
            activeSimulator: activeSimulator,
            ripulSession: ripulSession
        )
    }

    /// Copy of this row reporting a different model.
    public func withModel(_ newModel: String?) -> UnifiedSession {
        UnifiedSession(
            id: id, title: title, lastUsed: lastUsed,
            hasKnownActivity: hasKnownActivity, gitBranch: gitBranch,
            messageCount: messageCount, projectName: projectName, projectPath: projectPath,
            provider: provider, providerLabel: providerLabel, model: newModel,
            machineName: machineName, machineId: machineId,
            matchKeys: matchKeys, tags: tags, metadataKey: metadataKey,
            cachedIsOpen: cachedIsOpen,
            titleFromScan: titleFromScan, titleRenamedAt: titleRenamedAt,
            startedBy: startedBy,
            runningOnHost: runningOnHost,
            activeSimulator: activeSimulator,
            ripulSession: ripulSession
        )
    }

    /// Copy of this row with the project name and path filled in from a source
    /// the builder didn't have (the host's own working directory).
    public func withProject(name: String?, path: String?) -> UnifiedSession {
        UnifiedSession(
            id: id, title: title, lastUsed: lastUsed,
            hasKnownActivity: hasKnownActivity, gitBranch: gitBranch,
            messageCount: messageCount, projectName: name ?? projectName,
            projectPath: path ?? projectPath,
            provider: provider, providerLabel: providerLabel, model: model,
            machineName: machineName, machineId: machineId,
            matchKeys: matchKeys, tags: tags, metadataKey: metadataKey,
            cachedIsOpen: cachedIsOpen,
            titleFromScan: titleFromScan, titleRenamedAt: titleRenamedAt,
            startedBy: startedBy,
            runningOnHost: runningOnHost,
            activeSimulator: activeSimulator,
            ripulSession: ripulSession
        )
    }

    /// Fill in the fields this row has no opinion about from the row that was
    /// on screen before it.
    ///
    /// Absence of evidence is not evidence of absence: a source that doesn't
    /// know a session's model (a local tab, a scan that hasn't landed) reports
    /// nil, and publishing that nil is what makes descriptive fields flicker
    /// between renders. Nil means "no opinion" and loses to any previously
    /// known value; a non-nil value always wins, so real changes still land.
    ///
    /// `lastUsed` follows provenance, not recency. It used to take the max, to
    /// stop a noisy file mtime from re-sorting the list under the user's
    /// finger. But max() cannot distinguish noise from a correction: once any
    /// wrong-but-recent value landed on a row — a bumped mtime, or a local
    /// tab's creation time standing in for activity — no accurate older value
    /// could ever replace it, and the ratchet was persisted to the cache, so
    /// the row stayed wrong across relaunches. A three-week-old conversation
    /// read as "50 minutes ago" indefinitely.
    ///
    /// So: a source that KNOWS the activity wins outright, even moving the row
    /// backwards. A source that is only guessing loses to a previously-known
    /// value, and two guesses fall back to the old max() behaviour.
    ///
    /// - Parameters:
    ///   - keepTagsWhenEmpty: Pass true when the tag map itself failed to load
    ///     (no data for ANY session), so empty tags read as "not fetched"
    ///     rather than "user removed them".
    ///   - keepOpenFlagWhenUnmatched: Pass true while the local tab list is
    ///     still loading — until then an unmatched row means "don't know yet",
    ///     not "closed".
    public func coalescing(
        over previous: UnifiedSession?,
        keepTagsWhenEmpty: Bool = false,
        keepOpenFlagWhenUnmatched: Bool = false
    ) -> UnifiedSession {
        guard let previous else { return self }
        let keepOpen = keepOpenFlagWhenUnmatched && ripulSession == nil && previous.isOpenInRipul
        let mergedLastUsed: Date = {
            if hasKnownActivity { return lastUsed }
            if previous.hasKnownActivity { return previous.lastUsed }
            return max(lastUsed, previous.lastUsed)
        }()
        return UnifiedSession(
            id: id,
            title: title,
            lastUsed: mergedLastUsed,
            hasKnownActivity: hasKnownActivity || previous.hasKnownActivity,
            gitBranch: gitBranch ?? previous.gitBranch,
            messageCount: messageCount ?? previous.messageCount,
            projectName: projectName ?? previous.projectName,
            projectPath: projectPath ?? previous.projectPath,
            provider: provider ?? previous.provider,
            providerLabel: providerLabel ?? previous.providerLabel,
            model: model ?? previous.model,
            machineName: machineName ?? previous.machineName,
            machineId: machineId ?? previous.machineId,
            matchKeys: matchKeys.isEmpty ? previous.matchKeys : matchKeys,
            tags: (tags.isEmpty && keepTagsWhenEmpty) ? previous.tags : tags,
            metadataKey: metadataKey,
            cachedIsOpen: keepOpen ? true : cachedIsOpen,
            // The title is this build's, so where it came from is too. Left to
            // the defaults, every rescan that changed a row filed its title as
            // a tab's, and the open tab's stale automatic name took the row
            // on its next update (ChatTitleLiveUpdateTests).
            titleFromScan: titleFromScan, titleRenamedAt: titleRenamedAt,
            // Who started a chat never changes; a scan that could not say keeps what was known.
            startedBy: startedBy ?? previous.startedBy,
            runningOnHost: runningOnHost,
            activeSimulator: activeSimulator,
            ripulSession: ripulSession
        )
    }

    // MARK: - Cache

    /// v2: entries written before `hasKnownActivity` existed can hold a
    /// lastUsed the old max() ratchet locked in — a bumped file mtime or a tab's
    /// creation time that no correct value could displace. Reading them back
    /// would reseed exactly the wrong dates this key was bumped to clear, so
    /// the old cache is abandoned rather than migrated.
    private static let cacheKey = "ripulUnifiedSessionsCacheV2"

    public static func loadCached(cache: RipulSessionCache) -> [UnifiedSession] {
        guard let data = cache.data(forKey: cacheKey),
              let decoded = try? JSONDecoder().decode([UnifiedSession].self, from: data) else { return [] }
        return deduplicatingById(decoded)
    }

    private static let cacheEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()
    private static let lastWrittenLock = NSLock()
    nonisolated(unsafe) private static var lastWrittenByCache: [ObjectIdentifier: Data] = [:]
    nonisolated(unsafe) private static var purgeGenerationByCache: [ObjectIdentifier: Int] = [:]

    public static func saveToCache(_ sessions: [UnifiedSession], cache: RipulSessionCache) {
        guard let data = try? cacheEncoder.encode(deduplicatingById(sessions)) else { return }
        let id = ObjectIdentifier(cache)
        let (unchanged, gen) = lastWrittenLock.withLock { () -> (Bool, Int) in
            let currentGen = purgeGenerationByCache[id] ?? 0
            if lastWrittenByCache[id] == data { return (true, currentGen) }
            lastWrittenByCache[id] = data
            return (false, currentGen)
        }
        guard !unchanged else { return }
        ScrollDeferredDefaults.writeEncodedDataWhenIdle(
            data,
            forKey: cacheKey,
            in: cache,
            deferKey: "unifiedSessions.saveCache",
            shouldCommit: {
                lastWrittenLock.withLock { (purgeGenerationByCache[id] ?? 0) == gen }
            }
        )
    }

    public static func clearCache(cache: RipulSessionCache) {
        let id = ObjectIdentifier(cache)
        lastWrittenLock.withLock {
            _ = lastWrittenByCache.removeValue(forKey: id)
            purgeGenerationByCache[id, default: 0] &+= 1
        }
        cache.removeObject(forKey: cacheKey)
    }

    /// Collapse duplicate row IDs and cross-provider twins (same machine +
    /// canonical chat identity after an in-place provider move) so SwiftUI
    /// lists and ID-keyed dictionaries never show two entries for one chat.
    public static func deduplicatingById(_ sessions: [UnifiedSession]) -> [UnifiedSession] {
        func normalizedCliProvider(_ raw: String?) -> String? {
            guard let raw = raw?.lowercased(), !raw.isEmpty else { return nil }
            if raw == "claude-cli" || raw == "claude" { return "claude-cli" }
            if raw == "codex-shared-cli" || raw == "codex-cli" || raw == "codex" { return "codex-shared-cli" }
            if raw == "antigravity-cli" || raw == "antigravity" { return "antigravity-cli" }
            return nil
        }
        func rank(_ s: UnifiedSession) -> (Int, Int, Int, Int, Date) {
            let tabProv = normalizedCliProvider(s.ripulSession?.provider)
            let rowProv = normalizedCliProvider(s.provider)
            let matchesTabProvider = (tabProv != nil && rowProv != nil && tabProv == rowProv) ? 1 : 0
            return (
                matchesTabProvider,
                s.hasKnownActivity ? 1 : 0,
                s.provider != nil ? 1 : 0,
                s.runningOnHost ? 1 : 0,
                s.lastUsed
            )
        }
        var indexById: [String: Int] = [:]
        var indexByChatKey: [String: Int] = [:]
        var unique: [UnifiedSession] = []
        unique.reserveCapacity(sessions.count)
        for session in sessions {
            let canon = session.canonicalChatIdentity
            let chatKey: String? = (!canon.isEmpty && (session.isCliSession || session.id.contains(":")))
                ? "\(session.machineId ?? "")|\(canon)"
                : nil
            let existingIdx = indexById[session.id] ?? chatKey.flatMap { indexByChatKey[$0] }
            if let idx = existingIdx {
                let incumbent = unique[idx]
                if rank(session) > rank(incumbent) {
                    if incumbent.id != session.id {
                        indexById.removeValue(forKey: incumbent.id)
                    }
                    unique[idx] = session
                    indexById[session.id] = idx
                    if let chatKey { indexByChatKey[chatKey] = idx }
                }
            } else {
                let idx = unique.count
                indexById[session.id] = idx
                if let chatKey { indexByChatKey[chatKey] = idx }
                unique.append(session)
            }
        }
        return unique
    }

    /// Resolved provider definition from shared/providers.json.
    public var resolvedProvider: ProviderDef? {
        ProviderConstants.resolve(provider: provider, providerLabel: providerLabel)
    }

    /// Whether this session belongs to any CLI provider (Claude Code, Codex, Antigravity, etc.).
    public var isCliSession: Bool { resolvedProvider?.isCli == true }

    /// True for a chat reached only through someone else's accepted share
    /// invitation. Such a row is always backed by an open local tab (there is
    /// no host-machine scan for someone else's chat, so it can never surface
    /// any other way) — drives Remove-chat/Leave-chat instead of
    /// Archive/Delete in the session list.
    public var isSharedGuest: Bool { ripulSession?.isSharedGuest == true }

    /// Human-readable model name for the session row, e.g. "Opus 4.6" from
    /// "claude-opus-4-6". Non-Claude ids (e.g. a Kimi alias) pass through
    /// unchanged. nil when the host couldn't resolve a model.
    public var modelDisplayName: String? {
        guard let model, !model.isEmpty else { return nil }
        if ProviderConstants.byModelId(model) != nil, ModelIdentity.resolve(modelId: model) == nil {
            return nil
        }
        return UnifiedSession.prettifyModelId(model)
    }

    /// "claude-opus-4-6" → "Opus 4.6", "claude-haiku-4-5-20251001" → "Haiku 4.5",
    /// "claude-sonnet-5" → "Sonnet 5". Anything not matching the Claude
    /// family-version shape (custom aliases, other providers) is returned raw.
    public static func prettifyModelId(_ raw: String) -> String {
        guard raw.hasPrefix("claude-") else { return raw }
        let tokens = String(raw.dropFirst("claude-".count)).split(separator: "-").map(String.init)
        guard let family = tokens.first, family.allSatisfy({ $0.isLetter }) else { return raw }
        // Keep leading short numeric tokens as the version; an 8-digit token
        // is a date stamp and stops the run (never rendered).
        let versionTokens = tokens.dropFirst().prefix(while: { $0.allSatisfy(\.isNumber) && $0.count <= 2 })
        let version = versionTokens.joined(separator: ".")
        return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
    }

    /// Merge JSONL-sourced remote sessions with live Ripul tab state.
    /// JSONL entries are primary; Ripul tabs that have no JSONL counterpart
    /// (pure agent sessions) are appended at the end.
    ///
    /// - Parameter machineNames: Maps remote session ID → machine display name,
    ///   so each session is tagged with the machine it actually lives on.
    /// How long a tab may be missing from its machine's scan before it is
    /// treated as archived there rather than not yet written.
    static let orphanGraceInterval: TimeInterval = 300

    public static func build(
        from remote: [RemoteSessionInfo],
        localSessions: [ChatSession],
        machineNames: [String: String],
        recentlyClosedLocalIds: Set<String> = [],
        confirmedMachineNames: Set<String> = [],
        tagsByKey: [String: [String]] = [:],
        pinnedKeys: Set<String> = [],
        now: Date = Date()
    ) -> [UnifiedSession] {
        // Resolve a session's tags by trying each of its keys (and the
        // cli_-stripped form) against the bulk map — tolerates local/remote
        // key-form differences for the same session.
        func resolveTags(_ keys: [String]) -> [String] {
            for key in keys {
                if let t = tagsByKey[key], !t.isEmpty { return t }
                let canon = canonicalKey(key)
                if canon != key, let t = tagsByKey[canon], !t.isEmpty { return t }
            }
            return []
        }

        // Build lookup: various ID forms → ChatSession.
        //
        // Tabs opened on this device via openRemoteSession have opaque local IDs
        // (e.g. "remote-open_<ts>_<rand>") that do not match any JSONL session key.
        // The only link is the pairing's hostChatId ("cli_<UUID>"), so we also key
        // on that (and its stripped form) to dedup against remote rows whose id is
        // "claude-cli:<UUID>" (sourceChatId = bare UUID).
        var localById: [String: ChatSession] = [:]
        // Every local tab that resolves to a given CLI uuid. A conversation can
        // be open under BOTH of its identities (`chat_<ts>` and the `cli_<uuid>`
        // twin minted for it); the string keys above can never equate those, so
        // one of them always fell through to the orphan-local pass below and
        // showed as a second row. Grouping by resolved uuid is what collapses
        // them — and the whole GROUP has to be covered, not just the first hit,
        // or the other member simply becomes the orphan instead.
        var localsByCliUuid: [String: [ChatSession]] = [:]
        for s in localSessions {
            localById[s.id] = s
            localById[s.sourceChatId] = s
            let stripped = s.sourceChatId.hasPrefix("cli_")
                ? String(s.sourceChatId.dropFirst(4))
                : s.sourceChatId
            localById[stripped] = s
            if let host = s.hostChatId {
                localById[host] = s
                if host.hasPrefix("cli_") {
                    localById[String(host.dropFirst(4))] = s
                }
            }
            // Prefer the host's identity for the conversation when we know it —
            // that is the id whose JSONL the host actually reads.
            let identitySource = s.hostChatId ?? s.sourceChatId
            localsByCliUuid[cliUuid(for: identitySource), default: []].append(s)
        }

        var result: [UnifiedSession] = []
        var coveredLocalIds = Set<String>()

        for r in remote {
            // Match priority: remote id, remote sourceChatId, then the host-provided
            // hostChatId (set by the Mac when it collapses a JSONL row into a Ripul tab).
            // Identity match, not string match: the remote row and a local tab
            // can name the same conversation in two shapes that share no
            // substring (`claude-cli:<uuid>` vs `chat_<ts>`). Resolve both to
            // the uuid the JSONL is named by and compare THAT; fall back to the
            // string lookups for anything not CLI-backed.
            let remoteUuid = cliUuid(for: r.hostChatId ?? r.sourceChatId)
            let uuidGroup = localsByCliUuid[remoteUuid] ?? []
            let ripulMatch = localById[r.id]
                ?? localById[r.sourceChatId]
                ?? (r.hostChatId.flatMap { localById[$0] })
                ?? uuidGroup.first
            if let m = ripulMatch {
                coveredLocalIds.insert(m.id)
                coveredLocalIds.insert(m.sourceChatId)
                // Cover ALL local sessions reachable via any of the remote row's keys.
                // The same underlying session may exist as both a chat_* tab (from pairing)
                // and a remote-open_* tab (from openRemoteSession). Without this, only one
                // gets covered and the other appears as an orphan duplicate.
                for key in [r.id, r.sourceChatId, r.hostChatId].compactMap({ $0 }) {
                    if let alt = localById[key] {
                        coveredLocalIds.insert(alt.id)
                        coveredLocalIds.insert(alt.sourceChatId)
                    }
                }
                // ...and every local that resolves to the same conversation,
                // whichever identity it is open under.
                for alt in uuidGroup {
                    coveredLocalIds.insert(alt.id)
                    coveredLocalIds.insert(alt.sourceChatId)
                }
            }
            let rowKeys = [r.id, r.sourceChatId, r.hostChatId].compactMap({ $0 })
            let remoteVersion = r.customTitle == nil ? nil : r.customTitleRenamedAt ?? 0
            let localVersion = Self.manualTitleVersion(ripulMatch)
            // Require a versioned (> 0) local rename before letting a local tab
            // override a host scan. Legacy `openRemoteSession` tabs wrote automatic
            // titles and machine-name fallbacks ("Studio") into `cliDisplayName`
            // with `renamedAt == 0`; requiring `version > 0` lets host scans
            // immediately heal those rows while still letting real user renames
            // (which always stamp `Date.now() > 0`) take precedence until synced.
            let useLocal = localVersion.map { version in
                guard version > 0 else { return false }
                return remoteVersion == nil || version > remoteVersion! || (version == remoteVersion! && (ripulMatch?.displayName ?? "") >= r.displayName)
            } ?? false
            result.append(UnifiedSession(
                id: r.id,
                title: useLocal ? ripulMatch!.displayName : r.displayName,
                // lastModified is the scanner's real last-message time; createdAt
                // is only a stand-in, so a row falling back to it is guessing.
                lastUsed: r.lastModified ?? r.createdAt,
                hasKnownActivity: r.lastModified != nil,
                gitBranch: r.gitBranch,
                messageCount: r.messageCount,
                projectName: r.projectName,
                projectPath: r.cwd,
                provider: r.provider ?? ripulMatch?.provider,
                providerLabel: r.providerLabel ?? ripulMatch?.providerLabel,
                model: r.model ?? ripulMatch?.model,
                machineName: machineNames[r.id] ?? machineNames[r.sourceChatId],
                machineId: r.machineId,
                matchKeys: rowKeys,
                tags: resolveTags(rowKeys),
                metadataKey: canonicalKey(r.sourceChatId),
                titleFromScan: true, titleRenamedAt: useLocal ? localVersion : remoteVersion,
                startedBy: r.startedBy,
                runningOnHost: r.isRunning,
                activeSimulator: r.activeSimulator,
                ripulSession: ripulMatch
            ))
        }

        // Append Ripul-only sessions (non-CLI agents with no JSONL file).
        // Skip locals we just archived/closed — closeSession returns before the
        // web app removes the tab, so without this filter a flaky archive-all
        // resurrects the row as an "orphan local" with a stale green dot.
        // When no remote row covered a conversation (host asleep / scan failed),
        // its two identities would BOTH land here as orphans. Emit one per
        // conversation, preferring the `cli_<uuid>` identity — the canonical
        // form every other path resolves to, and the one whose content came
        // from the JSONL itself.
        //
        // An orphan exists to keep a chat visible while its machine can't be
        // asked. When the machine DID answer and its list doesn't include the
        // chat, the chat was archived or deleted there (by an agent, or on the
        // Mac) and this device was never told, or it has been quiet for two
        // weeks and is a page of Older Chats away — so its leftover tab is not
        // a row. Hidden, not closed: a wrong call undoes itself on the next
        // scan. A tab opened in the last few minutes is spared, since a chat
        // started from here may not be on the host's disk yet.
        func archivedElsewhere(_ s: ChatSession) -> Bool {
            guard s.isSharedGuest != true, s.hostChatId != nil,
                  let machine = s.remoteMachineName, confirmedMachineNames.contains(machine) else { return false }
            if !pinnedKeys.isEmpty {
                let candidates = [s.id, s.sourceChatId, s.hostChatId].compactMap { $0 }
                if candidates.contains(where: { key in
                    let canon = canonicalKey(key)
                    return pinnedKeys.contains(key) || pinnedKeys.contains(canon) || pinnedKeys.contains(cliUuid(for: key))
                }) {
                    return false
                }
            }
            return now.timeIntervalSince(s.createdAt) > Self.orphanGraceInterval
        }
        var emittedOrphanUuids = Set<String>()
        let orphanSurvivors: Set<String> = {
            var byUuid: [String: ChatSession] = [:]
            for s in localSessions where !coveredLocalIds.contains(s.id)
                && !recentlyClosedLocalIds.contains(s.id)
                && !archivedElsewhere(s) {
                let uuid = cliUuid(for: s.hostChatId ?? s.sourceChatId)
                guard let incumbent = byUuid[uuid] else { byUuid[uuid] = s; continue }
                let incumbentIsCli = canonicalKey(incumbent.hostChatId ?? incumbent.sourceChatId) != (incumbent.hostChatId ?? incumbent.sourceChatId)
                let challengerIsCli = canonicalKey(s.hostChatId ?? s.sourceChatId) != (s.hostChatId ?? s.sourceChatId)
                if challengerIsCli && !incumbentIsCli { byUuid[uuid] = s }
            }
            return Set(byUuid.values.map { $0.id })
        }()

        for s in localSessions where !coveredLocalIds.contains(s.id)
            && !recentlyClosedLocalIds.contains(s.id)
            && orphanSurvivors.contains(s.id) {
            let orphanUuid = cliUuid(for: s.hostChatId ?? s.sourceChatId)
            if !emittedOrphanUuids.insert(orphanUuid).inserted { continue }
            result.append(UnifiedSession(
                id: s.id,
                title: s.displayName,
                // A local tab knows when IT was opened, not when the conversation
                // last moved. Flagged as a guess so a real scan overrides it.
                lastUsed: s.createdAt,
                hasKnownActivity: false,
                // Facts published over SessionChannel, when the session sent
                // any. A local tab normally has none — the remote scan above
                // is where repo/branch come from — but a share-link guest is
                // never scanned (its pairing is a synthetic shared-<roomId>
                // machine holding no files), so this is the only route by
                // which its row learns what work the session is doing.
                gitBranch: s.gitBranch,
                messageCount: nil,
                projectName: s.projectName,
                // No absolute path travels with the facts, deliberately: the
                // row shows a project name, and a guest invited to a
                // conversation shouldn't receive the owner's directory layout.
                projectPath: nil,
                provider: s.provider,
                providerLabel: s.providerLabel,
                model: s.model,
                machineName: s.remoteMachineName,
                machineId: nil,
                // A chat you were invited to is named by the server with the
                // owner's chat id, which only its tab knew. Kept on the row,
                // it survives the saved list (which drops the tab), so a
                // mention or question for it finds the row.
                matchKeys: s.isSharedGuest == true ? [s.hostChatId].compactMap { $0 } : [],
                tags: resolveTags([s.id, s.sourceChatId]),
                metadataKey: canonicalKey(s.sourceChatId),
                // Orphan: no scan row covered this conversation, so the local
                // tab is the ONLY title source and must stay free to update it.
                titleFromScan: false, titleRenamedAt: Self.manualTitleVersion(s),
                ripulSession: s
            ))
        }

        NSLog("[UnifiedDedup] built %d rows (%d remote + %d orphan local) from %d local keys",
              result.count, remote.count, result.count - remote.count, localById.count)
        return deduplicatingById(result.sorted { $0.lastUsed > $1.lastUsed })
    }
}

// MARK: - Equatable (display-relevant fields only)

extension UnifiedSession: Equatable {
    /// `hashDisplayedFields` hashes these same fields: a field added here goes there too.
    public static func == (lhs: UnifiedSession, rhs: UnifiedSession) -> Bool {
        lhs.id == rhs.id &&
        lhs.title == rhs.title &&
        lhs.lastUsed == rhs.lastUsed &&
        lhs.hasKnownActivity == rhs.hasKnownActivity &&
        lhs.machineName == rhs.machineName &&
        // machineId is the routing ADDRESS for open/archive/delete. Omitting
        // it let a rebuild that only corrected the owner be dropped by the
        // "nothing changed" gate, freezing a wrong attribution on screen.
        lhs.machineId == rhs.machineId &&
        lhs.provider == rhs.provider &&
        lhs.providerLabel == rhs.providerLabel &&
        lhs.model == rhs.model &&
        lhs.messageCount == rhs.messageCount &&
        lhs.projectName == rhs.projectName &&
        lhs.gitBranch == rhs.gitBranch &&
        lhs.tags == rhs.tags &&
        // Decides where the row sits: under the chat that started it, or by itself.
        lhs.startedBy == rhs.startedBy &&
        // Draws the running mark on a chat this device has not opened.
        lhs.runningOnHost == rhs.runningOnHost &&
        lhs.activeSimulator == rhs.activeSimulator &&
        // Both affect session-list state: projectPath re-roots the folder tree,
        // cachedIsOpen is half of `isOpenInRipul`. Omitting
        // them let a rebuild that ONLY corrects one of them be dropped by the
        // "nothing changed" gate, so the stale value stayed on screen.
        lhs.projectPath == rhs.projectPath &&
        lhs.cachedIsOpen == rhs.cachedIsOpen &&
        lhs.ripulSession?.id == rhs.ripulSession?.id
    }

    /// The fields `==` compares, and only those: two chats `==` calls equal
    /// hash the same. A field added to one goes in the other.
    func hashDisplayedFields(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(title)
        hasher.combine(lastUsed)
        hasher.combine(hasKnownActivity)
        hasher.combine(machineName)
        hasher.combine(machineId)
        hasher.combine(provider)
        hasher.combine(providerLabel)
        hasher.combine(model)
        hasher.combine(messageCount)
        hasher.combine(projectName)
        hasher.combine(gitBranch)
        hasher.combine(tags)
        hasher.combine(startedBy)
        hasher.combine(runningOnHost)
        hasher.combine(activeSimulator)
        hasher.combine(projectPath)
        hasher.combine(cachedIsOpen)
        hasher.combine(ripulSession?.id)
    }
}

// MARK: - Remote Session Scan

/// Fans out over online, enabled machines and fetches each one's sessions via the
/// relay bridge (`listRemoteSessions`) — the same primitive the iPhone's
/// SessionManager uses. Pure and side-effect-free: returns the flattened sessions
/// plus an id→machineName map, ready to hand straight to `UnifiedSession.build(...)`.
///
/// Shared so the Mac's Agents list and the iPhone run ONE scan path, not copies —
/// this is what surfaces Claude-Code-only (on-disk) sessions in the list, since the
/// scan returns every session a host knows about, not just open Ripul tabs.
public enum RemoteSessionScan {
    private static let macBucketsCacheKey = "ripulMacRemoteSessionsByMachineIdV1"
    private static let cacheWriteQueue = DispatchQueue(label: "io.ripul.macSessionScan.cacheWrite", qos: .utility)

    public struct BucketedScanResult: Sendable {
        public let buckets: [String: [RemoteSessionInfo]]
        public let answeredMachineIds: Set<String>
        public let failedMachineIds: Set<String>
        public let pendingShrinkMachineIds: Set<String>
        public let sessions: [RemoteSessionInfo]
        public let machineNames: [String: String]
    }

    public nonisolated static func loadCachedBuckets(cache: RipulSessionCache) -> [String: [RemoteSessionInfo]] {
        guard let data = cache.data(forKey: macBucketsCacheKey),
              let decoded = try? JSONDecoder().decode([String: [RemoteSessionInfo]].self, from: data) else {
            return [:]
        }
        return decoded
    }

    public nonisolated static func saveCachedBuckets(_ buckets: [String: [RemoteSessionInfo]], cache: RipulSessionCache) {
        cacheWriteQueue.async {
            if let data = try? JSONEncoder().encode(buckets) {
                cache.set(data, forKey: macBucketsCacheKey)
            }
        }
    }

    /// Flatten per-machine buckets deterministically, collapsing cross-machine
    /// duplicates in favour of the owning machine and real CLI scan metadata.
    public static func flattenBuckets(
        _ buckets: [String: [RemoteSessionInfo]],
        machines: [RemoteMachine]
    ) -> (sessions: [RemoteSessionInfo], machineNames: [String: String]) {
        let nameByMachineId = Dictionary(machines.map { ($0.machineId, $0.displayName) }, uniquingKeysWith: { first, _ in first })
        func rank(_ s: RemoteSessionInfo, bucketMachineId: String) -> (Int, Int, Date) {
            let score = (s.machineId == bucketMachineId ? 4 : 0)
                + (s.provider != nil ? 2 : 0)
                + (s.lastModified != nil ? 1 : 0)
            return (score, s.isRunning ? 1 : 0, s.lastModified ?? s.createdAt)
        }
        var sessions: [RemoteSessionInfo] = []
        var names: [String: String] = [:]
        var indexByChatKey: [String: (index: Int, bucketMachineId: String)] = [:]
        for (machineId, list) in buckets.sorted(by: { $0.key < $1.key }) {
            for s in list {
                let displayName = s.machineId.flatMap { nameByMachineId[$0] } ?? nameByMachineId[machineId]
                let key = UnifiedSession.canonicalChatIdentity(for: s)
                let dedupKey = key.isEmpty ? s.id : key
                if let existing = indexByChatKey[dedupKey] {
                    if rank(s, bucketMachineId: machineId) > rank(sessions[existing.index], bucketMachineId: existing.bucketMachineId) {
                        let oldId = sessions[existing.index].id
                        if oldId != s.id { names.removeValue(forKey: oldId) }
                        sessions[existing.index] = s
                        indexByChatKey[dedupKey] = (existing.index, machineId)
                        if let displayName { names[s.id] = displayName }
                    }
                } else {
                    indexByChatKey[dedupKey] = (sessions.count, machineId)
                    sessions.append(s)
                    if let displayName { names[s.id] = displayName }
                }
            }
        }
        return (sessions, names)
    }

    /// Per-machine bucket-preserving scan: only replaces a machine's bucket
    /// when that machine actually answers cleanly, preserving cached rows across
    /// comms dropouts, partial provider failures, and single-pass sudden shrinks.
    @MainActor
    public static func fetchBuckets(
        machines: [RemoteMachine],
        bridge: AgentBridge,
        cache: RipulSessionCache,
        existing: [String: [RemoteSessionInfo]],
        pendingShrinkMachineIds: Set<String> = [],
        targetMachineIds: Set<String>? = nil
    ) async -> BucketedScanResult {
        var buckets = existing
        if !machines.isEmpty {
            let visibleIds = Set(machines.filter { !$0.isDisabled(cache: cache) }.map(\.machineId))
            buckets = buckets.filter { visibleIds.contains($0.key) }
        }
        var online = machines.filter { $0.isOnline && !$0.isDisabled(cache: cache) }
        if let targetMachineIds {
            online = online.filter { targetMachineIds.contains($0.machineId) }
        }

        var answeredIds: Set<String> = []
        var failedIds: Set<String> = []
        var nextPendingShrink = pendingShrinkMachineIds

        if !online.isEmpty {
            await withTaskGroup(of: (String, AgentBridge.RemoteSessionsScanAnswer).self) { group in
                for machine in online {
                    group.addTask {
                        (machine.machineId, await bridge.listRemoteSessionsResult(machineId: machine.machineId))
                    }
                }
                for await (machineId, answer) in group {
                    let previous = buckets[machineId] ?? []
                    let reconciliation = RipulSessionListModel.reconcileMachineBucket(
                        previous: previous,
                        answer: answer,
                        recentlyArchivedIds: [],
                        hasPendingShrink: nextPendingShrink.contains(machineId)
                    )
                    switch reconciliation.outcome {
                    case .keepPrevious:
                        failedIds.insert(machineId)
                    case .replacePartial(let merged):
                        buckets[machineId] = merged
                        failedIds.insert(machineId)
                    case .holdPendingShrink(let merged):
                        buckets[machineId] = merged
                        nextPendingShrink.insert(machineId)
                        failedIds.insert(machineId)
                    case .replaceClean(let fresh):
                        buckets[machineId] = fresh
                        nextPendingShrink.remove(machineId)
                        answeredIds.insert(machineId)
                    }
                }
            }
        }

        let flattened = flattenBuckets(buckets, machines: machines)
        return BucketedScanResult(
            buckets: buckets,
            answeredMachineIds: answeredIds,
            failedMachineIds: failedIds,
            pendingShrinkMachineIds: nextPendingShrink,
            sessions: flattened.sessions,
            machineNames: flattened.machineNames
        )
    }

    @MainActor
    public static func fetch(
        machines: [RemoteMachine],
        bridge: AgentBridge,
        cache: RipulSessionCache
    ) async -> (sessions: [RemoteSessionInfo], machineNames: [String: String]) {
        let result = await fetchBuckets(machines: machines, bridge: bridge, cache: cache, existing: [:])
        return (result.sessions, result.machineNames)
    }
}

/// `UnifiedSession.cliUuid` by id. Read from the main thread and from the row
/// builds off it, so under a lock. Ids are a few hundred chats' handful of
/// names each; forgotten all at once should it ever pass the cap.
final class CliUuidMemo: @unchecked Sendable {
    static let shared = CliUuidMemo()
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private let cap = 20_000

    func value(for id: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[id]
    }

    func remember(_ uuid: String, for id: String) {
        lock.lock(); defer { lock.unlock() }
        if values.count >= cap { values.removeAll(keepingCapacity: true) }
        values[id] = uuid
    }
}

/// Which row each name first belongs to, for finding a chat's row without a
/// scan: the same answer as `rows.first { $0.represents(chat) }`.
struct UnifiedSessionIndex {
    private var byKey: [String: Int] = [:]
    private var byTab: [String: Int] = [:]

    init(_ rows: [UnifiedSession]) {
        byKey.reserveCapacity(rows.count * 4)
        for (position, row) in rows.enumerated() {
            for key in row.mergeKeys where byKey[key] == nil { byKey[key] = position }
            if let tab = row.ripulSession?.id, byTab[tab] == nil { byTab[tab] = position }
        }
    }

    func row(representing chat: ChatSession, in rows: [UnifiedSession]) -> UnifiedSession? {
        var first = byTab[chat.id]
        for key in UnifiedSession.representedKeys(of: chat) {
            if let position = byKey[key], position < (first ?? .max) { first = position }
        }
        guard let first, rows.indices.contains(first) else { return nil }
        return rows[first]
    }

    /// The first row whose live tab is `tabId`.
    func firstRow(forTab tabId: String, in rows: [UnifiedSession]) -> UnifiedSession? {
        guard let position = byTab[tabId], rows.indices.contains(position) else { return nil }
        return rows[position]
    }
}
