#if DEBUG
import Foundation

/// UIKit can report dragging/tracking alongside deceleration. Keep the flags
/// separately; the phase name must not turn that overlap into a finger-down claim.
struct ScrollHitchPhase {
    let tracking: Bool
    let dragging: Bool
    let decelerating: Bool

    static let rest = Self(tracking: false, dragging: false, decelerating: false)
    var isMoving: Bool { tracking || dragging || decelerating }
    var name: String {
        if decelerating { return "coast" }
        if dragging { return "drag" }
        return tracking ? "tracking" : "rest"
    }
}

/// Keep late-frame evidence until scrolling rests. Retention is bounded even if every
/// frame is late; the worst gap survives when it has fallen out of the recent window.
/// Recording only retains a line the scroll probe already formatted. It does no I/O.
struct ScrollHitchBuffer {
    struct Report {
        let entries: [PerfJournal.Entry]
        let total: Int
        var omitted: Int { total - entries.count }
    }

    private struct Sample {
        let sequence: Int
        let gapMs: Double
        let entry: PerfJournal.Entry
    }

    private var recent: [Sample?]
    private var next = 0
    private var total = 0
    private var worst: Sample?

    init(capacity: Int = 32) {
        precondition(capacity > 0)
        recent = Array(repeating: nil, count: capacity)
    }

    mutating func record(at time: Date, gapMs: Double, line: String) {
        total += 1
        let sample = Sample(sequence: total, gapMs: gapMs,
                            entry: PerfJournal.Entry(time: time, line: line))
        recent[next] = sample
        next = (next + 1) % recent.count
        if worst == nil || gapMs > worst!.gapMs { worst = sample }
    }

    mutating func reset() {
        for index in recent.indices { recent[index] = nil }
        next = 0
        total = 0
        worst = nil
    }

    mutating func finish() -> Report {
        var kept = recent.compactMap { $0 }
        if let worst, !kept.contains(where: { $0.sequence == worst.sequence }) {
            kept.append(worst)
        }
        kept.sort { $0.sequence < $1.sequence }
        let report = Report(entries: kept.map(\.entry), total: total)
        reset()
        return report
    }
}
#endif
