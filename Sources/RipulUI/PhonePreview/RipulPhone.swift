import CoreGraphics
import Foundation

/// An iPhone's screen as a site's page meets it: points, safe areas and corners. Read from each
/// model's own simulator, not from memory: `RipulPhoneModels.swift` is written by `tools/phone-models`.
public struct RipulPhone: Identifiable, Hashable, Sendable {
    public struct Insets: Hashable, Sendable {
        public var top, left, bottom, right: CGFloat
        public init(_ top: CGFloat, _ left: CGFloat, _ bottom: CGFloat, _ right: CGFloat) {
            (self.top, self.left, self.bottom, self.right) = (top, left, bottom, right)
        }
    }

    /// What sits in the screen at the top of an upright phone.
    public enum Cutout: Hashable, Sendable { case none, notch, island }

    /// iOS's size classes, which decide whether an app lays itself out for a phone or for something larger.
    public struct Classes: Hashable, Sendable {
        public let isWide, isShort: Bool
        public init(isWide: Bool, isShort: Bool) { (self.isWide, self.isShort) = (isWide, isShort) }
    }

    public let id: String
    public let name: String
    /// What it is listed under: "iPhone 17".
    public let family: String
    /// Upright, in points.
    public let width: CGFloat
    public let height: CGFloat
    public let upright: Insets
    /// Turned on its side, with the camera on the left.
    public let turned: Insets
    public let corner: CGFloat
    public let cutout: Cutout
    public let uprightClasses: Classes
    /// The largest phones are wide on their side.
    public let turnedClasses: Classes

    public var symbol: String { family == "iPhone Duo" ? "book" : "iphone" }

    public static let standard = all.first { $0.id == "iphone-17" } ?? all[0]

    /// The phones as a menu lists them: the Duo, then each year's, the newest first.
    public static let families: [(name: String, symbol: String, phones: [RipulPhone])] = {
        var names: [String] = []
        for phone in all where !names.contains(phone.family) { names.append(phone.family) }
        return names.map { name in
            let phones = all.filter { $0.family == name }
            return (name, phones[0].symbol, phones)
        }
    }()

    /// One of each size, narrow to wide, for a page looked at on them all.
    public static let sizes: [RipulPhone] = ["iphone-se", "iphone-17e", "iphone-17", "iphone-air", "iphone-17-pro-max", "iphone-duo-open"].compactMap { id in all.first { $0.id == id } }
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

    private var classes: RipulPhone.Classes { isTurned ? phone.turnedClasses : phone.uprightClasses }
    public var isCompactWidth: Bool { !classes.isWide }
    public var isCompactHeight: Bool { classes.isShort }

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
