#if os(iOS)
import Combine
import UIKit
import RipulAgent

/// One phone while the theme editor is in hand: which of its pieces each item coloured, and what is drawn
/// over it to show that.
@MainActor
final class SiteThemeLens {
    let phone: SitePhone
    /// What is on it, as last looked at. Nil until then.
    private(set) var picture: SiteColourPicture?
    /// Nothing has scrolled since.
    private(set) var isCurrent = false
    /// It moved, so what is drawn over it is in the wrong place until it is looked at again.
    var onMove: () -> Void = {}

    /// It draws the site in the dark, where a thing may have another colour.
    var isDark: Bool { phone.places.runtime?.theme.isDark ?? false }

    private let marks = SiteThemeMarks()
    private var shape: Int?
    private var reading: SiteThemeCamera.Reading?
    /// The screen without some items, ready for a slider: which ones, and what the others looked like.
    private var tint: (items: Set<String>, others: [String: UInt32], shape: Int?)?
    private var isLooking = false
    private var watching: [NSKeyValueObservation] = []
    private var hearing: AnyCancellable?
    private weak var heard: CmsRuntime?

    init(phone: SitePhone) { self.phone = phone }

    func remove() {
        marks.removeFromSuperview()
        watching = []
        (hearing, heard) = (nil, nil)
    }

    /// Something on it came, went or was laid out again, and not because it was being looked at.
    func moved() {
        guard !isLooking else { return }
        // It started again, as every phone does when somebody signs in: what was drawn over it is of the page before.
        if phone.places.runtime !== heard { (isCurrent, marks.isHidden) = (false, true) }
        onMove()
    }

    /// See what is on the phone now. Quick when nothing has moved since the last time. False when the phone
    /// isn't on screen.
    @discardableResult
    func look(in theme: (key: SiteColourKey, config: CmsPortalThemeConfig)) async -> Bool {
        guard let glass = phone.glass, let overlay = phone.overlay else { return false }
        if marks.superview !== overlay {
            marks.frame = overlay.bounds
            marks.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(marks)
        }
        if let runtime = phone.places.runtime, runtime !== heard {
            // Rows that arrive, a page that opens: once things have been still a moment, look again.
            heard = runtime
            hearing = runtime.objectWillChange.filter { [weak self] in self?.isLooking == false }.debounce(for: .milliseconds(300), scheduler: RunLoop.main).sink { [weak self] _ in self?.onMove() }
        }
        let now = Self.shape(of: glass, without: overlay, theme.key)
        if picture != nil, now == shape { isCurrent = true; return true }
        isLooking = true
        let taken = SiteThemeCamera.reading(of: phone, wearing: theme.config)
        isLooking = false
        guard let reading = taken else { return false }
        self.reading = reading
        // Making its colours again may have made some of its layers again.
        shape = Self.shape(of: glass, without: overlay, theme.key)
        isCurrent = true
        watchScrolling(in: glass, except: overlay)
        let key = theme.key
        let found = await Task.detached(priority: .userInitiated) {
            let small = reading.small
            return SiteColourPicture(pixels: small.pixels, width: small.width, height: small.height, scale: 1, key: key, space: reading.space, glass: reading.glass)
        }.value
        picture = reading.tab.map { found.adding(.init(item: SiteThemeMap.id(of: .tabBarSelected), frame: $0)) } ?? found
        return true
    }

    /// Where everything on the phone is, in one number. Colours aren't in it.
    private static func shape(of glass: UIView, without overlay: UIView, _ key: SiteColourKey) -> Int {
        var hash = Hasher()
        hash.combine(key.ids)
        func walk(_ layer: CALayer) {
            if layer === overlay.layer || layer.isHidden { return }
            hash.combine(layer.position.x); hash.combine(layer.position.y)
            hash.combine(layer.bounds.origin.x); hash.combine(layer.bounds.origin.y); hash.combine(layer.bounds.width); hash.combine(layer.bounds.height)
            hash.combine(layer.sublayerTransform.m42)
            layer.sublayers?.forEach(walk)
        }
        glass.layer.sublayers?.forEach(walk)
        return hash.finalize()
    }

