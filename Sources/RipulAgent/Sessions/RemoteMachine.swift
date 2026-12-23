import Foundation

/// A remote host machine (a Mac running the Ripul CLI host) discovered via the
/// relay. The session list pairs with one of these to drive Claude on it.
///
/// Persisted state (cache, user-assigned icons, disabled set) goes through an
/// injected `RipulSessionCache` rather than a hardcoded `UserDefaults`, so a
/// third-party host can keep these keys in an isolated suite.
public struct RemoteMachine: Identifiable, Codable, Equatable {
    public let machineId: String
    public let displayName: String
    public let userId: String
    public let roomId: String
    public let registeredAt: String
    public let lastSeenAt: String
    public let meta: [String: String]?
    public var teamId: String? = nil
    public var teamName: String? = nil
    public var teamRole: String? = nil
    public var shared: Bool? = nil
    /// On a Mac someone else shares with this person's team: what their role
    /// may use beyond chats, area → "view" or "control" (`sharedMacAccess.ts`
    /// in the web app). An area that is absent is off. The relay enforces it;
    /// this only decides which screens to offer.
    public var teamAccess: [String: String]? = nil

    public var destinationName: String {
        teamName.map { "\(displayName) · \($0)" } ?? displayName
    }

    public var id: String { machineId }

    /// Built once: `isOnline` is read per machine inside view bodies
    /// (RipulAgentScreen's menu key, the session list), and constructing an
    /// ISO8601DateFormatter each time is expensive. The class is thread-safe.
    private nonisolated(unsafe) static let lastSeenFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    public var isOnline: Bool {
        guard let date = Self.lastSeen(lastSeenAt) else { return false }
        return Date().timeIntervalSince(date) < 300 // 5 minute TTL
    }

    /// True when this Direct Mac is reached over Tailscale and this iPhone's
    /// Tailscale interface is currently off (`DirectMacSessionSource` stamps
    /// `offlineReason = "tailscale_off"`).
    public var isTailscaleOffOnClient: Bool {
        !isOnline && meta?["offlineReason"] == "tailscale_off"
    }

    /// Concise status string for an unreachable Mac.
    public var offlineStatusLabel: String {
        isTailscaleOffOnClient ? "Tailscale off" : "Offline"
    }

    /// `lastSeenAt` as a date, remembered by its text. The session list asks
    /// every Mac whether it is online for every row it builds, and parsing the
    /// same few strings each time was 7.5% of the main thread during a tab
    /// switch (simulator, 131 rows, 11 October 2026).
    private static func lastSeen(_ text: String) -> Date? {
        lastSeenLock.lock()
        defer { lastSeenLock.unlock() }
        if let known = lastSeenDates[text] { return known }
        let date = lastSeenFormatter.date(from: text)
        if lastSeenDates.count >= 256 { lastSeenDates.removeAll(keepingCapacity: true) }
        lastSeenDates[text] = date
        return date
    }
    private nonisolated(unsafe) static var lastSeenDates: [String: Date?] = [:]
    private static let lastSeenLock = NSLock()

    /// True when this row IS the machine this app is running on.
    ///
    /// Viewer-relative, so it is stamped by the web app's `__ripulGetMachines`
    /// for this caller rather than carried in the machine's registered meta,
    /// which every viewer shares. Only a Mac host (one with a CLI bridge) ever
    /// reports it — the phone registers as a machine but can run no agent loop,
    /// so it correctly reports false for every row.
    public var isLocalHost: Bool { meta?["isLocal"] == "true" }

    // MARK: - Host kind

    /// True when this machine is a plain browser hosting through the Ripul
    /// extension (Chrome tabs, no window mirror), false for the native app.
    /// Prefers the registered `hostKind` meta; falls back to user-agent
    /// sniffing for machines registered by builds that predate it.
    public var isBrowserHost: Bool {
        if let kind = meta?["hostKind"] { return kind == "browser" }
        guard let ua = meta?["userAgent"], !ua.isEmpty else { return false }
        return !ua.contains("RipulNative")
    }

