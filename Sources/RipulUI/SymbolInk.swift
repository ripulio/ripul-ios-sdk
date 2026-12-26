import CoreGraphics
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Where an SF Symbol's drawing ends inside its image.
///
/// A symbol's image carries blank space beside what it draws. On the right:
/// 1.5 points for server.rack at 12 points and 1.75 for person.2.fill at 11
/// (measured 23 October 2026). Set against an edge, the image reaches the
/// edge and the drawing stops that far short of it, so icons under text set
/// against the same edge ended up to a point short of the text (Peter's
/// phone, the session list's times and icons, that day).
package enum SymbolInk {
    /// A symbol's image: its size, and the blank left and right of what it
    /// draws, in points.
    package struct Measure {
        var width: CGFloat = 0, height: CGFloat = 0, left: CGFloat = 0, right: CGFloat = 0
        /// How wide what it draws is.
        package var inkWidth: CGFloat { max(0, width - left - right) }
    }

    package enum Weight { case regular, medium }

    /// The blank on the trailing side of what `name` draws at `pointSize`
    /// (regular weight), in points.
    @MainActor
    package static func trailingBlank(_ name: String, pointSize: CGFloat, layoutDirection: LayoutDirection) -> CGFloat {
        let image = measure(name, pointSize: pointSize)
        return layoutDirection == .rightToLeft ? image.left : image.right
    }

    /// The blank on the leading side of what `name` draws at `pointSize`
    /// (regular weight), in points.
    @MainActor
    package static func leadingBlank(_ name: String, pointSize: CGFloat, layoutDirection: LayoutDirection) -> CGFloat {
        let image = measure(name, pointSize: pointSize)
        return layoutDirection == .rightToLeft ? image.right : image.left
    }

    /// `name`'s image at `pointSize` and `weight`. Measured once for each
    /// symbol, size and weight.
    @MainActor
    package static func measure(_ name: String, pointSize: CGFloat, weight: Weight = .regular) -> Measure {
        let key = "\(name) \(pointSize) \(weight)"
        if let known = measured[key] { return known }
        #if os(iOS)
        let image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(
            pointSize: pointSize, weight: weight == .medium ? .medium : .regular))
        #else
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight == .medium ? .medium : .regular))
        #endif
        let measure = image.map { image in
            let sides = blanks(of: image)
            return Measure(width: image.size.width, height: image.size.height, left: sides.left, right: sides.right)
        } ?? Measure()
        measured[key] = measure
        return measure
    }

    @MainActor private static var measured: [String: Measure] = [:]

    /// The blank left and right of what `image` draws, in points: drawn at
    /// twelve times its size, the columns at each side with nothing half
    /// opaque. At four times the steps were a quarter of a point, and
    /// person.3.fill overran the edge the time above it ends on by 0.2 points
    /// (17 November 2026).
    static func blanks(of image: PlatformImage) -> (left: CGFloat, right: CGFloat) {
        let scale: CGFloat = 12
        let width = Int((image.size.width * scale).rounded(.up)), height = Int((image.size.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return (0, 0) }
        context.scaleBy(x: scale, y: scale)
        // Upside down in this context, which leaves its left and right alone.
        #if os(iOS)
        UIGraphicsPushContext(context)
        image.withTintColor(.black, renderingMode: .alwaysOriginal).draw(in: CGRect(origin: .zero, size: image.size))  // theme-exempt: measured, only its alpha is read
        UIGraphicsPopContext()
        #else
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        #endif
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        func inked(_ x: Int) -> Bool { (0..<height).contains { pixels[($0 * width + x) * 4 + 3] >= 128 } }
        guard let first = (0..<width).first(where: inked),
              let last = (0..<width).reversed().first(where: inked) else { return (0, 0) }
        return (CGFloat(first) / scale, CGFloat(width - 1 - last) / scale)
    }
}
