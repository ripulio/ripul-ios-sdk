import Foundation

/// Estimates capacity from changes in transit time, so the two clocks need
/// not agree. All times are seconds on a monotonic clock supplied by the caller.
///
/// A queue that stands somewhere on the way is the sign to go slower: even the
/// quickest of the packets sent in a tenth of a second has waited. A few that
/// were late say nothing, since a radio looks away for a moment and a busy Mac
/// wakes late. What the link delivers while it has a queue, if that is less than it
/// is given, is what it carries: at any other time the pace is the source's
/// own. Loss alone says less. A radio loses a few in a hundred at any rate,
/// which spare pieces make good, so only heavy loss is taken for a link with
/// no room.
public final class LiveStreamDatagramRate {
    public struct Packet {
        public let number: UInt64
        public let bytes: Int
        public let sent: TimeInterval
        /// Bytes sent up to the end of this one, ever.
        public let total: UInt64
        public init(number: UInt64, bytes: Int, sent: TimeInterval, total: UInt64) {
            self.number = number; self.bytes = bytes; self.sent = sent; self.total = total
        }
    }

    public struct Acknowledgement {
        /// The newest packet the other end has had, named for the first time.
        public let largest: Packet
        /// When that arrived, by the other end's clock, and all it has had by now.
        public let arrivedMicros: UInt64
        public let totalBytes: UInt64
        public let lastDelivered: UInt64?
        public init(largest: Packet, arrivedMicros: UInt64, totalBytes: UInt64, lastDelivered: UInt64?) {
            self.largest = largest; self.arrivedMicros = arrivedMicros
            self.totalBytes = totalBytes; self.lastDelivered = lastDelivered
        }
    }

    /// Packets have all waited longer than this: go slower.
    static let congested: TimeInterval = 0.040
    /// All of those sent in this long, or the last three.
    static let lasting: TimeInterval = 0.100
    /// They wait no longer than this: there may be room for more.
    static let clear: TimeInterval = 0.020
    static let heavyLoss = 0.10
    /// Loss up to here may be the link's own, whatever it is given.
    static let commonLoss = 0.05
    /// How long the quickest crossing is remembered, for a route that changes.
    static let window = 15
    /// How long what the link carried is taken for what it carries.
    static let memory: TimeInterval = 15

    public let floor: Double
    public var ceiling: Double { didSet { ceiling = max(floor, ceiling.isFinite ? ceiling : floor); target = min(target, ceiling) } }
    public private(set) var target: Double
    /// How long the quickest packet of late has waited on the way.
    public private(set) var queueing: TimeInterval = 0
    /// What the link delivered while it had more to deliver, bits a second; 0 until it has had.
    public private(set) var capacity: Double = 0
    private var measuredAt: TimeInterval = 0
    /// The quickest crossing in each of the last seconds.
    private var quickest: [(second: Int, delay: TimeInterval)] = []
    private var recent: [(sent: TimeInterval, delay: TimeInterval)] = []
    private var measurement: (arrived: Double, bytes: UInt64, waited: Bool, last: Packet)?
    private var lastAdjustment: TimeInterval?
    private var lastCut: TimeInterval?

    public init(initialBitsPerSecond: Double, ceilingBitsPerSecond: Double, floorBitsPerSecond: Double = 300_000) {
        floor = max(1, floorBitsPerSecond.isFinite ? floorBitsPerSecond : 300_000)
        ceiling = max(floor, ceilingBitsPerSecond.isFinite ? ceilingBitsPerSecond : floor)
        target = min(ceiling, max(floor, initialBitsPerSecond.isFinite ? initialBitsPerSecond : floor))
    }

    /// What the link is known to carry, while that is recent.
    public func known(now: TimeInterval) -> Double? { capacity > 0 && now - measuredAt < Self.memory ? capacity : nil }

    /// Something else has shown the link to carry this much: a burst that crossed it in a known time.
    public func raise(to bitsPerSecond: Double) {
        guard bitsPerSecond.isFinite else { return }
        target = min(ceiling, max(target, bitsPerSecond))
    }