    /// Human label for a browser host ("Chrome"), nil for native hosts.
    public var browserLabel: String? {
        guard isBrowserHost else { return nil }
        switch meta?["browser"] {
        case "chrome": return "Chrome"
        case "edge": return "Edge"
        case "opera": return "Opera"
        default: return "Browser"
        }
    }

    /// Default SF Symbol for a native host, for callers that know a chat's
    /// machine only by name. Chats are hosted by native hosts, never browsers.
    public static let defaultHostIconName = "desktopcomputer"

    /// Default SF Symbol when the user hasn't assigned an icon.
    public var defaultIconName: String {
        isBrowserHost ? "globe" : Self.defaultHostIconName
    }

    /// Declared capabilities from registry meta (`caps`, comma-separated).
    /// Surfaces filter machines by the capability they consume: the machines
    /// panel wants `cli` (chat hosting), Remote Tabs wants `tabs`, the Dock
    /// wants `windows`, Processes wants `processes`. Machines registered by
    /// builds that predate `caps` infer from host kind: native hosts get the
    /// full set, browser hosts get tabs only.
    public var capabilities: Set<String> {
        if let raw = meta?["caps"], !raw.isEmpty {
            return Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        }
        return isBrowserHost
            ? ["tabs"]
            : ["cli", "files", "tabs", "windows", "processes"]
    }

    /// Does this machine serve the given capability, to this person? On a
    /// Mac shared with their team, a capability whose area the owner has not
    /// shared is not offered. `cli` is chats, which a team always has.
    public func can(_ capability: String) -> Bool {
        guard capabilities.contains(capability) else { return false }
        guard isSharedWithMe, let areas = Self.capabilityAreas[capability] else { return true }
        return areas.contains { teamAllows($0) }
    }

    /// Someone else's Mac, shared with this person's team.
    public var isSharedWithMe: Bool { shared == true }

    /// May this person use `area` of the Mac at `level` ("view" or "control")?
    /// Always true on their own Mac.
    public func teamAllows(_ area: String, _ level: String = "view") -> Bool {
        guard isSharedWithMe else { return true }
        switch teamAccess?[area] {
        case "control": return true
        case "view": return level == "view"
        default: return false
        }
    }

    /// The areas behind each capability: any one of them is enough to offer it.
    /// `windows` is the Dock's and the window mirror's.
    static let capabilityAreas: [String: [String]] = [
        "files": ["files"], "windows": ["dock", "screen"], "screen": ["screen"], "tabs": ["tabs"],
        "processes": ["processes"], "trainyard": ["trainyard"], "bridge": ["devices"], "liveview": ["devices"],
    ]

    /// The physical machine a browser host runs on (loopback-probed at
    /// registration). Nil for native hosts and for browsers with no local
    /// Ripul app to ask — those surface as top-level machines.
    public var hostMachineId: String? {
        meta?["hostMachineId"]
    }

    // MARK: - Cache

    private static let cacheKey = "ripulCachedMachines"

    public static func loadCached(cache: RipulSessionCache) -> [RemoteMachine] {
        if let latest = unwrittenLock.withLock({ unwritten[ObjectIdentifier(cache)]?.machines }) { return latest }
        guard let data = cache.data(forKey: cacheKey) else { return [] }
        return (try? JSONDecoder().decode([RemoteMachine].self, from: data)) ?? []
    }

