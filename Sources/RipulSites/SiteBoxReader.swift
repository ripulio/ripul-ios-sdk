#if os(iOS)
import SwiftUI
import UIKit
import RipulCmsCore
import RipulCmsUI

/// Reads the text boxes off a site's forms: each form is drawn once, whole and out of sight, and what can be typed in on it is a text
/// box, whatever the site calls it.
///
/// The form is a view behind everything in the app's own window. It has to be in one to be drawn as the app draws it, and there
/// nobody sees or touches it.
@MainActor
final class SiteBoxReader {
    /// A box, and a picture of it.
    struct Read: Sendable {
        let box: SiteBox
        let picture: CGImage
        /// The picture's size in points.
        let size: CGSize
    }

    private let site: SiteDocument
    private let specimens: CmsFormSpecimens
    private let window: UIWindow
    private let isDark: Bool
    /// As wide as an iPhone, whatever it is read on.
    private let width: CGFloat
    /// Tall enough for the longest form there is. What a list has is only made as it comes into sight.
    private static let height: CGFloat = 4200

    init(_ site: SiteDocument, theme: CmsPortalThemeConfig?, functions: [CmsFunctionDef], platform: CmsThemePlatform = .ios, isDark: Bool, width: CGFloat = 402, in window: UIWindow) {
        (self.site, self.window, self.width) = (site, window, width)
        specimens = CmsFormSpecimens(theme: theme, functions: functions, platform: platform, isDark: isDark)
        self.isDark = specimens.isDark
    }

    /// The boxes of one form from the top down, and then those of the lists on it that have a form of their own. `filled`: with
    /// something likely typed in each.
    func boxes(of slug: String, filled: Bool) async -> [Read] {
        let kept = (site.json["mutations"]?.arrayValue ?? []).lazy.compactMap(\.objectValue).first { $0.string("slug") == slug }
        guard let kept, let block = site.form(slug), let mutation = await Self.whole(kept) else { return [] }
        let inputs = SiteForm.boxes(in: block)
        guard inputs.contains(where: { $0.bool("hidden") != true && (SiteForm.likely($0) != nil || SiteForm.hasOwnForm($0)) }) else { return [] }
        func values(_ boxes: [[String: CmsJSON]]) -> [String: CmsJSON] {
            filled ? boxes.reduce(into: [:]) { out, box in if box.bool("hidden") != true, let name = box.string("name") { out[name] = SiteForm.likely(box) } } : [:]
        }
        let places = CmsBlockPlaces()
        var all = await look(at: specimens.form(mutation, values: values(inputs), places: places), of: slug, places, inputs.indices.map { index in
            (path: SiteForm.inputs + [.index(index)], key: CmsBlockPlaces.key(ofForm: slug, item: index, list: "inputs"), box: inputs[index])
        })
        for (index, box) in inputs.enumerated() where box.bool("hidden") != true && SiteForm.hasOwnForm(box) {
            guard !Task.isCancelled else { return all }
            let fields = (box["fields"]?.arrayValue ?? []).map { $0.objectValue ?? [:] }, own = CmsBlockPlaces()
            guard fields.contains(where: { $0.bool("hidden") != true && SiteForm.likely($0) != nil }), let form = specimens.item(ofBox: index, on: mutation, values: values(fields), places: own) else { continue }
            all += await look(at: form, of: slug, own, fields.indices.map { place in
                (path: SiteForm.inputs + [.index(index), "fields", .index(place)], key: CmsBlockPlaces.key(ofForm: slug, item: place, list: "inputs.\(index).fields"), box: fields[place])
            })
        }
        return all
    }

    private nonisolated static func whole(_ kept: [String: CmsJSON]) async -> CmsMutationDef? {
        guard let data = try? SiteJSON.encode(.object(SiteForm.whole(kept))) else { return nil }
        return try? JSONDecoder().decode(CmsMutationDef.self, from: data)
    }

    // MARK: - One screen of it

