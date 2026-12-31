#if os(iOS)
import UIKit
import RipulCmsUI

/// Pictures of a phone as it stands, in its own theme or in others it wears for an instant nobody sees.
@MainActor
enum SiteThemeCamera {
    /// One picture for each theme (nil for the phone's own), all of the same moment: the same page, scrolled
    /// to the same place, with the same rows. Empty when the phone isn't on screen.
    ///
    /// - Parameter platform: whose version of each, where that isn't the one the phone shows.
    static func pictures(of phone: SitePhone, wearing themes: [CmsPortalThemeConfig?], as platform: CmsThemePlatform? = nil, scale: CGFloat = 2) -> [UIImage] {
        wear(themes, as: platform, on: phone) { glass, left in
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            return UIGraphicsImageRenderer(bounds: glass.bounds, format: format).image { _ in draw(glass, without: left) }
        }
    }

    /// A picture to be read, not looked at: in the colours the screen mixes, and as fine as it shows, up to
    /// two pixels to a point.
    struct Reading: Sendable {
        let pixels: [UInt8], width: Int, height: Int, scale: CGFloat, space: SiteColourKey.Space
        /// The bars of glass over the page.
        let glass: [CGRect]
        /// Where the selected tab is, when there are tabs: it shows through glass, so no pixel can say.
        let tab: CGRect?

