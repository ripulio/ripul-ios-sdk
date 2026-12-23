import Foundation
import CoreGraphics

/// Where the native chat's visible top goes: the one owner of its scroll offset,
/// as pure arithmetic (8 November 2026).
///
/// Before it, eight places wrote the chat's offset, each on its own signal: the
/// entry hold, the follow glide, the reading-row correction, the keyboard, band
/// growth, stuck-layout recovery, jumps and restoration. A screenshot card landing
/// above a following chat was corrected twice (once by the entry hold on the new
/// content size, again by the row correction on the live offset) and the chat
/// "nods a few times" (Peter, on his Duo). The plan and the evidence are in
/// `docs/plans/native-chat-viewport-owner.md`.
///
/// The list (`NativeChatListScroller`) hands every committed layout to `commit`,
/// which answers the offset to apply in that same layout pass, and asks `advance`
/// for the next glide step each frame. Nothing else writes the offset; UIKit's own
/// finger, coast and bounce move it, and `noteManualOffset` tells the model.
///
/// The rules:
/// - Content that changes above the reference row moves the offset by exactly its
///   translation, so nothing on screen moves. Following, the reference is the newest
///   row present before and after; reading, the row being read; under a finger, the
///   first row on screen.
/// - Following, only growth below that row (a new row, a streaming or resizing tail
///   row) and a change of the clearance below the rows (the keyboard, the composer)
///   become distance to glide. A glide in flight keeps its lag and speed through a
///   history change: the change neither adds to it nor consumes it.
/// - Entering, the chat sits at its end on every commit, without a glide.
/// - A chat shorter than the screen rests at its end too, just above the composer, when the
///   layout says so (`Geometry.restAtEnd`): a row added to it is distance to glide, as in a
///   long chat. A new chat's first messages come up from under the composer (`rise`).
/// - Each layout is consumed once: committing the same geometry again moves nothing.
///   An intent set since (the end at once, a row to hold) is placed by that commit.
struct NativeChatViewport: Equatable {
    enum Intent: Equatable {
        /// Just entered: at the end on every commit, no glide, until a touch or `enterUntil`.
        case entering
        /// At the end and staying there; new tail content glides in.
        case following
        /// A row held at a place on screen: `screenOffset` is its top less the offset.
        case reading(rowID: String, screenOffset: CGFloat)
        /// A finger or a coast moves the chat; the first row on screen holds still
        /// through layout changes, and the offset is UIKit's.
        case manual
    }

    /// One committed layout, in the scroll view's content coordinates.
    struct Geometry: Equatable {
        /// Row ids top to bottom, each id's place among them, and each row's top in the
        /// same order. The list builds `order` and `index` again only when its rows
        /// change and shares them between layouts, so a measured row makes only
        /// `topList` anew. Until 11 November 2026 the tops were a dictionary by id,
        /// rebuilt for every row whenever one was measured: 1-2.6 ms a layout at 640
        /// rows on an iPhone 17 Pro Max.
        private(set) var order: [String] = []
        private(set) var index: [String: Int] = [:]
        private(set) var topList: [CGFloat] = []
        var contentHeight: CGFloat = 0
        var viewportHeight: CGFloat = 0
        /// Space above the first row and below the last that scrolls with the content:
        /// the bar's clearance and the composer's.
        var topInset: CGFloat = 0
        var bottomInset: CGFloat = 0

        /// The largest offset: the last row resting above the bottom clearance.
        var end: CGFloat { max(-topInset, contentHeight + bottomInset - viewportHeight) }
        var start: CGFloat { -topInset }