    private struct Found {
        let path: [SiteKey], title: String
        /// What is typed in, and all of the box with its name.
        let field: CGRect, place: CGRect
        let name: SiteBoxLook.Place, nameWords: SiteBoxLook.Words?, typed: SiteBoxLook.Words
        let isAtEnd: Bool, isTall: Bool
    }

    private func look(at form: AnyView, of slug: String, _ places: CmsBlockPlaces, _ asked: [(path: [SiteKey], key: CmsBlockPlaces.Key, box: [String: CmsJSON])]) async -> [Read] {
        let host = UIHostingController(rootView: form)
        guard let view = host.view else { return [] }
        host.overrideUserInterfaceStyle = isDark ? .dark : .light
        view.frame = CGRect(x: 0, y: 0, width: width, height: Self.height)
        // Seen through a pane no taller than a screen, which is moved down the form to picture it: iOS gives a black picture of
        // a view as tall as a form can be.
        let pane = UIView(frame: CGRect(x: 0, y: 0, width: width, height: Drawn.pane))
        pane.clipsToBounds = true
        pane.isUserInteractionEnabled = false
        pane.accessibilityElementsHidden = true
        pane.addSubview(view)
        window.insertSubview(pane, at: 0)
        defer { pane.removeFromSuperview() }

        // It is read once it has come to rest: a form settles in two or three goes, as its boxes learn how wide they are.
        var fields: [UIView] = [], last: [CGRect] = [], isStill = false
        for turn in 0..<24 {
            view.layoutIfNeeded()
            fields = Self.fields(in: view)
            let now = fields.map { $0.convert($0.bounds, to: view) }
            isStill = turn >= 2 && now == last
            if isStill { break }
            last = now
            try? await Task.sleep(for: .milliseconds(turn < 4 ? 10 : 40))
            guard !Task.isCancelled else { return [] }
        }
        guard !fields.isEmpty else { return [] }

        let words = SiteInk.lettered(on: view), frames = asked.compactMap { one in places.frame(of: one.key, in: view).map { (one: one, frame: $0) } }
        let typedIn = fields.map { $0.convert($0.bounds, to: view) }
        let found = zip(fields, typedIn).compactMap { field, frame -> Found? in
            let centre = CGPoint(x: frame.midX, y: frame.midY)
            // The box it is in, and not the row or the card that is in.
            guard frame.width > 4, frame.height > 4, let own = frames.filter({ $0.frame.contains(centre) }).min(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }),
                  own.one.box["options"]?.objectValue == nil, own.one.box["optionsQuery"]?.objectValue == nil else { return nil }
            let title = SiteForm.name(of: own.one.box)
            let beside = words.filter { word in own.frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: word.seen.frame.midX, y: word.seen.frame.midY)) && !typedIn.contains { $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: word.seen.frame.midX, y: word.seen.frame.midY)) } }
            // Its name is what it is called; one that says something else for it begins it.
            let name = beside.first { $0.seen.text.lowercased() == title.lowercased() } ?? beside.filter { $0.seen.frame.minY < frame.midY && $0.seen.frame.minX < frame.midX }.min { $0.seen.frame.minY < $1.seen.frame.minY }
            let (font, ink, isAtEnd) = Self.typed(field)
            return Found(path: own.one.path, title: title, field: frame, place: own.frame.union(frame),
                         name: name.map { $0.seen.frame.midY < frame.minY + 2 ? .over : .before } ?? .none, nameWords: name.flatMap { word in word.font.map { self.words($0, word.ink) } },
                         typed: self.words(font, ink), isAtEnd: isAtEnd, isTall: field is UITextView)
        }
        guard let end = found.map(\.place.maxY).max(), let drawn = Drawn(view, height: min(Self.height, end + 24)) else { return [] }
        return await Self.cut(found, from: drawn, of: slug)
    }

    private static func fields(in view: UIView) -> [UIView] {
        if view.isHidden || view.alpha < 0.01 { return [] }
        return view is UITextField || view is UITextView ? [view] : view.subviews.flatMap(fields)
    }

    private static func typed(_ field: UIView) -> (UIFont?, UIColor?, Bool) {
        let (font, ink, side): (UIFont?, UIColor?, NSTextAlignment) = (field as? UITextField).map { ($0.font, $0.textColor, $0.textAlignment) } ?? (field as? UITextView).map { ($0.font, $0.textColor, $0.textAlignment) } ?? (nil, nil, .natural)
        return (font, ink, side == .right)
    }

    private func words(_ font: UIFont?, _ ink: UIColor?) -> SiteBoxLook.Words {
        let traits = font?.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any], heavy = CGFloat((traits?[.weight] as? NSNumber)?.doubleValue ?? 0)
        let known: [(CGFloat, Int)] = [(-0.8, 100), (-0.6, 200), (-0.4, 300), (0, 400), (0.23, 500), (0.3, 600), (0.4, 700), (0.56, 800), (0.62, 900)]
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        (ink ?? .label).resolvedColor(with: UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ part: CGFloat) -> Int { Int((min(1, max(0, part)) * 255).rounded()) }
        return .init(size: (Double(font?.pointSize ?? 0) * 2).rounded() / 2, weight: known.min { abs($0.0 - heavy) < abs($1.0 - heavy) }?.1 ?? 400, ink: String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b)))
    }

    // MARK: - What only the picture says

    /// The form as pixels, to be cut and looked at away from the main thread.
    private struct Drawn: Sendable {
        let pixels: Data, width: Int, height: Int, scale: CGFloat
        static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        /// As much of a form as is pictured at a time, in points.
        static let pane: CGFloat = 800

        /// `view` as far down as `height`, through the pane it is in. Nil when iOS gives no picture of it.
        @MainActor init?(_ view: UIView, height: CGFloat) {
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
                pane.layer.sublayerTransform = CATransform3DMakeTranslation(0, -top, 0)
                isDrawn = pane.drawHierarchy(in: CGRect(x: 0, y: top, width: view.bounds.width, height: Self.pane), afterScreenUpdates: true) && isDrawn
            }
            // Told that it was drawn, and all of it black: the app is on its way to the background, or iOS had no room for it. What
            // the layers have themselves lacks glass, and boxes have none.
            if !isDrawn || context.data.map({ Self.isBlank($0, width * high) }) ?? true {
                for top in stride(from: 0, to: height, by: Self.pane) {
                    pane.layer.sublayerTransform = CATransform3DMakeTranslation(0, -top, 0)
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
    }

    private nonisolated static func cut(_ found: [Found], from drawn: Drawn, of slug: String) async -> [Read] {
        guard let whole = drawn.image else { return [] }
        return drawn.pixels.withUnsafeBytes { (pixels: UnsafeRawBufferPointer) -> [Read] in
            let look = SiteBoxGround(pixels: pixels.bindMemory(to: UInt8.self), width: drawn.width, height: drawn.height, scale: drawn.scale)
            return found.compactMap { one in
                let cut = look.room(round: one.place, most: CGSize(width: 12, height: 10))
                let part = CGRect(x: cut.minX * drawn.scale, y: cut.minY * drawn.scale, width: cut.width * drawn.scale, height: cut.height * drawn.scale).integral
                // A copy of its own: a cut keeps the whole form's picture for as long as it is there.
                guard let picture = whole.cropping(to: part).flatMap(copy) else { return nil }
                let seen = SiteBoxLook(name: one.name, nameWords: one.nameWords, typed: one.typed, isAtEnd: one.isAtEnd, frame: look.frame(of: one.field, in: one.place), isTall: one.isTall)
                return Read(box: SiteBox(form: slug, path: one.path, title: one.title, look: seen), picture: picture, size: cut.size)
            }
        }
    }

    private nonisolated static func copy(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: Drawn.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
#endif
