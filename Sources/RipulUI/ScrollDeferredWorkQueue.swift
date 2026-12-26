import Foundation

/// Coalesces work that may wait until every scroll and slide has settled.
/// Independent of diagnostic display links: turning probes off cannot release work.
@MainActor
package final class ScrollDeferredWorkQueue {
    typealias Schedule = (TimeInterval, @escaping @MainActor () -> Void) -> (() -> Void)
    typealias YieldTurn = (@escaping @MainActor () -> Void) -> Void
    typealias DidFlush = ([String], TimeInterval, TimeInterval) -> Void

    private(set) var slideHeld = false
    private var scrolls: Set<String> = []
    private var pending: [String: () -> Void] = [:]
    private var waiters: [() -> Void] = []
    /// Remaining callbacks / waiters from a paced post-scroll flush that yielded
    /// to avoid blocking the main thread across multiple heavy callbacks at once.
    private var drainCallbacks: [(key: String, work: () -> Void)] = []
    private var drainWaiters: [() -> Void] = []
    private var drainScheduled = false
    private var cancelRest: (() -> Void)?
    private var cancelFallback: (() -> Void)?
    private var restGeneration: UInt = 0
    private var batchGeneration: UInt = 0
    private let restDelay: TimeInterval
    private let paceBudgetMs: Double
    private let schedule: Schedule
    private let yieldTurn: YieldTurn
    private let now: () -> TimeInterval
    private let didFlush: DidFlush?

    init(restDelay: TimeInterval = 0.4,
         paceBudgetMs: Double = 4.0,
         schedule: @escaping Schedule = { delay, action in
             let work = DispatchWorkItem { MainActor.assumeIsolated { action() } }
             DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
             return { work.cancel() }
         },
         yieldTurn: @escaping YieldTurn = { action in
             DispatchQueue.main.async { MainActor.assumeIsolated { action() } }
         },
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         didFlush: DidFlush? = nil) {
        self.restDelay = restDelay
        self.paceBudgetMs = paceBudgetMs
        self.schedule = schedule
        self.yieldTurn = yieldTurn
        self.now = now
        self.didFlush = didFlush
    }

    package var isHolding: Bool { slideHeld || !scrolls.isEmpty || cancelRest != nil }

    private var hasQueuedWork: Bool {
        !pending.isEmpty || !waiters.isEmpty || !drainCallbacks.isEmpty || !drainWaiters.isEmpty
    }

    /// True while a scroll view other than `key` is actively scrolling (e.g. Home
    /// scrolling while a chat host stays mounted in a split/Duo layout).
    func isHoldingScroll(otherThan key: String) -> Bool {
        scrolls.contains { $0 != key }
    }

    func beginSlide() {
        slideHeld = true
        cancelRestWait()
    }

    func endSlide() {
        slideHeld = false
        flushIfRested()
    }

    func holdForScroll(_ key: String, _ scrolling: Bool) {
        if scrolling {
            scrolls.insert(key)
            cancelRestWait()
        } else if scrolls.remove(key) != nil, scrolls.isEmpty, !slideHeld {
            // A new flick during this quiet interval keeps the batch held.
            cancelRestWait()
            let generation = restGeneration
            cancelRest = schedule(restDelay) { [weak self] in
                guard let self, self.restGeneration == generation else { return }
                self.cancelRest = nil
                self.flushIfRested()
            }
        }
    }

    package func enqueue(_ key: String, _ work: @escaping () -> Void) {
        guard isHolding || !drainCallbacks.isEmpty || !drainWaiters.isEmpty else { work(); return }
        let first = !hasQueuedWork
        // Drop any stale queued slice for the same coalescing key so only the latest runs.
        if !drainCallbacks.isEmpty {
            drainCallbacks.removeAll { $0.key == key }
        }
        pending[key] = work
        if first { scheduleFallback(after: 3, generation: batchGeneration) }
    }

    /// Runs `work` immediately when idle, or appends an unkeyed one-shot waiter
    /// drained when scrolling/sliding rests (so independent async waiters do not
    /// overwrite each other).
    func enqueueWaiter(_ work: @escaping () -> Void) {
        guard isHolding || !drainCallbacks.isEmpty || !drainWaiters.isEmpty else { work(); return }
        let first = !hasQueuedWork
        waiters.append(work)
        if first { scheduleFallback(after: 3, generation: batchGeneration) }
    }

    private func cancelRestWait() {
        restGeneration &+= 1
        cancelRest?()
        cancelRest = nil
    }

    private func scheduleFallback(after delay: TimeInterval, generation: UInt) {
        cancelFallback = schedule(delay) { [weak self] in
            guard let self, self.batchGeneration == generation, self.hasQueuedWork else { return }
            self.cancelFallback = nil
            // Elapsed time is not evidence that a gesture has ended. A long
            // coast, another scroll or the rest interval must all stay held.
            if self.isHolding {
                self.scheduleFallback(after: 0.5, generation: generation)
            } else {
                self.flushIfRested()
            }
        }
    }

    private func flushIfRested() {
        guard !isHolding, hasQueuedWork else { return }
        if !pending.isEmpty {
            for (key, work) in pending {
                drainCallbacks.removeAll { $0.key == key }
                drainCallbacks.append((key: key, work: work))
            }
            pending = [:]
        }
        if !waiters.isEmpty {
            drainWaiters.append(contentsOf: waiters)
            waiters = []
        }
        // Invalidate before executing callbacks: a callback may start a new
        // gesture and enqueue a new batch, which an old timer must not drain.
        batchGeneration &+= 1
        cancelFallback?()
        cancelFallback = nil
        drainNextSlice()
    }

    /// Drains deferred work in time-budgeted slices (`paceBudgetMs`) across runloop
    /// turns so a long scroll's accumulated work never locks the main thread in one
    /// monolithic 200+ ms stall, and pauses immediately if the user starts scrolling again.
    private func drainNextSlice() {
        drainScheduled = false
        guard !isHolding else { return }
        if !pending.isEmpty {
            for (key, work) in pending {
                drainCallbacks.removeAll { $0.key == key }
                drainCallbacks.append((key: key, work: work))
            }
            pending = [:]
        }
        if !waiters.isEmpty {
            drainWaiters.append(contentsOf: waiters)
            waiters = []
        }
        guard !drainCallbacks.isEmpty || !drainWaiters.isEmpty else { return }

        let started = now()
        var flushedKeys: [String] = []
        var ranCount = 0

        while !isHolding && (!drainCallbacks.isEmpty || !drainWaiters.isEmpty) {
            if ranCount > 0 && paceBudgetMs > 0 && (now() - started) * 1000 >= paceBudgetMs {
                break
            }
            if !drainCallbacks.isEmpty {
                let next = drainCallbacks.removeFirst()
                flushedKeys.append(next.key)
                next.work()
            } else {
                let waiter = drainWaiters.removeFirst()
                waiter()
            }
            ranCount += 1
        }

        if let didFlush, !flushedKeys.isEmpty {
            didFlush(flushedKeys.sorted(), started, (now() - started) * 1000)
        }

        if !isHolding && hasQueuedWork && !drainScheduled {
            drainScheduled = true
            yieldTurn { [weak self] in
                self?.drainNextSlice()
            }
        }
    }
}

