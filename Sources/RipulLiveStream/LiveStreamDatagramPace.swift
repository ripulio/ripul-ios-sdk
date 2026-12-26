import Foundation

/// How fast a burst may go out on a link with little room to hold one. What
/// comes faster than such a link goes is dropped there without anything having
/// waited, and so are the repairs while they come as fast: seven packets in ten
/// of a page of text sent at 100 Mbit/s into 20, and no picture ever whole.
///
/// Loss alone doesn't say whether the pace is to blame. So when much is lost a
/// slower one is tried, and kept if less is lost for it. If not, the loss is
/// the link's own, whatever it is given: the pace goes back, and as much loss
/// is let pass for a while.
///
/// Whole flights are judged: all that was on its way at one moment, once each
/// packet of it has arrived or been given up. The first packets of a burst
/// still find room, so half of one says nothing about the other half.
struct LiveStreamDatagramPace {
    /// No limit is known.
    static let none = Double.infinity
    static let least = 300_000.0
    /// More lost than this is worth a try.
    static let much = 0.10
    /// Less than this is as good as nothing.
    static let little = 0.05
    /// How long what was learnt about the link is believed.
    static let memory: TimeInterval = 20

    private(set) var limit = Self.none
    private var changedAt: TimeInterval = 0
    /// What became of the whole flights sent since the pace last changed.
    private var had = 0, lost = 0
    /// Packets from this one on went at today's pace.
    private var first: UInt64 = 0
    /// The last packet of the flight being watched, and what is known of it and of the one after.
    private var edge: UInt64?
    private var flight = (had: 0, lost: 0), following = (had: 0, lost: 0)
    /// A slower pace is being tried: the one before it, and what was lost at that.
    private var trial: (from: Double, share: Double)?
    /// The last pace that proved too fast, and the steps taken towards it since.
    private var failed: (pace: Double, at: TimeInterval)?
    private var steps = 0
    /// Loss that stayed the same at a slower pace.
    private var own: (share: Double, at: TimeInterval)?

    /// What became of one packet; `newest` is the last one sent by now.
    mutating func note(_ number: UInt64, arrived: Bool, newest: UInt64) {
        guard number >= first else { return }
        let edge = edge ?? newest
        self.edge = edge
        switch (number <= edge, arrived) {
        case (true, true): flight.had += 1
        case (true, false): flight.lost += 1
        case (false, true): following.had += 1
        case (false, false): following.lost += 1
        }
    }

    /// `asked` is the pace wanted, and `steady` what the pictures need on average, below which a pace
    /// is no longer a question of bursts. `oldest` is the first packet nothing is known of yet.
    mutating func judge(asked: Double, steady: Double, oldest: UInt64?, newest: UInt64, now: TimeInterval) {
        guard let edge, oldest.map({ $0 > edge }) ?? true else { return }
        had += flight.had
        lost += flight.lost
        flight = following
        following = (0, 0)
        self.edge = oldest == nil ? nil : newest
        let all = had + lost
        guard all >= 20 else { return }
        let share = Double(lost) / Double(all), pace = min(asked, limit)
        // The less is lost, the more it takes to tell it from chance.
        guard all >= (share > 0.5 ? 20 : share > 0.25 ? 40 : 60) else { return }
        if let trial {
            self.trial = nil
            guard share < 0.6 * trial.share || share < Self.little else {
                own = (share, now)
                return change(to: trial.from < asked ? trial.from : Self.none, newest: newest, now: now)
            }
            failed = (trial.from, now)
        }
        let usual = own.flatMap { now - $0.at < Self.memory ? $0.share : nil } ?? 0
        if share > max(Self.much, 1.5 * usual + Self.little) {
            // About what got through, if the pace was to blame.
            let next = max(pace * min(0.8, 1.1 * (1 - share)), share > 0.5 ? Self.least : max(Self.least, steady))
            if next < pace {
                trial = (pace, share)
                steps = 0
                return change(to: next, newest: newest, now: now)
            }
        } else if share < 1.2 * usual + Self.little, limit < Self.none {
            // Back up: quickly to near where it last failed, and slowly from there, though less and
            // less so: whatever was in the way may have gone.
            let isNear = failed.map { now - $0.at < Self.memory && limit * 1.25 > 0.8 * $0.pace } ?? false
            guard !isNear || now - changedAt >= 0.25 else { return }
            steps += isNear ? 1 : 0
            let step = isNear ? min(1.25, 1.025 + 0.005 * Double(steps)) : 1.25
            return change(to: limit < asked ? limit * step : Self.none, newest: newest, now: now)
        }
        had = 0
        lost = 0
    }

    private mutating func change(to next: Double, newest: UInt64, now: TimeInterval) {
        limit = next
        changedAt = now
        first = newest + 1
        edge = nil
        flight = (0, 0)
        following = (0, 0)
        had = 0
        lost = 0
    }
}