    /// Lines drawn over a page that is scrolling would be left behind by it.
    private func watchScrolling(in glass: UIView, except overlay: UIView) {
        var all: [UIScrollView] = []
        func find(_ view: UIView) {
            if view === overlay { return }
            if let scroll = view as? UIScrollView { all.append(scroll) }
            view.subviews.forEach(find)
        }
        find(glass)
        watching = all.map { scroll in
            scroll.observe(\.contentOffset, options: [.old, .new]) { [weak self] _, change in
                guard change.oldValue != change.newValue else { return }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.isCurrent { self.isCurrent = false; self.marks.isHidden = true }
                    self.onMove()
                }
            }
        }
    }

    // MARK: - A slider

    /// Take some items out of the screen, so that a slider can put any colour in their place at once.
    /// - Parameter colours: The colour every item has now.
    func ready(_ items: Set<String>, colours: [String: UInt32], key: SiteColourKey) async {
        let others = colours.filter { !items.contains($0.key) }
        guard isCurrent, let reading, let picture else { return }
        if let tint, tint.items == items, tint.shape == shape, tint.others == others { return }
        tint = nil
        marks.tint(nil, nil)
        guard !picture.items.isDisjoint(with: items) else { tint = (items, others, shape); return }  // nothing here to change
        let was = shape
        let standing = picture.pieces.filter { piece in piece.frame != reading.tab && reading.glass.contains { $0.insetBy(dx: -4, dy: -4).contains(piece.frame) } }.map(\.frame)
        let made = await Task.detached(priority: .userInitiated) { () -> (CGImage, CGImage)? in
            let toPixels = CGAffineTransform(scaleX: reading.scale, y: reading.scale)
            let tint = SiteColourTint(pixels: reading.pixels, width: reading.width, height: reading.height, key: key, space: reading.space, items: items, colours: others,
                                      glass: reading.glass.map { $0.applying(toPixels) }, standing: standing.map { $0.applying(toPixels) })
            guard let rest = reading.space.image(tint.rest, width: tint.width, height: tint.height, .premultipliedLast),
                  let shape = reading.space.image(tint.shape.flatMap { [$0, $0, $0, $0] }, width: tint.width, height: tint.height, .premultipliedLast) else { return nil }
            return (rest, shape)
        }.value
        guard let made, shape == was else { return }
        marks.tint(made.0, made.1)
        tint = (items, others, shape)
    }

    /// Show the items it was readied for in a colour, or as they are (nil). False when it isn't ready.
    @discardableResult
    func show(_ colour: CmsRGBA?, for items: Set<String>) -> Bool {
        guard let colour else { marks.fill(nil); return true }
        // One that nobody can see has nothing to keep up with.
        guard let glass = phone.glass, SiteThemeCamera.isOnScreen(glass) else { return true }
        guard isCurrent, let tint, tint.items == items, tint.shape == shape else { return false }
        marks.fill(UIColor(red: colour.r, green: colour.g, blue: colour.b, alpha: 1)) // theme-exempt: the site's own colour
        return true
    }

    // MARK: - Drawing

    /// Lines around what is picked. With something lit, everything else goes dim.
    func show(picked: Set<String>, lit: Set<String>?) {
        marks.isHidden = !isCurrent
        guard isCurrent, let picture else { return }
        marks.zoom = phone.glass?.transform.a ?? 1
        marks.show(picture.outlines(of: picked), lit: lit.map(picture.outlines))
    }

    /// The one thing under the pointer, by name.
    func point(at piece: SiteColourPicture.Piece?, named name: String?) { marks.point(at: piece, named: name) }
}

