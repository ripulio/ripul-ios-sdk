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

    /// Words, and what they are written in.
    struct Lettered { let seen: SiteSight.Seen, font: UIFont?, ink: UIColor? }
    static func lettered(on screen: UIView) -> [Lettered] { read(screen, lettered: true) }

    private static func read(_ screen: UIView, lettered: Bool) -> [Lettered] {
        var seen: [Lettered] = [], drawings: [(layer: CALayer, shows: CGRect)] = []
        /// `shows` is what of the screen its holders leave to be seen.
        func add(_ text: String?, _ layer: CALayer, _ shows: CGRect, _ font: UIFont? = nil, _ ink: UIColor? = nil) {
            // A symbol comes out as a letter of its own kind, and a line still waiting for its words as marks.
            let words = String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter { $0.properties.generalCategory != .privateUse })).trimmingCharacters(in: .whitespacesAndNewlines)
            guard words.contains(where: { !$0.isPunctuation && !$0.isWhitespace }) else { return }
            let frame = layer.convert(layer.bounds, to: screen.layer), part = frame.intersection(shows)
            seen.append(.init(seen: .init(text: words, frame: frame, isInSight: part.height > frame.height * 0.4 && part.width > min(frame.width * 0.4, 20)), font: font, ink: ink))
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
            let page = pages?.page(at: index), said = lettered ? page?.attributedString.flatMap { $0.length > 0 ? $0.attributes(at: 0, effectiveRange: nil) : nil } : nil
            add(page?.string, drawing.layer, drawing.shows, said?[.font] as? UIFont, said?[.foregroundColor] as? UIColor)
        }
        return seen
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
