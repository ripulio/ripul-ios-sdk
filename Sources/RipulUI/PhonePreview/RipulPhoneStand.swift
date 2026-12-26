import CoreGraphics
import SwiftUI

/// Where iOS stands what an app opens over everything: worked out for a phone that is a view in an app, which iOS knows nothing
/// of. The rules are iOS's own, measured on an iPhone 16 (iOS 27.0) and a closed iPhone Duo (iOS 27.1), and the figures are in
/// `RipulPhoneStandTests`.
package struct RipulPhoneStand: Equatable {
    /// The phone, in its own points.
    struct Screen: Equatable {
        var size: CGSize
        var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
        var isCompactWidth = true, isCompactHeight = false
        /// The top of a keyboard that is up over it.
        var keyboard: CGFloat?

        var whole: CGRect { CGRect(origin: .zero, size: size) }
        /// What the clock, the home bar and a keyboard leave.
        var clear: CGRect {
            let foot = min(size.height - bottom, keyboard ?? .infinity)
            return CGRect(x: left, y: top, width: max(0, size.width - left - right), height: max(0, foot - top))
        }
        /// A strip for the clock stands at its side, as on a Duo.
        var hasStrip: Bool { !isCompactHeight && (left > 0 || right > 0) }
    }

    /// How tall a sheet stands, as it says itself.
    enum Height: Equatable {
        case large, medium, points(CGFloat), fraction(CGFloat)

        /// What SwiftUI keeps to itself, as it tells a debugger. Nil when it says something else.
        init?(_ detent: PresentationDetent) {
            if detent == .large { self = .large; return }
            if detent == .medium { self = .medium; return }
            let said = String(reflecting: detent)
            for (kind, make) in [("height", Height.points), ("fraction", Height.fraction)] {
                guard let at = said.range(of: ".\(kind)("), let number = Double(said[at.upperBound...].prefix { $0.isNumber || $0 == "." }) else { continue }
                self = make(CGFloat(number))
                return
            }
            return nil
        }

        /// Of the room between the clock and the home bar.
        func points(of room: CGFloat) -> CGFloat {
            switch self {
            case .large: room
            case .medium: room * 0.56
            case .points(let points): min(points, room)
            case .fraction(let part): room * part
            }
        }
    }

    /// The side of what opened it that a pop-over is on.
    package enum Side: CaseIterable { case above, below, before, after }

    /// As it is drawn.
    var frame: CGRect
    /// Its corners, at the top and at the foot.
    var top: CGFloat = 0, foot: CGFloat = 0
    /// Laid out as wide as the screen and drawn this much smaller, which is how iOS keeps a floating sheet off the edges.
    var scale: CGFloat = 1
    /// Clear of the edges, and on glass.
    var floats = false
    /// Which side of what opened it, and where along that edge its arrow's point is. Nil for one with no arrow.
    var side: Side?
    var point: CGFloat = 0

    /// How far a pop-over's arrow stands out of it, and how wide it is where it starts.
    static let arrow: CGFloat = 13, arrowWidth: CGFloat = 38
    static let corner: CGFloat = 34
    /// How far off the edges a sheet floats.
    private static let gap: CGFloat = 8

    static func whole(on screen: Screen) -> Self { Self(frame: screen.whole) }

    /// `height` is nil for one that says nothing. `display` is the corner of the phone itself.
    static func sheet(on screen: Screen, height: Height?, display: CGFloat) -> Self {
        // On its side a phone gives a sheet all of its screen.
        if screen.isCompactHeight { return whole(on: screen) }
        let whole = screen.whole
        guard screen.isCompactWidth else {
            // Not measured: a card in the middle of a wide one.
            let size = CGSize(width: min(whole.width - 80, 580), height: min(whole.height - screen.top - screen.bottom - 40, 700))
            return Self(frame: CGRect(x: (whole.width - size.width) / 2, y: (whole.height - size.height) / 2, width: size.width, height: size.height), top: 38, foot: 38)
        }
        let top = screen.hasStrip ? max(screen.top, gap) : screen.top, side = screen.hasStrip ? gap : 0
        let room = whole.height - top - screen.bottom, part = (height ?? .large).points(of: room)
        guard part < room - 1 else {
            return Self(frame: CGRect(x: side, y: top, width: whole.width - 2 * side, height: whole.height - top), top: 38)
        }
        let scale = screen.hasStrip ? 1 : (whole.width - 2 * gap) / whole.width, tall = (part + screen.bottom) * scale
        return Self(frame: CGRect(x: gap, y: whole.height - gap - tall, width: whole.width - 2 * gap, height: tall),
                    top: 38, foot: max(38, display - gap), scale: scale, floats: true)
    }

    static func alert(on screen: Screen, size: CGSize) -> Self {
        let clear = screen.clear
        return Self(frame: CGRect(x: clear.midX - size.width / 2, y: clear.midY - size.height / 2, width: size.width, height: size.height), top: corner, foot: corner)
    }

    /// `size` is its contents', without the arrow. The first of `sides` that has room for it is taken. With room on none, the
    /// roomier of over and under is, and it is as tall as that leaves; and with next to none it is in the middle of what opened
    /// it, with no arrow: a question asked by a whole page.
    static func popover(on screen: Screen, size: CGSize, from opener: CGRect, sides: [Side] = Side.allCases) -> Self {
        let clear = screen.clear, amid = opener.intersection(clear).isEmpty ? clear : opener.intersection(clear)
        let left = max(clear.minX, 10), right = min(clear.maxX, screen.size.width - 10)
        let above = opener.minY - clear.minY - arrow, below = clear.maxY - opener.maxY - arrow
        func along(_ middle: CGFloat, _ length: CGFloat, _ least: CGFloat, _ most: CGFloat) -> CGFloat { max(least, min(middle - length / 2, most - length)) }
        func stand(_ side: Side, _ size: CGSize) -> Self {
            var one: Self
            switch side {
            case .above, .below:
                let x = along(amid.midX, size.width, left, right)
                one = Self(frame: CGRect(x: x, y: side == .above ? opener.minY - arrow - size.height : opener.maxY, width: size.width, height: size.height + arrow))
                one.point = amid.midX - x
            case .before, .after:
                let y = along(amid.midY, size.height, clear.minY, clear.maxY)
                one = Self(frame: CGRect(x: side == .before ? opener.minX - arrow - size.width : opener.maxX, y: y, width: size.width + arrow, height: size.height))
                one.point = amid.midY - y
            }
            (one.top, one.foot, one.side) = (corner, corner, side)
            return one
        }
        // An arrow comes out of a straight edge, and not of a corner. Where it can't, another side is looked for.
        func reaches(_ one: Self) -> Bool {
            let length = one.side == .above || one.side == .below ? one.frame.width : one.frame.height
            return one.point >= corner + arrowWidth / 2 - 4 && one.point <= length - corner - arrowWidth / 2 + 4
        }
        for side in sides {
            let fits = switch side {
            case .above: above >= size.height
            case .below: below >= size.height
            case .before: opener.minX - arrow - left >= size.width
            case .after: right - opener.maxX - arrow >= size.width
            }
            let one = stand(side, size)
            if fits, sides.count == 1 || reaches(one) { return one }
        }
        let most = max(above, below)
        if most >= 120, sides.contains(where: { $0 == .above || $0 == .below }) {
            return stand(above > below ? .above : .below, CGSize(width: size.width, height: min(size.height, most)))
        }
        return Self(frame: CGRect(x: along(amid.midX, size.width, left, right), y: along(amid.midY, size.height, clear.minY, clear.maxY), width: size.width, height: size.height), top: corner, foot: corner)
    }
}
