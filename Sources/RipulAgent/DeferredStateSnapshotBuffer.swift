import Foundation

/// Coalesces `agent:stateSnapshots` / `agent:stateSnapshot` payloads received while
/// scrolling is active (`ChatSlideProbe.isHolding`), keeping only the newest snapshot
/// per `chatId` and ensuring a deferred snapshot can never overwrite a later live
/// turn lifecycle event when flushed at rest.
struct DeferredStateSnapshotBuffer {
    struct Entry: Equatable {
        let chatId: String
        let phase: AgentTurnPhase
        let sequence: Int?
        let timestampMs: TimeInterval?
        let reason: String?

        static func parse(_ dict: [String: Any]) -> Entry? {
            guard let chatId = dict["chatId"] as? String, !chatId.isEmpty,
                  let rawPhase = dict["phase"] as? String,
                  let phase = AgentTurnPhase(rawValue: rawPhase) else {
                return nil
            }
            let timestampMs: TimeInterval?
            if let ms = dict["timestamp"] as? TimeInterval, ms > 0 {
                timestampMs = ms
            } else if let ms = dict["timestamp"] as? Int, ms > 0 {
                timestampMs = TimeInterval(ms)
            } else {
                timestampMs = nil
            }
            return Entry(
                chatId: chatId,
                phase: phase,
                sequence: dict["sequence"] as? Int,
                timestampMs: timestampMs,
                reason: dict["reason"] as? String
            )
        }
    }

    private var entriesByChatId: [String: Entry] = [:]
    private var order: [String] = []
    private var liveEvictedChats: Set<String> = []
    private(set) var isDeferring: Bool = false

    var isEmpty: Bool { entriesByChatId.isEmpty }
    var count: Int { entriesByChatId.count }
    var hasPendingWork: Bool { !entriesByChatId.isEmpty || !liveEvictedChats.isEmpty }

    /// Enqueue a snapshot during an active scroll hold. Keeps only the newest entry per
    /// `chatId`, rejects stale sequence numbers, and refuses to override a chat that
    /// already received a live turn event during this scroll hold unless the snapshot
    /// carries a strictly newer sequence.
    mutating func enqueue(_ entry: Entry, knownSequence: Int?) {
        guard !entry.chatId.isEmpty else { return }
        if let seq = entry.sequence, let known = knownSequence, seq < known {
            return
        }
        isDeferring = true
        if let existing = entriesByChatId[entry.chatId] {
            if let newSeq = entry.sequence, let oldSeq = existing.sequence, newSeq < oldSeq {
                return
            }
            entriesByChatId[entry.chatId] = entry
            return
        }
        if liveEvictedChats.contains(entry.chatId) {
            guard let newSeq = entry.sequence, let known = knownSequence, newSeq > known else {
                return
            }
            liveEvictedChats.remove(entry.chatId)
        }
        entriesByChatId[entry.chatId] = entry
        order.append(entry.chatId)
    }

    /// Evict any pending snapshot for `chatId` and mark `chatId` as superseded by a live
    /// turn event (or session close/delete) during the current scroll hold.
    /// Returns `true` when the caller should schedule a rest cleanup because deferral
    /// tracking became active.
    @discardableResult
    mutating func invalidate(chatId: String, whileScrollHolding: Bool) -> Bool {
        guard !chatId.isEmpty else { return false }
        guard isDeferring || whileScrollHolding else { return false }
        let wasTracking = hasPendingWork
        isDeferring = true
        entriesByChatId.removeValue(forKey: chatId)
        liveEvictedChats.insert(chatId)
        return !wasTracking
    }

    /// Clear all queued snapshots and eviction markers (session reset / page reload).
    mutating func reset() {
        entriesByChatId.removeAll()
        order.removeAll()
        liveEvictedChats.removeAll()
        isDeferring = false
    }

    /// Drain surviving snapshots in arrival order and end the current deferral window.
    mutating func drain() -> [Entry] {
        defer {
            entriesByChatId.removeAll()
            order.removeAll()
            liveEvictedChats.removeAll()
            isDeferring = false
        }
        guard !entriesByChatId.isEmpty else { return [] }
        var drained: [Entry] = []
        drained.reserveCapacity(entriesByChatId.count)
        for chatId in order {
            if let entry = entriesByChatId.removeValue(forKey: chatId) {
                drained.append(entry)
            }
        }
        return drained
    }
}
