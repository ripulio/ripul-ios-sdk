import Foundation

/// Packets on their way that want an answer. Numbers only go up, so these are
/// in the order they were sent, and whoever asks wants the oldest of them, or
/// one by its number: what any of it costs doesn't grow with how many there
/// are. At 20 Mbit/s two thousand go out in a second.
struct LiveStreamDatagramFlight<Fragment> {
    struct Item {
        let packet: LiveStreamDatagramRate.Packet
        let fragments: [Fragment]
    }

    /// Given up for lost, and kept a while: an answer may still come (`answered`).
    private(set) var lost: [UInt64: Item] = [:]
    /// From number `base` on; nil for one that was answered, given up, or never wanted an answer.
    private var items: [Item?] = []
    private var base: UInt64 = 0
    /// Every item before this one is nil.
    private var start = 0
    /// Any packet of the last few hundred, those that want no answer too: an answer names the newest
    /// it has had, and the time since that went is the round trip.
    private var recent = [LiveStreamDatagramRate.Packet?](repeating: nil, count: 256)

    /// The oldest still without an answer.
    var oldest: Item? { start < items.count ? items[start] : nil }

    func packet(_ number: UInt64) -> LiveStreamDatagramRate.Packet? {
        recent[Int(number % 256)].flatMap { $0.number == number ? $0 : nil }
    }

    mutating func sent(_ packet: LiveStreamDatagramRate.Packet, fragments: [Fragment], wantsAnswer: Bool) {
        recent[Int(packet.number % 256)] = packet
        if items.isEmpty { base = packet.number }
        while base + UInt64(items.count) < packet.number { items.append(nil) }
        items.append(wantsAnswer ? Item(packet: packet, fragments: fragments) : nil)
        settle()
    }

    /// Takes out those the other end has had, `lost` ones apart, oldest first.
    mutating func answered(_ ranges: [ClosedRange<UInt64>]) -> (had: [Item], mistaken: [Item]) {
        var had: [Item] = []
        let end = base + UInt64(items.count)
        for range in ranges.reversed() {
            let lower = max(range.lowerBound, base + UInt64(start))
            guard range.upperBound >= lower, lower < end else { continue }
            for number in lower...min(range.upperBound, end - 1) {
                let index = Int(number - base)
                guard let item = items[index] else { continue }
                had.append(item)
                items[index] = nil
            }
        }
        settle()
        var mistaken: [Item] = []
        if !lost.isEmpty {
            for number in lost.keys.sorted() where ranges.contains(where: { $0.contains(number) }) {
                if let item = lost.removeValue(forKey: number) { mistaken.append(item) }
            }
        }
        return (had, mistaken)
    }

    /// Gives the oldest up for lost.
    mutating func giveUpOldest() {
        guard let item = oldest else { return }
        lost[item.packet.number] = item
        items[start] = nil
        settle()
    }

    /// Those still without an answer, oldest first, until `body` says that is enough.
    func forEach(_ body: (Item) -> Bool) {
        var index = start
        while index < items.count {
            if let item = items[index], !body(item) { return }
            index += 1
        }
    }

    /// Forgets lost ones from before `lostBefore`, and any from before `before`: an outage must not
    /// fill the memory.
    mutating func forget(before: TimeInterval, lostBefore: TimeInterval) {
        if !lost.isEmpty { lost = lost.filter { $0.value.packet.sent >= lostBefore } }
        while let item = oldest, item.packet.sent < before {
            items[start] = nil
            settle()
        }
    }

    private mutating func settle() {
        while start < items.count, items[start] == nil { start += 1 }
        guard start == items.count || start >= 1024 else { return }
        base += UInt64(start)
        items.removeFirst(start)
        start = 0
    }
}