/// What the theme editor draws over a phone. Two lines, a light one and a dark one, so they show on any colour.
@MainActor
private final class SiteThemeMarks: UIView {
    private let dim = CAShapeLayer(), halo = CAShapeLayer(), line = CAShapeLayer(), pointer = CAShapeLayer()
    /// Another colour under what is left of the screen without the items that have it. Changing it is one
    /// value for the graphics chip, where drawing the page again is a page's worth of work.
    private let paint = CALayer(), paintShape = CALayer()
    private let pill = UIView(), words = UILabel()
    /// The size the phone is drawn at. Lines and names stay the size they are whatever that is.
    var zoom: CGFloat = 1 {
        didSet {
            guard zoom != oldValue, zoom > 0.05 else { return }
            quietly { (halo.lineWidth, line.lineWidth, pointer.lineWidth) = (3.5 / zoom, 1.5 / zoom, 2 / zoom) }
        }
    }

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        dim.fillColor = UIColor.black.withAlphaComponent(0.62).cgColor // theme-exempt: the dark around what is lit
        for (layer, width, colour) in [(halo, 3.5, UIColor.white), (line, 1.5, UIColor.black), (pointer, 2, UIColor.ripul(.accent))] { // theme-exempt: lines that show on any colour
            layer.fillColor = nil
            layer.lineWidth = width
            layer.strokeColor = colour.cgColor
        }
        paint.mask = paintShape
        paint.isHidden = true
        [paint, dim, halo, line, pointer].forEach(layer.addSublayer)
        pill.backgroundColor = .ripul(.accent)
        pill.layer.cornerRadius = 5
        pill.isHidden = true
        words.font = .ripul(.caption)
        words.textColor = .white // theme-exempt: words on the accent, as a selection's name is on every tool
        pill.addSubview(words)
        addSubview(pill)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    private func quietly(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        quietly { paint.frame = bounds; paintShape.frame = bounds }
    }

    func tint(_ rest: CGImage?, _ shape: CGImage?) {
        quietly { paint.isHidden = true; paint.contents = rest; paintShape.contents = shape }
    }

    func fill(_ colour: UIColor?) {
        quietly { paint.isHidden = colour == nil; if let colour { paint.backgroundColor = colour.cgColor } }
    }

    private func outline(_ piece: SiteColourPicture.Piece, by gap: CGFloat) -> UIBezierPath {
        // Around a word or a button; just inside something as wide as the phone.
        let isWhole = piece.frame.width > bounds.width * 0.94
        let frame = piece.frame.insetBy(dx: isWhole ? 3 : -gap, dy: isWhole ? 3 : -gap)
        if piece.isRound { return UIBezierPath(ovalIn: frame) }
        return UIBezierPath(roundedRect: frame, cornerRadius: min(isWhole ? 40 : 7, frame.height / 2, frame.width / 2))
    }

    func show(_ picked: [SiteColourPicture.Piece], lit: [SiteColourPicture.Piece]?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // One shape, so that two which touch have one line around them.
        let lines = (lit ?? picked).reduce(CGPath(rect: .null, transform: nil)) { $0.union(outline($1, by: 3).cgPath) }
        halo.path = lines
        line.path = lines
        dim.path = lit == nil ? nil : CGPath(rect: bounds, transform: nil).subtracting(lines)
    }

    func point(at piece: SiteColourPicture.Piece?, named name: String?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        pointer.path = piece.map { outline($0, by: 3).cgPath }
        pill.isHidden = piece == nil || name == nil
        guard let piece, let name else { return }
        words.text = name
        let size = words.sizeThatFits(CGSize(width: 240, height: 24)), scale = 1 / max(zoom, 0.05)
        let width = (size.width + 12) * scale, height = (size.height + 6) * scale
        let above = piece.frame.minY - height - 7
        // Clear of the camera's hole, and inside a piece that fills the phone.
        let y = above > 58 ? above : piece.frame.height > 80 ? max(piece.frame.minY + 8, 62) : piece.frame.maxY + 7
        pill.transform = .identity
        pill.frame = CGRect(x: 0, y: 0, width: size.width + 12, height: size.height + 6)
        words.frame = CGRect(x: 6, y: 3, width: size.width, height: size.height)
        pill.transform = CGAffineTransform(scaleX: scale, y: scale)
        pill.center = CGPoint(x: min(max(piece.frame.minX, 8), bounds.width - width - 8) + width / 2, y: y + height / 2)
    }
}
#endif
