#if os(iOS)
import SwiftUI
import UIKit

/// Draws a site's own views out of sight, to be read (`SiteBoxReader`, `SiteButtonReader`).
///
/// What is drawn is a view behind everything in the app's own window. It has to be in one to be drawn as the app draws it, and there
/// nobody sees or touches it.
@MainActor
struct SiteSketch {
    let window: UIWindow
    let isDark: Bool
    /// As wide as an iPhone, whatever it is read on.
    var width: CGFloat = 402

    /// `still` says where the things to be read are, and `read` is asked for them once they have come to rest. Nil when there are
    /// none, or nobody waits for them any more.
    func draw<Read>(_ content: AnyView, height: CGFloat, still: (UIView) -> [CGRect], read: (UIView) -> Read?) async -> Read? {
        let host = UIHostingController(rootView: content)
        guard let view = host.view else { return nil }
        host.overrideUserInterfaceStyle = isDark ? .dark : .light
        #if targetEnvironment(macCatalyst)
        // As the phone on a Mac's desk is (`RipulPhoneWindow`): a Mac's own buttons go grey behind another app, and have a box round them.
        host.traitOverrides.activeAppearance = .active
        #if DEBUG || RIPUL_DEVELOPER_BUILD
        host.traitOverrides.userInterfaceIdiom = .pad
        #endif
        #endif
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        // Seen through a pane no taller than a screen, which is moved down it to picture it: iOS gives a black picture of a view as
        // tall as a form can be.
        let pane = UIView(frame: CGRect(x: 0, y: 0, width: width, height: SiteDrawn.pane))
        pane.clipsToBounds = true
        pane.isUserInteractionEnabled = false
        pane.accessibilityElementsHidden = true
        pane.addSubview(view)
        window.insertSubview(pane, at: 0)
        defer { pane.removeFromSuperview() }

        // It is read once it has come to rest: a form settles in two or three goes, as its boxes learn how wide they are.
        var last: [CGRect] = []
        for turn in 0..<24 {
            view.layoutIfNeeded()
            let now = still(view)
            if turn >= 2 && now == last { break }
            last = now
            try? await Task.sleep(for: .milliseconds(turn < 4 ? 10 : 40))
            guard !Task.isCancelled else { return nil }
        }
        return last.isEmpty ? nil : read(view)
    }
}

/// What was drawn, as pixels, to be cut and looked at away from the main thread.
struct SiteDrawn: Sendable {
    let pixels: Data, width: Int, height: Int, scale: CGFloat
    static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    /// As much as is pictured at a time, in points.
    static let pane: CGFloat = 800

    /// `height` of `view`, from so far down it, through the pane it is in. Nil when iOS gives no picture of it.
    @MainActor init?(_ view: UIView, from start: CGFloat = 0, height: CGFloat) {
        guard let pane = view.superview else { return nil }
        // As fine as the screen shows, for as much as can be drawn in one piece.
        let scale = min(max(2, view.traitCollection.displayScale), height > 2400 ? 2 : 3)
        let width = Int((view.bounds.width * scale).rounded()), high = Int((height * scale).rounded())
        guard let context = CGContext(data: nil, width: width, height: high, bitsPerComponent: 8, bytesPerRow: width * 4, space: Self.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(high))
        context.scaleBy(x: scale, y: -scale)
        UIGraphicsPushContext(context)
        // Only what is drawn is moved. Moved itself, the form would be laid out again for the notch it then stands under.
        var isDrawn = true
        for top in stride(from: 0, to: height, by: Self.pane) {
            pane.layer.sublayerTransform = CATransform3DMakeTranslation(0, -start - top, 0)
            isDrawn = pane.drawHierarchy(in: CGRect(x: 0, y: top, width: view.bounds.width, height: Self.pane), afterScreenUpdates: true) && isDrawn
        }
        // Told that it was drawn, and all of it black: the app is on its way to the background, or iOS had no room for it. What
        // the layers have themselves lacks glass, and boxes have none.
        if !isDrawn || context.data.map({ Self.isBlank($0, width * high) }) ?? true {
            for top in stride(from: 0, to: height, by: Self.pane) {
                pane.layer.sublayerTransform = CATransform3DMakeTranslation(0, -start - top, 0)
                context.saveGState()
                context.translateBy(x: 0, y: top)
                pane.layer.render(in: context)
                context.restoreGState()
            }
        }
        pane.layer.sublayerTransform = CATransform3DIdentity
        UIGraphicsPopContext()
        guard let data = context.data else { return nil }
        (pixels, self.width, self.height, self.scale) = (Data(bytes: data, count: width * high * 4), width, high, scale)
    }

    /// Nothing but black, at a few hundred places all over it.
    private static func isBlank(_ data: UnsafeMutableRawPointer, _ count: Int) -> Bool {
        let pixels = data.bindMemory(to: UInt8.self, capacity: count * 4)
        return stride(from: 0, to: count, by: max(1, count / 397)).allSatisfy { pixels[$0 * 4] < 3 && pixels[$0 * 4 + 1] < 3 && pixels[$0 * 4 + 2] < 3 }
    }

    var image: CGImage? {
        CGDataProvider(data: pixels as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// So much of it, in points, in a picture of its own: a cut keeps the whole drawing for as long as it is there.
    static func cut(_ part: CGRect, from whole: CGImage, at scale: CGFloat) -> CGImage? {
        whole.cropping(to: CGRect(x: part.minX * scale, y: part.minY * scale, width: part.width * scale, height: part.height * scale).integral).flatMap(copy)
    }

    private static func copy(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

/// One of the things there are, and a picture of it.
struct SiteThingRead: Sendable {
    let thing: SiteThing
    let picture: CGImage
    /// The picture's size in points.
    let size: CGSize
}

extension SiteLettered {
    @MainActor init(size: Double, weight: Int, _ ink: UIColor, isDark: Bool) {
        self.init(UIFont.systemFont(ofSize: size), ink, isDark: isDark) // theme-exempt: only its colour is asked for
        self.init(size: size, weight: weight, ink: self.ink)
    }

    @MainActor init(_ font: UIFont?, _ ink: UIColor?, weight: Int? = nil, isDark: Bool) {
        let traits = font?.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any], heavy = CGFloat((traits?[.weight] as? NSNumber)?.doubleValue ?? 0)
        let known: [(CGFloat, Int)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        (ink ?? .label).resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ part: CGFloat) -> Int { Int((min(1, max(0, part)) * 255).rounded()) }
        self.init(size: (Double(font?.pointSize ?? 0) * 2).rounded() / 2, weight: weight ?? known.min { abs($0.0 - heavy) < abs($1.0 - heavy) }?.1 ?? 400, ink: String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b)))
    }
}
#endif
