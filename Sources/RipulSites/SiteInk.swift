#if os(iOS)
import ObjectiveC
import PDFKit
import UIKit

/// The words drawn on a screen, read from what draws them.
///
/// SwiftUI draws each text in a layer of its own and keeps nothing an app can ask for it: what
/// VoiceOver reads is made only while VoiceOver, or a test, is running. So those layers are asked to
/// draw themselves once more, each on a page of a PDF, where words stay words. That gives every text
/// to the letter and where it is, below the fold too, in some 25 ms for a page of 40.
@MainActor
enum SiteInk {
    /// Everything written on `screen`, in its points.
    static func words(on screen: UIView) -> [SiteSight.Seen] { read(screen, lettered: false).map(\.seen) }

    /// Words, and what they are written in. `tight` is round the words alone: SwiftUI draws a line round them, or a symbol beside
    /// them, in the same layer when it can.
    struct Lettered { let seen: SiteSight.Seen, font: UIFont?, ink: UIColor?, tight: CGRect, weight: Int? }
    static func lettered(on screen: UIView) -> [Lettered] { read(screen, lettered: true) }

    private static func read(_ screen: UIView, lettered: Bool) -> [Lettered] {
        var seen: [Lettered] = [], drawings: [(layer: CALayer, shows: CGRect)] = []
        /// `shows` is what of the screen its holders leave to be seen.
        func add(_ text: String?, _ layer: CALayer, _ shows: CGRect, _ font: UIFont? = nil, _ ink: UIColor? = nil, in part: CGRect? = nil, weight: Int? = nil) {
            // A symbol comes out as a letter of its own kind, and a line still waiting for its words as marks.
            let words = String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter { $0.properties.generalCategory != .privateUse })).trimmingCharacters(in: .whitespacesAndNewlines)
            guard words.contains(where: { !$0.isPunctuation && !$0.isWhitespace }) else { return }
            let frame = layer.convert(layer.bounds, to: screen.layer), sight = frame.intersection(shows)
            seen.append(.init(seen: .init(text: words, frame: frame, isInSight: sight.height > frame.height * 0.4 && sight.width > min(frame.width * 0.4, 20)), font: font, ink: ink, tight: part.map { layer.convert($0, to: screen.layer) } ?? frame, weight: weight))
        }
        func visit(_ layer: CALayer, _ shows: CGRect) {
            guard !layer.isHidden, layer.opacity > 0.01 else { return }
            // UIKit's own say what they say.
            switch layer.delegate {
            case let label as UILabel: return add(label.text, layer, shows, label.font, label.textColor)
            case let field as UITextField: return add(field.isSecureTextEntry ? nil : field.hasText ? field.text : field.placeholder, layer, shows, field.font, field.textColor)
            case let view as UITextView: return add(view.text, layer, shows, view.font, view.textColor)
            default: break
            }
            if draws(layer), layer.bounds.width > 1, layer.bounds.height > 1 { drawings.append((layer, shows)) }
            guard let sublayers = layer.sublayers else { return }
            let inside = layer.masksToBounds ? shows.intersection(layer.convert(layer.bounds, to: screen.layer)) : shows
            // Cut to nothing and not to be scrolled to: a table kept only for its rows.
            if inside.isNull || inside.isEmpty, layer.masksToBounds, layer.bounds.isEmpty { return }
            for sublayer in sublayers { visit(sublayer, inside.isNull ? .zero : inside) }
        }
        visit(screen.layer, screen.layer.bounds)
        guard !drawings.isEmpty else { return seen }
        let pages = PDFDocument(data: UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 1, height: 1)).pdfData { pdf in
            for (layer, _) in drawings {
                pdf.beginPage(withBounds: CGRect(origin: .zero, size: layer.bounds.size), pageInfo: [:])
                pdf.cgContext.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
                layer.draw(in: pdf.cgContext)
            }
        })
        for (index, drawing) in drawings.enumerated() {
            let page = pages?.page(at: index), said = lettered ? page?.attributedString.flatMap(Self.attributes) : nil
            let part = lettered ? page.flatMap { page in Self.words(on: page).map { $0.offsetBy(dx: drawing.layer.bounds.minX, dy: drawing.layer.bounds.minY) } } : nil
            add(page?.string, drawing.layer, drawing.shows, said?[.font] as? UIFont, said?[.foregroundColor] as? UIColor, in: part, weight: lettered ? page?.pageRef.flatMap(Self.weight) : nil)
        }
        return seen
    }

    /// Where the words are on a page, from its top. A symbol is a letter too, and isn't one of them.
    private static func words(on page: PDFPage) -> CGRect? {
        guard let text = page.string as NSString? else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        let all = (0..<min(text.length, 200)).reduce(CGRect.null) { out, at in
            guard let one = text.substring(with: NSRange(location: at, length: 1)).unicodeScalars.first, one.properties.generalCategory != .privateUse, !one.properties.isWhitespace else { return out }
            return out.union(page.characterBounds(at: at))
        }
        return all.isNull || all.width < 1 ? nil : CGRect(x: all.minX - bounds.minX, y: bounds.maxY - all.maxY, width: all.width, height: all.height)
    }

    /// How heavy iOS's own font is on a page: a hundred to nine hundred. It has one font for all of them, which comes back as some other,
    /// and what it was set to only stands in its name there (`…wght24E0000`, in 65536ths). Nil for a font of any other kind.
    private static func weight(on page: CGPDFPage) -> Int? {
        var resources: CGPDFDictionaryRef?, fonts: CGPDFDictionaryRef?, names: [String] = []
        guard let whole = page.dictionary, CGPDFDictionaryGetDictionary(whole, "Resources", &resources), let resources, CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts else { return nil }
        CGPDFDictionaryApplyBlock(fonts, { _, value, _ in
            var font: CGPDFDictionaryRef?, name: UnsafePointer<CChar>?
            if CGPDFObjectGetValue(value, .dictionary, &font), let font, CGPDFDictionaryGetName(font, "BaseFont", &name), let name { names.append(String(cString: name)) }
            return true
        }, nil)
        guard let own = names.first(where: { $0.contains(".SF") && $0.contains("wght") }) else { return nil }
        let set = own.components(separatedBy: "wght").last?.prefix { $0.isHexDigit } ?? ""
        return set.isEmpty ? 400 : Int(set, radix: 16).map { Int((Double($0) / 65536 / 100).rounded()) * 100 }
    }

    /// What most of the words are in. A picture among them, or a tick before them, has a font of its own.
    private static func attributes(of text: NSAttributedString) -> [NSAttributedString.Key: Any]? {
        guard text.length > 0 else { return nil }
        let at = (text.string as NSString).rangeOfCharacter(from: .alphanumerics)
        return text.attributes(at: at.location == NSNotFound ? 0 : at.location, effectiveRange: nil)
    }

    /// It has a drawing of its own, and is not only a place for others or a picture.
    private static func draws(_ layer: CALayer) -> Bool {
        let kind = ObjectIdentifier(type(of: layer))
        if let known = kinds[kind] { return known }
        let drawing = #selector(CALayer.draw(in:))
        let own = class_getInstanceMethod(type(of: layer), drawing) != class_getInstanceMethod(CALayer.self, drawing)
        kinds[kind] = own
        return own
    }

    private static var kinds: [ObjectIdentifier: Bool] = [:]
}
#endif