/// Scroll-safe `UserDefaults` / `RipulSessionCache` writers that skip no-op
/// writes (preventing redundant `UserDefaults.didChangeNotification` fan-outs)
/// and defer actual writes until scrolling/sliding rests.
public enum ScrollDeferredDefaults {
    /// Writes `value` only when it differs from the currently stored string,
    /// deferring the actual `UserDefaults.set` / `removeObject` until idle.
    @MainActor
    public static func setIfChanged(
        _ value: String?,
        forKey key: String,
        in defaults: UserDefaults,
        deferKey: String? = nil
    ) {
        let current = defaults.string(forKey: key)
        guard current != value else { return }
        nonisolated(unsafe) let target = defaults
        let write = {
            if let value {
                if target.string(forKey: key) != value {
                    target.set(value, forKey: key)
                }
            } else if target.object(forKey: key) != nil {
                target.removeObject(forKey: key)
            }
        }
        if defaults === UserDefaults.standard {
            ChatSlideProbe.afterSlide(deferKey ?? "defaults.\(key)", write)
        } else {
            write()
        }
    }

    /// Writes `value` only when it differs from the currently stored Bool,
    /// deferring the actual `UserDefaults.set` until idle.
    @MainActor
    public static func setIfChanged(
        _ value: Bool,
        forKey key: String,
        in defaults: UserDefaults,
        deferKey: String? = nil
    ) {
        if let current = defaults.object(forKey: key) as? Bool, current == value { return }
        nonisolated(unsafe) let target = defaults
        let write = {
            if let current = target.object(forKey: key) as? Bool, current == value { return }
            target.set(value, forKey: key)
        }
        if defaults === UserDefaults.standard {
            ChatSlideProbe.afterSlide(deferKey ?? "defaults.\(key)", write)
        } else {
            write()
        }
    }