    /// Loss is the link's fraction over the last second. While the picture is `resting` the link is
    /// measured but the target stays: what goes out then is a burst, sent to fill the link, and the
    /// queue it makes is its own.
    public func acknowledged(_ acknowledgement: Acknowledgement, now: TimeInterval,
                             lossFraction: Double, moving: Bool, resting: Bool = false) {
        guard now.isFinite else { return }
        let largest = acknowledgement.largest, arrived = Double(acknowledgement.arrivedMicros) / 1_000_000
        noteCrossing(arrived - largest.sent, sent: largest.sent, now: now)
        measure(arrived: arrived, bytes: acknowledgement.totalBytes, last: largest, now: now)
        let elapsed = now - (lastAdjustment ?? now)
        if lastAdjustment == nil { lastAdjustment = now }
        if resting {
            lastAdjustment = now
            return
        }
        if queueing > Self.congested || lossFraction > Self.heavyLoss {
            cut(now: now)
            lastAdjustment = now
        } else if moving, queueing < Self.clear, lossFraction < Self.commonLoss {
            guard elapsed >= 0.3 else { return }
            target = min(ceiling, target * growth(over: elapsed, lossFraction: lossFraction, now: now))
            lastAdjustment = now
        } else {
            lastAdjustment = now
        }
    }

    private func noteCrossing(_ delay: TimeInterval, sent: TimeInterval, now: TimeInterval) {
        let second = Int(now)
        if let last = quickest.last, last.second == second {
            quickest[quickest.count - 1].delay = min(last.delay, delay)
        } else {
            quickest.append((second, delay))
            quickest.removeAll { second - $0.second > Self.window }
        }
        recent.append((sent, delay))
        while recent.count > 3, sent - recent[0].sent > Self.lasting { recent.removeFirst() }
        let least = recent.reduce(delay) { min($0, $1.delay) }
        queueing = max(0, least - quickest.reduce(least) { min($0, $1.delay) })
    }

    /// Between two arrivals that had both waited, the link was at work. If less came in that time than
    /// went out, that is its own pace; if not, it carries at least as much.
    private func measure(arrived: Double, bytes: UInt64, last: Packet, now: TimeInterval) {
        let waited = queueing > Self.clear
        guard let previous = measurement, arrived > previous.arrived, bytes >= previous.bytes else {
            if measurement == nil { measurement = (arrived, bytes, waited, last) }
            return
        }
        let elapsed = arrived - previous.arrived
        guard elapsed >= 0.2 else { return }
        if waited, previous.waited, last.sent > previous.last.sent, last.total > previous.last.total {
            let sample = Double(bytes - previous.bytes) * 8 / elapsed
            let given = Double(last.total - previous.last.total) * 8 / (last.sent - previous.last.sent)
            let isFresh = capacity > 0 && now - measuredAt < 1
            if given > sample * 1.1 {
                capacity = isFresh ? 0.5 * sample + 0.5 * capacity : sample
                measuredAt = now
            } else if isFresh {
                capacity = max(capacity, sample)
                measuredAt = now
            }
        }
        measurement = (arrived, bytes, waited, last)
    }

    /// Once per 0.3 s, so that one queue isn't counted once for each packet that waited in it; at once
    /// when the link turns out to carry much less than it is given. A queue takes time to go, and
    /// going far below what the link carries while it does would only waste it.
    private func cut(now: TimeInterval) {
        let knows = capacity > 0 && now - measuredAt < 1
        let sinceCut = lastCut.map { now - $0 } ?? .infinity
        guard sinceCut >= 0.3 || (knows && capacity < target * 0.6) else { return }
        var next = target * 0.85
        if knows, queueing > Self.congested { next = max(min(next, capacity * 0.85), min(target, capacity * 0.6)) }
        target = max(floor, next)
        lastCut = now
    }

    /// Quick until the first cut, and back up to most of what the link is known to carry; past that
    /// slowly, and then faster the longer nothing has stood in the way. In between when some is lost
    /// and nothing has ever waited, which leaves open whether the link is full.
    private func growth(over elapsed: TimeInterval, lossFraction: Double, now: TimeInterval) -> Double {
        let clean = lossFraction < 0.02
        guard let lastCut, capacity > 0 else { return pow(1.25, clean && lastCut == nil ? elapsed / 0.3 : elapsed) }
        if clean, let known = known(now: now), target < known * 0.8 { return min(pow(1.25, elapsed / 0.3), known * 0.8 / target) }
        return pow(1.08, elapsed * max(1, (now - lastCut) / 4))
    }
}