        /// A pixel to a point, which is all that finding the pieces needs.
        nonisolated var small: (pixels: [UInt8], width: Int, height: Int) {
            let across = Int(CGFloat(width) / scale), down = Int(CGFloat(height) / scale)
            guard scale > 1, let image = space.image(pixels, width: width, height: height, .noneSkipLast), let own = CGColorSpace(name: space.name),
                  let context = CGContext(data: nil, width: across, height: down, bitsPerComponent: 8, bytesPerRow: across * 4, space: own, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return (pixels, width, height) }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: across, height: down))
            guard let data = context.data else { return (pixels, width, height) }
            return ([UInt8](UnsafeRawBufferPointer(start: data, count: across * down * 4)), across, down)
        }
    }

    static func reading(of phone: SitePhone, wearing theme: CmsPortalThemeConfig) -> Reading? {
        wear([theme], on: phone) { glass, left -> Reading? in
            let scale = min(2, max(1, glass.traitCollection.displayScale))
            let width = Int((glass.bounds.width * scale).rounded()), height = Int((glass.bounds.height * scale).rounded())
            let space = space(of: glass)
            guard let own = CGColorSpace(name: space.name),
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: own, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            UIGraphicsPushContext(context)
            draw(glass, without: left)
            UIGraphicsPopContext()
            guard let data = context.data else { return nil }
            let bar = tabBar(in: glass)
            return Reading(pixels: [UInt8](UnsafeRawBufferPointer(start: data, count: width * height * 4)), width: width, height: height, scale: scale, space: space,
                           glass: bar.map { [$0.frame] } ?? [], tab: bar?.selected)
        }.first ?? nil
    }

    private static var measured: [UIDisplayGamut: SiteColourKey.Space] = [:]

    /// The space a screen mixes colours in, measured the first time. Its gamut doesn't say: a simulator has an
    /// iPhone's wide one, and mixes in sRGB. Half black over this green has 8 of red in it there, and 23 when
    /// they are mixed in Display P3.
    private static func space(of glass: UIView) -> SiteColourKey.Space {
        let gamut = glass.traitCollection.displayGamut
        if let known = measured[gamut] { return known }
        let probe = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8)), shade = CALayer()
        probe.backgroundColor = UIColor(red: 16 / 255, green: 248 / 255, blue: 16 / 255, alpha: 1) // theme-exempt: a colour to measure by
        shade.frame = probe.bounds
        shade.backgroundColor = UIColor.black.cgColor // theme-exempt: a colour to measure by
        shade.opacity = 0.5
        probe.layer.addSublayer(shade)
        glass.addSubview(probe)
        defer { probe.removeFromSuperview() }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return .sRGB }
        UIGraphicsPushContext(context)
        probe.drawHierarchy(in: probe.bounds, afterScreenUpdates: true)
        UIGraphicsPopContext()
        guard let red = context.data?.load(fromByteOffset: 4 * 32 + 4 * 4, as: UInt8.self), let green = context.data?.load(fromByteOffset: 4 * 32 + 4 * 4 + 1, as: UInt8.self), green > 60 else { return .sRGB }
        let found: SiteColourKey.Space = red < 15 ? .sRGB : .p3
        measured[gamut] = found
        return found
    }

    /// Put each theme on the phone in turn and take something of it. A still of the phone lies over it while
    /// its colours change, and is taken away once it has its own again.
    private static func wear<T>(_ themes: [CmsPortalThemeConfig?], as platform: CmsThemePlatform? = nil, on phone: SitePhone, _ take: (UIView, [UIView?]) -> T) -> [T] {
        guard let glass = phone.glass, let runtime = phone.places.runtime, isOnScreen(glass) else { return [] }
        let own = runtime.siteTheme, ownPlatform = runtime.platform, platform = platform ?? ownPlatform
        let cover = platform != ownPlatform || themes.contains { $0 != nil && $0 != own } ? glass.snapshotView(afterScreenUpdates: false) : nil
        if let cover {
            cover.isUserInteractionEnabled = false
            cover.layer.zPosition = 90_000  // over what a tool drew, under the phone's cutout
            glass.addSubview(cover)
        }
        func put(_ theme: CmsPortalThemeConfig?, _ platform: CmsThemePlatform) {
            guard runtime.siteTheme != theme || runtime.platform != platform else { return }
            runtime.show(as: platform)
            if runtime.siteTheme != theme { runtime.useTheme(theme) }
            glass.layoutIfNeeded()
        }
        let out = themes.map { theme in
            put(theme ?? own, platform)
            return take(glass, [cover, phone.overlay])
        }
        put(own, ownPlatform)
        // Parts that follow a theme a moment late are still catching up with their own.
        if let cover { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { cover.removeFromSuperview() } }
        return out
    }

    /// On a Mac the phone is a window, hidden while it is off the edge of the desk.
    static func isOnScreen(_ glass: UIView) -> Bool { !glass.isHidden && (glass as? UIWindow ?? glass.window)?.windowScene != nil }

    private static func draw(_ glass: UIView, without left: [UIView?]) {
        (glass.backgroundColor ?? .clear).setFill()
        UIRectFill(glass.bounds)
        var isFirst = true
        for view in glass.subviews where !view.isHidden && !left.contains(where: { $0 === view }) {
            view.drawHierarchy(in: view.frame, afterScreenUpdates: isFirst)
            isFirst = false
        }
    }

    // MARK: - The tab bar

    /// The bar's own glass, and the tab that is selected on it, in the phone's points.
    static func tabBar(in glass: UIView) -> (frame: CGRect, selected: CGRect?)? {
        var bar: UITabBar?
        func find(_ view: UIView) {
            if bar != nil || view.isHidden || view.alpha < 0.05 { return }
            if let found = view as? UITabBar { if found.bounds.width > 1, found.bounds.height > 1 { bar = found }; return }
            view.subviews.forEach(find)
        }
        find(glass)
        guard let bar else { return nil }
        // Its buttons, whatever iOS makes them of this year.
        var buttons: [(view: UIView, frame: CGRect)] = []
        func collect(_ view: UIView) {
            if view.isHidden { return }
            if view is UIControl, view !== bar, view.bounds.width >= 24, view.bounds.height >= 24, view.bounds.width < 240 { buttons.append((view, view.convert(view.bounds, to: glass))) }
            view.subviews.forEach(collect)
        }
        collect(bar)
        let whole = bar.convert(bar.bounds, to: glass)
        guard let first = buttons.first?.frame else { return (whole, nil) }
        let all = buttons.dropFirst().reduce(first) { $0.union($1.frame) }
        let frame = all.insetBy(dx: -8, dy: -8).intersection(glass.bounds)
        let selected = buttons.first { ($0.view as? UIControl)?.isSelected == true || $0.view.accessibilityTraits.contains(.selected) }?.frame
        let index = bar.selectedItem.flatMap { bar.items?.firstIndex(of: $0) }, count = bar.items?.count ?? 0
        let byPlace = index.flatMap { index in count == 0 ? nil : CGRect(x: all.minX + all.width / CGFloat(count) * CGFloat(index), y: all.minY, width: all.width / CGFloat(count), height: all.height) }
        return (frame, (selected ?? byPlace)?.insetBy(dx: 10, dy: 4))
    }
}

extension SiteColourKey.Space {
    var name: CFString { self == .p3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB }

    /// Bytes as a picture: red, green, blue and one more for each pixel, row by row.
    func image(_ bytes: [UInt8], width: Int, height: Int, _ alpha: CGImageAlphaInfo) -> CGImage? {
        guard let space = CGColorSpace(name: name), let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
#endif