    private static let cacheQueue = DispatchQueue(label: "io.ripul.machines.cache", qos: .utility)
    private static let unwrittenLock = NSLock()
    /// Lists saved but not yet written, by cache, for `loadCached` to answer with: a read
    /// that changes one Mac and saves the list again (`DirectMacClient.forget`) must not
    /// start from the list before.
    nonisolated(unsafe) private static var unwritten: [ObjectIdentifier: (generation: Int, machines: [RemoteMachine])] = [:]
    nonisolated(unsafe) private static var generation = 0
    /// Last encoded payload written per cache (touched only on `cacheQueue`) so
    /// identical refreshes skip `UserDefaults.set` and its change notification fan-out.
    nonisolated(unsafe) private static var lastWrittenData: [ObjectIdentifier: Data] = [:]
    private static let cacheEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    /// Encoded and written off the main thread, the newest list only. Every machines
    /// refresh saves (a fresh heartbeat is a change), and on the main thread the write and
    /// the defaults notification it sends held a frame for up to 19 ms while a chat
    /// scrolled (iPhone 17 Pro Max, 15 November 2026; docs/main-thread.md, rule 1).
    public static func saveToCache(_ machines: [RemoteMachine], cache: RipulSessionCache) {
        let key = ObjectIdentifier(cache)
        let mine = unwrittenLock.withLock { () -> Int in
            generation += 1
            unwritten[key] = (generation, machines)
            return generation
        }
        nonisolated(unsafe) let target = cache
        cacheQueue.async {
            guard let entry = unwrittenLock.withLock({ unwritten[key] }), entry.generation == mine else { return }
            let clearPending: @Sendable () -> Void = {
                unwrittenLock.withLock {
                    if unwritten[key]?.generation == mine { unwritten.removeValue(forKey: key) }
                }
            }
            if let data = try? cacheEncoder.encode(entry.machines), lastWrittenData[key] != data {
                lastWrittenData[key] = data
                ScrollDeferredDefaults.writeEncodedDataWhenIdle(
                    data,
                    forKey: cacheKey,
                    in: target,
                    deferKey: "machines.saveCache",
                    shouldCommit: {
                        unwrittenLock.withLock { unwritten[key]?.generation == mine }
                    },
                    completion: clearPending
                )
            } else {
                clearPending()
            }
        }
    }

    /// Before an account's caches are purged (`RipulAccountScopedCache.purge`): a list
    /// saved but not yet written is dropped, and one being written finishes first, so no
    /// write of the last account's Macs lands after the purge.
    static func discardUnwritten(cache: RipulSessionCache) {
        let key = ObjectIdentifier(cache)
        _ = unwrittenLock.withLock { unwritten.removeValue(forKey: key) }
        cacheQueue.sync {
            _ = lastWrittenData.removeValue(forKey: key)
        }
    }

    // MARK: - Machine icons

    private static let iconsKey = "ripulMachineIcons"
    public static let iconsDidChangeNotification = Notification.Name("ripulMachineIconsChanged")

    /// User-assigned SF Symbol icon for this machine, or nil for the default.
    public func icon(cache: RipulSessionCache) -> String? {
        Self.machineIconMap(cache: cache)[machineId]
    }

    /// All machine icon assignments: [machineId: sfSymbolName].
    public static func machineIconMap(cache: RipulSessionCache) -> [String: String] {
        cache.dictionary(forKey: iconsKey) as? [String: String] ?? [:]
    }

    /// Set or clear the icon for a machine.
    public static func setIcon(_ icon: String?, for machineId: String, cache: RipulSessionCache) {
        var map = machineIconMap(cache: cache)
        if let icon {
            map[machineId] = icon
        } else {
            map.removeValue(forKey: machineId)
        }
        cache.set(map, forKey: iconsKey)
        NotificationCenter.default.post(name: iconsDidChangeNotification, object: nil)
    }

    /// Build a lookup from machine display name -> icon, using cached machines.
    /// Useful for session rows that only know the machine's display name.
    public static func iconsByDisplayName(machines: [RemoteMachine]? = nil, cache: RipulSessionCache) -> [String: String] {
        let iconMap = machineIconMap(cache: cache)
        let source = machines ?? loadCached(cache: cache)
        var result: [String: String] = [:]
        for m in source {
            if let icon = iconMap[m.machineId] {
                result[m.displayName] = icon
            }
        }
        return result
    }

    // MARK: - Disabled machines

    private static let disabledKey = "ripulDisabledMachineIds"

    public func isDisabled(cache: RipulSessionCache) -> Bool {
        Self.disabledMachineIds(cache: cache).contains(machineId)
    }

    public static func disabledMachineIds(cache: RipulSessionCache) -> Set<String> {
        Set(cache.stringArray(forKey: disabledKey) ?? [])
    }

    public static func setDisabled(_ machineId: String, disabled: Bool, cache: RipulSessionCache) {
        var ids = disabledMachineIds(cache: cache)
        if disabled { ids.insert(machineId) } else { ids.remove(machineId) }
        cache.set(Array(ids), forKey: disabledKey)
    }
}
