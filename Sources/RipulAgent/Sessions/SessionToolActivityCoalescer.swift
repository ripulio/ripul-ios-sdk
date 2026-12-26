import Foundation

extension AgentActivityEvent {
    /// Tool-call identifier (`toolId`) when this event is a tool call, else `nil`.
    package var toolCallId: String? {
        switch self {
        case .toolStart(_, let toolId, _, _),
             .toolEnd(_, let toolId, _, _, _):
            return toolId
        default:
            return nil
        }
    }

    /// Stable key identifying a tool call for temporary leading-icon display
    /// (matches `LeadingSessionIcon.ToolKey`: `toolStart` and `toolEnd` for the
    /// same call share one key so finishing a call doesn't restart the 8s window).
    var toolIconKey: String? {
        switch self {
        case .toolStart(_, let toolId, _, let detail),
             .toolEnd(_, let toolId, _, _, let detail):
            let sym = ToolIconMap.symbol(for: toolNameForIcon)
            return "\(toolId)|\(sym)|\(detail ?? "")"
        default:
            return nil
        }
    }

    /// Visual display fingerprint for row lozenge and tool icons. A `.toolStart`
    /// followed by `.toolEnd` for the same call has the same display key and
    /// produces no visible row change.
    var toolDisplayKey: String? {
        switch self {
        case .toolStart(_, let toolId, _, let detail),
             .toolEnd(_, let toolId, _, _, let detail):
            return "\(toolId)|\(toolNameForIcon ?? "")|\(displayName ?? "")|\(detail ?? "")"
        default:
            return nil
        }
    }
}

/// Per-session minimum-dwell coalescer for live tool activity shown on session
/// rows (CMS Agents list, Home Jump Back In, Specialists, and native
/// `UnifiedSessionRow`).
///
/// Behavior per chat key:
/// - **Idle → tool**: commits immediately (leading edge) so work shows up right away.
/// - **Tool → idle (`nil`)**: clears immediately and cancels any pending flush so
///   completed turns never linger.
/// - **Same visual call** (`toolDisplayKey` unchanged, e.g. `toolStart` → `toolEnd`
///   of the same invocation): stays settled without flashing or restarting the dwell.
/// - **Rapid consecutive tools** (arriving within `dwellInterval`, default `0.75s`):
///   holds the displayed tool steady, keeps only the newest event in `pending`,
///   and schedules a single flush when the remaining dwell expires (trailing latest
///   wins) — keeping the leading tool icon, subtitle lozenge, and trailing tool icon
///   in lockstep with zero flashing.
@MainActor
public final class SessionToolActivityCoalescer {
    public static let defaultDwellInterval: TimeInterval = 0.75

    private struct Entry {
        var displayed: AgentActivityEvent?
        var lastCommittedAt: TimeInterval
        var pending: AgentActivityEvent?
        var hasScheduledFlush: Bool = false
    }

    public typealias DelayScheduler = (TimeInterval, @escaping @MainActor () -> Void) -> (() -> Void)

    private let dwellInterval: TimeInterval
    private let clock: () -> TimeInterval
    private let scheduleDelay: DelayScheduler
    private var entries: [String: Entry] = [:]
    private var cancels: [String: () -> Void] = [:]
    public var onFlush: (() -> Void)?

    public init(
        dwellInterval: TimeInterval = SessionToolActivityCoalescer.defaultDwellInterval,
        clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        scheduleDelay: DelayScheduler? = nil,
        onFlush: (() -> Void)? = nil
    ) {
        self.dwellInterval = max(0, dwellInterval)
        self.clock = clock
        self.scheduleDelay = scheduleDelay ?? { delay, work in
            let task = Task { @MainActor in
                let ns = UInt64(max(1, Int64((delay * 1_000_000_000).rounded())))
                try? await Task.sleep(nanoseconds: ns)
                guard !Task.isCancelled else { return }
                work()
            }
            return { task.cancel() }
        }
        self.onFlush = onFlush
    }

    deinit {
        for cancel in cancels.values { cancel() }
    }

    /// Resolve the debounced display activity for `key` given its latest raw
    /// tool activity event (`nil` when idle / cleared).
    public func resolve(for key: String, raw: AgentActivityEvent?) -> AgentActivityEvent? {
        guard let raw, raw.toolDisplayKey != nil else {
            cancelTimer(for: key)
            entries.removeValue(forKey: key)
            return nil
        }

        guard var entry = entries[key], let current = entry.displayed else {
            // Leading edge: idle -> first tool shows immediately.
            let now = clock()
            entries[key] = Entry(displayed: raw, lastCommittedAt: now, pending: nil, hasScheduledFlush: false)
            return raw
        }

        // Same visual call (e.g. toolStart -> toolEnd for the same toolId/label/detail):
        // update stored event silently without flashing or scheduling a flush.
        if current.toolDisplayKey == raw.toolDisplayKey {
            cancelTimer(for: key)
            entry.displayed = raw
            entry.pending = nil
            entry.hasScheduledFlush = false
            entries[key] = entry
            return raw
        }

        let now = clock()
        let elapsed = now - entry.lastCommittedAt
        if dwellInterval <= 0 || elapsed >= dwellInterval {
            cancelTimer(for: key)
            entry.displayed = raw
            entry.lastCommittedAt = now
            entry.pending = nil
            entry.hasScheduledFlush = false
            entries[key] = entry
            return raw
        }

        // Within minimum-dwell window: buffer newest event and wait for one trailing flush.
        entry.pending = raw
        let shouldSchedule = !entry.hasScheduledFlush
        if shouldSchedule {
            entry.hasScheduledFlush = true
        }
        entries[key] = entry

        if shouldSchedule {
            let remaining = max(0.01, dwellInterval - elapsed)
            cancels[key] = scheduleDelay(remaining) { [weak self] in
                self?.flush(key: key)
            }
        }
        return current
    }

    /// Read the currently displayed activity for `key` without mutating timers.
    public func currentDisplayed(for key: String) -> AgentActivityEvent? {
        entries[key]?.displayed
    }

    /// Whether a delayed flush is currently queued for `key`.
    public func hasPendingFlush(for key: String) -> Bool {
        entries[key]?.hasScheduledFlush == true
    }

    /// Drop entries for keys no longer present in the list.
    public func prune(keeping activeKeys: Set<String>) {
        guard entries.count > activeKeys.count + 64 else { return }
        for key in Array(entries.keys) where !activeKeys.contains(key) {
            cancelTimer(for: key)
            entries.removeValue(forKey: key)
        }
    }

    /// Cancel all pending flushes and clear cached state.
    public func reset() {
        for cancel in cancels.values { cancel() }
        cancels.removeAll()
        entries.removeAll()
    }

    private func flush(key: String) {
        cancels.removeValue(forKey: key)
        guard var entry = entries[key] else { return }
        entry.hasScheduledFlush = false
        guard let pending = entry.pending else {
            entries[key] = entry
            return
        }
        entry.displayed = pending
        entry.lastCommittedAt = clock()
        entry.pending = nil
        entries[key] = entry
        onFlush?()
    }

    private func cancelTimer(for key: String) {
        if let cancel = cancels.removeValue(forKey: key) {
            cancel()
        }
    }
}