    /// Writes `value` to a `RipulSessionCache` only when it differs from the
    /// stored string, deferring until idle when backed by `UserDefaults.standard`.
    @MainActor
    public static func setIfChanged(
        _ value: String?,
        forKey key: String,
        in cache: RipulSessionCache,
        deferKey: String? = nil
    ) {
        let current = cache.object(forKey: key) as? String
        guard current != value else { return }
        nonisolated(unsafe) let target = cache
        let write = {
            if let value {
                if (target.object(forKey: key) as? String) != value {
                    target.set(value, forKey: key)
                }
            } else if target.object(forKey: key) != nil {
                target.removeObject(forKey: key)
            }
        }
        if cache.userDefaults === UserDefaults.standard {
            ChatSlideProbe.afterSlide(deferKey ?? "cache.\(key)", write)
        } else {
            write()
        }
    }

    /// Writes `value` to a `RipulSessionCache` only when it differs from the
    /// stored Bool, deferring until idle when backed by `UserDefaults.standard`.
    @MainActor
    public static func setIfChanged(
        _ value: Bool,
        forKey key: String,
        in cache: RipulSessionCache,
        deferKey: String? = nil
    ) {
        if let current = cache.object(forKey: key) as? Bool, current == value { return }
        nonisolated(unsafe) let target = cache
        let write = {
            if let current = target.object(forKey: key) as? Bool, current == value { return }
            target.set(value, forKey: key)
        }
        if cache.userDefaults === UserDefaults.standard {
            ChatSlideProbe.afterSlide(deferKey ?? "cache.\(key)", write)
        } else {
            write()
        }
    }

    /// Commits already-encoded `Data` to `defaults` on MainActor ONLY once no
    /// scroll or slide is active. Encode off-main first, then call this so a new
    /// flick starting mid-encode cannot be hit by `UserDefaults.didChangeNotification`.
    public static func writeEncodedDataWhenIdle(
        _ data: Data,
        forKey key: String,
        in defaults: UserDefaults,
        deferKey: String
    ) {
        guard defaults === UserDefaults.standard else {
            defaults.set(data, forKey: key)
            return
        }
        #if os(iOS)
        nonisolated(unsafe) let target = defaults
        let commit: @MainActor () -> Void = {
            ChatSlideProbe.afterSlide(deferKey) {
                target.set(data, forKey: key)
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated { commit() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { commit() } }
        }
        #else
        defaults.set(data, forKey: key)
        #endif
    }

    /// Commits already-encoded `Data` to `cache` ONLY once no scroll or slide is
    /// active (when `cache` is backed by `UserDefaults.standard` on iOS).
    /// Non-standard isolated test caches write synchronously.
    public static func writeEncodedDataWhenIdle(
        _ data: Data,
        forKey key: String,
        in cache: RipulSessionCache,
        deferKey: String,
        shouldCommit: (@Sendable () -> Bool)? = nil,
        completion: (@Sendable () -> Void)? = nil
    ) {
        guard cache.userDefaults === UserDefaults.standard else {
            if shouldCommit?() ?? true {
                cache.set(data, forKey: key)
            }
            completion?()
            return
        }
        #if os(iOS)
        nonisolated(unsafe) let target = cache
        let commit: @MainActor () -> Void = {
            ChatSlideProbe.afterSlide(deferKey) {
                if shouldCommit?() ?? true {
                    target.set(data, forKey: key)
                }
                completion?()
            }
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated { commit() }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { commit() } }
        }
        #else
        if shouldCommit?() ?? true {
            cache.set(data, forKey: key)
        }
        completion?()
        #endif
    }

    /// Internal test entry point using an injected `ScrollDeferredWorkQueue` so
    /// macOS unit tests verify diffing and mid-encode scroll deferral directly.
    @MainActor
    static func setIfChanged(
        _ value: String?,
        forKey key: String,
        in defaults: UserDefaults,
        queue: ScrollDeferredWorkQueue,
        deferKey: String? = nil
    ) {
        let current = defaults.string(forKey: key)
        guard current != value else { return }
        nonisolated(unsafe) let target = defaults
        queue.enqueue(deferKey ?? "defaults.\(key)") {
            if let value {
                if target.string(forKey: key) != value {
                    target.set(value, forKey: key)
                }
            } else if target.object(forKey: key) != nil {
                target.removeObject(forKey: key)
            }
        }
    }

    @MainActor
    static func writeEncodedData(
        _ data: Data,
        forKey key: String,
        in defaults: UserDefaults,
        queue: ScrollDeferredWorkQueue,
        deferKey: String
    ) {
        nonisolated(unsafe) let target = defaults
        queue.enqueue(deferKey) {
            target.set(data, forKey: key)
        }
    }
}