        /// A chat shorter than the screen rests on the bottom clearance (`restAtEnd`).
        private(set) var restsAtEnd = false
        /// All of the chat is on screen: it has one resting place, and none to read at.
        var fits: Bool { end <= start + 0.5 }
        /// Where a new chat's first messages come up from: the first row just under the bottom
        /// clearance, out of sight behind the composer.
        var below: CGFloat {
            guard restsAtEnd, let first = topList.first else { return start }
            return min(start, first + bottomInset - viewportHeight)
        }
        /// The lowest a chat following its end may be: its first row at the bottom edge of the
        /// screen. Not `below`, which rises with the keyboard: a short chat was thrown up by it.
        var floor: CGFloat {
            guard restsAtEnd, let first = topList.first else { return start }
            return min(start, first - viewportHeight)
        }

        init() {}

        /// Rests content shorter than the screen on the bottom clearance rather than under the
        /// bar: the room left over goes above the first row. The rows keep their places in the
        /// content, so only the offset moves as the chat grows into that room and past it.
        mutating func restAtEnd() {
            restsAtEnd = true
            topInset = max(topInset, viewportHeight - contentHeight - bottomInset)
        }

        /// Rows `order`, each id's place in it (`index`), and their tops in that order.
        init(order: [String], index: [String: Int], tops: [CGFloat]) {
            assert(order.count == tops.count && index.count == order.count, "a top and a place for every row")
            self.order = order
            self.index = index
            topList = tops
        }

        /// A row below the others.
        mutating func append(_ id: String, top: CGFloat) {
            index[id] = order.count
            order.append(id)
            topList.append(top)
        }

        /// The top of the row `id`, nil when it is not in this layout.
        func top(of id: String) -> CGFloat? { index[id].map { topList[$0] } }

        /// Each row's top by id, as `geometry.tops[id]`.
        var tops: Tops { Tops(geometry: self) }

        struct Tops {
            fileprivate let geometry: Geometry
            subscript(id: String) -> CGFloat? { geometry.top(of: id) }
        }

        /// The row on screen at `offset`: the last whose top is at or above it, else the
        /// first, with its top. A binary search: it runs on every frame of a scroll.
        func firstVisible(at offset: CGFloat) -> (id: String, top: CGFloat)? {
            guard !order.isEmpty else { return nil }
            var low = 0
            var high = topList.count
            while low < high {
                let mid = (low + high) / 2
                if topList[mid] <= offset { low = mid + 1 } else { high = mid }
            }
            let at = max(0, low - 1)
            return (order[at], topList[at])
        }
    }

    /// Spring rates for the follow glide, in radians a second. A sent message settles in
    /// about a third of a second; coming down to an end that rose (the keyboard going
    /// down), about 0.2 s, the keyboard's own.
    static let followSpring: Double = 16
    static let followSpringDown: Double = 30

    private(set) var intent: Intent = .entering
    /// The offset the model last decided or heard of.
    private(set) var offset: CGFloat = 0
    /// The last committed layout.
    private(set) var geometry: Geometry?
    /// The glide's speed toward the end, points a second.
    private(set) var velocity: CGFloat = 0
    /// Until when an entry holds the chat at its end (seconds, the caller's clock).
    private(set) var enterUntil: Double = 0
    /// Until when glides use the stiffer spring: the keyboard or composer is moving.
    private(set) var stiffUntil: Double = 0
    /// `follow(instantly:)` asked for the end: the next commit goes there.
    private var jumpToEnd = false
    /// The entry has been laid out at the chat's end at least once.
    private(set) var entryPlaced = true
    /// `rise()`: commits hold the chat below the composer until the glide's first step.
    private var rising = false

    /// Distance from the end: positive while the end is below the screen.
    var lag: CGFloat { (geometry?.end ?? offset) - offset }
    var isFollowing: Bool { intent == .entering || intent == .following }
    var isGliding: Bool { intent == .following && abs(lag) > 0.5 }

    // MARK: Intents

    /// A chat was entered: hold it at its end for `seconds`.
    mutating func enter(now: Double, seconds: Double = 3) {
        intent = .entering
        enterUntil = now + seconds
        velocity = 0
        entryPlaced = false
        rising = false
        if let geometry { offset = geometry.end }
    }

