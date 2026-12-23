import Foundation
import Observation

/// Follows `@Observable` values without a view, and says so only once no scroll is moving.
///
/// A view that reads live values in its body to call an `onChange` runs that body, and updates
/// the SwiftUI graph it sits in, on every change, however late the call itself waits. Home's
/// recent chats did that for each tool an agent ran: twice in one 5.2 ms frame of Peter's scroll
/// on the Duo (23 December 2026). Here a change costs one flag until the scroll rests; then the
/// values are read once, compared with the last ones reported, and followed again.
@MainActor
final class ScrollSafeObserver<Value: Equatable> {
    typealias Wait = @MainActor (_ key: String, _ work: @escaping () -> Void) -> Void

    private let key: String
    private let wait: Wait
    private var read: (() -> Value)?
    private var changed: ((_ old: Value, _ new: Value) -> Void)?
    private var last: Value?
    /// Observation has no way to stop following, so an earlier arming is told apart by number.
    private var arming: UInt = 0
    private var waiting = false

    /// - Parameter wait: runs work now, or once every scroll rests. Work under one key replaces
    ///   work waiting under it, so the key is made this observer's own.
    init(_ name: String, wait: @escaping Wait = { ChatSlideProbe.afterSlide($0, $1) }) {
        self.key = "\(name).\(UUID().uuidString.prefix(8))"
        self.wait = wait
    }

    var isRunning: Bool { read != nil }

    /// Not from a view's body: see `sourcesChanged`.
    func start(read: @escaping () -> Value, changed: @escaping (_ old: Value, _ new: Value) -> Void) {
        stop()
        self.read = read
        self.changed = changed
        last = follow()
    }

    func stop() {
        arming &+= 1
        read = nil
        changed = nil
        last = nil
        waiting = false
    }

    /// What `read` reads is no longer the same (other chats are shown). Safe from inside a
    /// view's body: an observation made there is added to the body's own, which would subscribe
    /// it to everything read here, so nothing is read until the next turn of the main queue.
    func sourcesChanged() {
        guard isRunning else { return }
        let arming = self.arming
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.settleWhenStill(arming) }
        }
    }

    private func follow() -> Value? {
        guard let read else { return nil }
        arming &+= 1
        let arming = self.arming
        return withObservationTracking(read) { [weak self] in
            // Told before the value is set, so it is read on the next turn at the earliest.
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.settleWhenStill(arming) }
            }
        }
    }

    private func settleWhenStill(_ arming: UInt) {
        guard arming == self.arming, !waiting else { return }
        waiting = true
        wait(key) { [weak self] in
            guard let self, arming == self.arming else { return }
            self.waiting = false
            let old = self.last
            let new = self.follow()
            self.last = new
            if let old, let new, old != new { self.changed?(old, new) }
        }
    }
}
