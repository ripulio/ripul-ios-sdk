import CoreGraphics
import Foundation

/// An iPhone's screen as a site's page meets it: points, safe areas and corners. Read from each
/// model's own simulator, not from memory (docs/cms-phone-preview.md says how to read a new one).
public struct RipulPhone: Identifiable, Hashable, Sendable {
    public struct Insets: Hashable, Sendable {
        public var top, left, bottom, right: CGFloat
        public init(_ top: CGFloat, _ left: CGFloat, _ bottom: CGFloat, _ right: CGFloat) {
            (self.top, self.left, self.bottom, self.right) = (top, left, bottom, right)
        }
    }

    /// What sits in the screen at the top of an upright phone.
    public enum Cutout: Hashable, Sendable { case none, notch, island }

    public let id: String
    public let name: String
    /// For a row of them side by side.
    public let shortName: String
    /// Upright, in points.
    public let width: CGFloat
    public let height: CGFloat
    public let upright: Insets
    /// Turned on its side, with the camera on the left.
    public let turned: Insets
    public let corner: CGFloat
    public let cutout: Cutout
    /// A phone wide enough on its side for a regular-width layout, as the largest ones are.
    public let isWideTurned: Bool

    /// Smallest first, as a list of sizes to try reads best.
    public static let all: [RipulPhone] = [
        .init(id: "iphone-se", name: "iPhone SE", shortName: "SE", width: 375, height: 667,
              upright: .init(20, 0, 0, 0), turned: .init(0, 0, 0, 0), corner: 0, cutout: .none, isWideTurned: false),
        .init(id: "iphone-17e", name: "iPhone 17e", shortName: "17e", width: 390, height: 844,
              upright: .init(47, 0, 34, 0), turned: .init(0, 47, 20, 47), corner: 47.33, cutout: .notch, isWideTurned: false),
        .init(id: "iphone-16", name: "iPhone 16", shortName: "16", width: 393, height: 852,
              upright: .init(59, 0, 34, 0), turned: .init(0, 59, 20, 59), corner: 55, cutout: .island, isWideTurned: false),
        .init(id: "iphone-17", name: "iPhone 17", shortName: "17", width: 402, height: 874,
              upright: .init(62, 0, 34, 0), turned: .init(0, 62, 20, 62), corner: 62, cutout: .island, isWideTurned: false),
        .init(id: "iphone-air", name: "iPhone Air", shortName: "Air", width: 420, height: 912,
              upright: .init(68, 0, 34, 0), turned: .init(0, 68, 20, 68), corner: 62, cutout: .island, isWideTurned: true),
        .init(id: "iphone-17-pro-max", name: "iPhone 17 Pro Max", shortName: "Pro Max", width: 440, height: 956,
              upright: .init(62, 0, 34, 0), turned: .init(0, 62, 20, 62), corner: 62, cutout: .island, isWideTurned: true),
    ]

    public static let standard = all.first { $0.id == "iphone-17" } ?? all[0]
}

/// The phone being shown: a model, turned or not, or a size dragged by hand.
public struct RipulPhoneSetup: Hashable, Sendable {
    public var phone: RipulPhone
    public var isTurned = false
    /// A size of the person's own. It keeps the model's safe areas and corners.
    public var custom: CGSize?

    public init(phone: RipulPhone = .standard, isTurned: Bool = false, custom: CGSize? = nil) {
        self.phone = phone
        self.isTurned = isTurned
        self.custom = custom
    }

    /// What a drag may make: narrower than any iPhone sold, wider than the widest.
    public static let widths: ClosedRange<CGFloat> = 280...1000
    public static let heights: ClosedRange<CGFloat> = 320...1100

    public var size: CGSize {
        custom ?? (isTurned ? CGSize(width: phone.height, height: phone.width) : CGSize(width: phone.width, height: phone.height))
    }

    public var insets: RipulPhone.Insets { isTurned ? phone.turned : phone.upright }

    /// iOS's rule for an iPhone: compact across unless a large one is on its side, and compact
    /// down only on its side.
    public var isCompactWidth: Bool { !(isTurned && phone.isWideTurned) }
    public var isCompactHeight: Bool { isTurned }

    /// iOS's side margin for a page: wider on the phones 414 points across and more.
    public var margin: CGFloat { min(size.width, size.height) >= 414 ? 20 : 16 }

    /// The same phone at a size dragged to, kept to whole points and within reach.
    public func resized(to size: CGSize) -> RipulPhoneSetup {
        var next = self
        next.custom = CGSize(width: min(max(size.width, Self.widths.lowerBound), Self.widths.upperBound).rounded(),
                             height: min(max(size.height, Self.heights.lowerBound), Self.heights.upperBound).rounded())
        return next
    }

    /// How much smaller to draw it so it fits, never larger than life.
    public func scale(fitting room: CGSize) -> CGFloat {
        guard room.width > 0, room.height > 0, size.width > 0, size.height > 0 else { return 1 }
        return min(1, room.width / size.width, room.height / size.height)
    }
}