    /// The first messages of a new chat landed in it, empty until now: they come up from under
    /// the composer, and what follows glides, rather than being placed at the end for the rest
    /// of the entry.
    mutating func rise() {
        intent = .following
        enterUntil = 0
        velocity = 0
        jumpToEnd = false
        rising = true
    }

    /// Go to the end and stay there; `instantly` jumps instead of gliding.
    mutating func follow(instantly: Bool = false) {
        if intent != .entering { intent = .following }
        if instantly {
            jumpToEnd = true
            velocity = 0
            rising = false
        }
    }

    /// Hold `rowID` where it is now on screen (or `screenOffset` below the visible top).
    mutating func read(rowID: String, screenOffset: CGFloat? = nil) {
        let top = geometry?.top(of: rowID) ?? offset
        intent = .reading(rowID: rowID, screenOffset: screenOffset ?? (top - offset))
        velocity = 0
        rising = false
    }

    /// A finger took the chat, or it coasts: the offset is UIKit's until `settle`.
    mutating func beginManual() {
        intent = .manual
        velocity = 0
        enterUntil = 0
        rising = false
    }

    /// UIKit moved the offset (a finger, a coast, a bounce).
    mutating func noteManualOffset(_ offset: CGFloat) {
        self.offset = offset
    }

    /// The finger and any coast are done: follow when within `pinDistance` of the end or with
    /// all of the chat on screen, else read the first row on screen.
    mutating func settle(pinDistance: CGFloat = 32) {
        guard let geometry else { intent = .following; return }
        if geometry.end - offset <= pinDistance || geometry.fits {
            intent = .following
        } else if let row = geometry.firstVisible(at: offset) {
            intent = .reading(rowID: row.id, screenOffset: row.top - offset)
        }
        velocity = 0
    }

    /// The keyboard or the composer is moving: glides take the stiffer spring for a moment.
    mutating func clearanceMoving(now: Double, seconds: Double = 0.45) {
        stiffUntil = max(stiffUntil, now + seconds)
    }

    // MARK: Layout

    /// A layout was committed, or the same one again after an intent changed. Returns
    /// the offset to apply in the same pass. Entering and reading place the chat by
    /// their own rule on every commit; following and manual carry the live offset by
    /// the reference row's translation, which is nothing when the layout is the same.
    mutating func commit(_ new: Geometry, liveOffset: CGFloat, now: Double, pixel: CGFloat = 0) -> CGFloat {
        // UIKit keeps the offset on whole pixels, so what the list wrote comes back rounded.
        // Within a pixel of the model's own offset, the live offset is the model's: a glide's
        // steps of less than half a pixel then add up. Read back rounded each pass, they were
        // taken back, and a glide within about a point of the end stepped in place for good
        // (Peter's Duo, 12 November 2026: lag 0.7 pt, velocity 5 pt/s, some 22 frames a second
        // for minutes, holding the chat list's updates as if the chat were being scrolled).
        let liveOffset = geometry != nil && abs(liveOffset - offset) < pixel ? offset : liveOffset
        var jump = jumpToEnd
        if intent == .entering, now >= enterUntil {
            intent = .following
            // An entry not laid out in time (its chat hidden, the phone busy) still opens at its
            // end: the live offset is the last chat's, and gliding from it could bring a short
            // chat down from above.
            if !entryPlaced { jump = true }
        }
        jumpToEnd = false
        if isFollowing { entryPlaced = true }
        if rising, !new.order.isEmpty {
            geometry = new
            offset = new.below
            return offset
        }
        guard let old = geometry else {
            geometry = new
            offset = isFollowing ? new.end : clamp(liveOffset, in: new)
            return offset
        }
        geometry = new
        switch intent {
        case .entering:
            offset = new.end
            velocity = 0
        case .following:
            if jump {
                offset = new.end
                velocity = 0
            } else if old == new {
                offset = liveOffset
            } else {
                offset = clampForFollow(liveOffset + translation(of: Self.newestSurvivor(old, new), old, new), in: new)
            }
        case .reading(let rowID, let screenOffset):
            if let top = new.top(of: rowID) {
                offset = clamp(top - screenOffset, in: new)
            } else if let survivor = Self.nearestSurvivor(of: rowID, old, new) {
                // The row went: hold the nearest row that stayed, as it was on screen.
                let next = clamp(liveOffset + translation(of: survivor, old, new), in: new)
                intent = .reading(rowID: survivor, screenOffset: (new.top(of: survivor) ?? next) - next)
                offset = next
            } else {
                offset = clamp(liveOffset, in: new)
            }
        case .manual:
            if old == new {
                offset = liveOffset
            } else {
                let row = old.firstVisible(at: liveOffset)?.id
                offset = liveOffset + translation(of: row, old, new)
            }
        }
        return offset
    }

    /// The next glide step after `dt` seconds, or nil when there is nothing to glide.
    mutating func advance(by dt: Double, now: Double) -> CGFloat? {
        guard intent == .following, let geometry, dt > 0 else { return nil }
        rising = false
        let target = geometry.end
        let away = target - offset
        if abs(away) <= 0.5 && abs(velocity) < 1 {
            if away != 0 { offset = target }
            velocity = 0
            return away != 0 ? offset : nil
        }
        // A critically damped spring toward the end; its speed carries over as the end moves.
        let omega = (away < 0 || now < stiffUntil) ? Self.followSpringDown : Self.followSpring
        let x0 = Double(-away)
        let v0 = Double(velocity)
        let decay = exp(-omega * dt)
        let x = (x0 + (v0 + omega * x0) * dt) * decay
        let v = (v0 - omega * (v0 + omega * x0) * dt) * decay
        let nextAway = CGFloat(-x)
        // Stop at the end rather than pass it, from either side.
        let arrived = abs(nextAway) <= 0.5 || (away < 0) != (nextAway < 0)
        offset = arrived ? target : target - nextAway
        velocity = arrived ? 0 : CGFloat(v)
        return offset
    }

    // MARK: Helpers

    /// How far `rowID` moved between the layouts (0 when it isn't in both).
    private func translation(of rowID: String?, _ old: Geometry, _ new: Geometry) -> CGFloat {
        guard let rowID, let before = old.top(of: rowID), let after = new.top(of: rowID) else { return 0 }
        return after - before
    }

    /// Following, the reference: the newest row present before and after.
    static func newestSurvivor(_ old: Geometry, _ new: Geometry) -> String? {
        old.order.last(where: { new.index[$0] != nil })
    }

    /// The row that stayed nearest to `rowID` in the old order, looking up then down.
    static func nearestSurvivor(of rowID: String, _ old: Geometry, _ new: Geometry) -> String? {
        guard let index = old.index[rowID] else { return newestSurvivor(old, new) }
        for i in stride(from: index - 1, through: 0, by: -1) where new.index[old.order[i]] != nil { return old.order[i] }
        for i in index + 1..<old.order.count where new.index[old.order[i]] != nil { return old.order[i] }
        return nil
    }

    private func clamp(_ value: CGFloat, in geometry: Geometry) -> CGFloat {
        min(max(value, geometry.start), max(geometry.start, geometry.end))
    }

    /// Following, the offset may sit past the end while the end rises (the keyboard
    /// going down, the composer shrinking): the glide brings it down. Never above the
    /// start, or in a chat that rests at its end its floor, for a row added there to glide
    /// up and the keyboard to lift it; and never more than a screen and a quarter past the end.
    private func clampForFollow(_ value: CGFloat, in geometry: Geometry) -> CGFloat {
        let ceiling = geometry.end + geometry.viewportHeight * 1.25
        return min(max(value, geometry.floor), ceiling)
    }
}
