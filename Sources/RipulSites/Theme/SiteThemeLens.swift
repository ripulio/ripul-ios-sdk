#if os(iOS)
import Combine
import UIKit
import RipulCmsUI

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
    /// The names of what is on it, as last laid out, and for what.
    private var named: (tags: SiteThemeTags, shape: Int?, map: SiteThemeMap, zoom: CGFloat, isRead: Bool)?
    private var showsNames = false
    /// The page around every other, whose names are on each.
    var shell: String?
    private var shape: Int?
    /// What it was last looked at in. Each phone has its own, by what is on its page.
    private var key: SiteColourKey?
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

    /// Its words are to be another size. What is drawn over it goes until it has been looked at again, as while it scrolls.
    func unsettle() {
        (isCurrent, marks.isHidden) = (false, true)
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
        self.key = key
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
    func ready(_ items: Set<String>, colours: [String: UInt32]) async {
        let others = colours.filter { !items.contains($0.key) }
        guard isCurrent, let reading, let picture, let key else { return }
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
    /// - Parameter map: The theme, when each thing is to have its name beside it.
    func show(picked: Set<String>, lit: Set<String>?, names map: SiteThemeMap? = nil, uses: SiteThemeUses? = nil, theme: CmsJSON? = nil) {
        marks.isHidden = !isCurrent
        showsNames = isCurrent && map != nil
        guard isCurrent, let picture else { return }
        marks.zoom = phone.glass?.transform.a ?? 1
        marks.show(picture.outlines(of: picked), lit: lit.map(picture.outlines))
        marks.show(map.map { tags(of: picture, $0, uses, theme).tags } ?? [], picked: picked)
    }

    /// The one thing under the pointer, by name, unless that stands beside it already.
    func point(at piece: SiteColourPicture.Piece?, named name: String?) {
        let isNamed = showsNames && piece.map { piece in named?.tags.tags.contains { $0.item == piece.item } ?? false } ?? false
        marks.point(at: piece, named: isNamed ? nil : name)
    }

    /// The name at a point, when they are shown.
    func tag(at point: CGPoint) -> SiteThemeTags.Tag? { showsNames && isCurrent ? named?.tags.tag(at: point) : nil }

    /// All that are shown.
    var tags: [SiteThemeTags.Tag] { showsNames && isCurrent ? named?.tags.tags ?? [] : [] }

    private func tags(of picture: SiteColourPicture, _ map: SiteThemeMap, _ uses: SiteThemeUses?, _ theme: CmsJSON?) -> SiteThemeTags {
        if let named, named.shape == shape, named.zoom == marks.zoom, named.map == map, named.isRead == (uses != nil) { return named.tags }
        let safe = phone.setup.insets, size = marks.bounds.size
        // Clear of the clock and the camera, though a title right under them has its tag beside it.
        let room = CGRect(x: 6, y: max(CGFloat(safe.top) - 10, 6), width: size.width - 12, height: size.height - max(CGFloat(safe.top) - 10, 6) - max(CGFloat(safe.bottom) * 0.6, 8))
        let shadows = SiteThemeTags.shadows(in: theme), pages = [phone.places.page ?? phone.pageId]
        let tab = reading?.tab
        func isThere(_ id: String) -> Bool {
            if id == SiteThemeMap.id(of: .tabBarSelected) { return tab != nil }
            if shadows.contains(id) { return false }
            // Named on other pages and not on this one. A shared style's, or one a function gives, may be anywhere.
            guard map.item(id)?.kind == .own, let places = uses?.places[id], !places.isEmpty else { return true }
            return places.keys.contains { place in if case .page(let page, _) = place { return pages.contains(page) || page == shell }; return true }
        }
        let made = SiteThemeTags(picture, of: map, in: room, bars: reading?.glass ?? [], gap: 8 / marks.zoom, isThere: isThere, size: marks.size)
        named = (made, shape, map, marks.zoom, uses != nil)
        return made
    }
}

/// What the theme editor draws over a phone. Two lines, a light one and a dark one, so they show on any colour.
@MainActor
private final class SiteThemeMarks: UIView {
    private let dim = CAShapeLayer(), halo = CAShapeLayer(), line = CAShapeLayer(), pointer = CAShapeLayer()
    /// Another colour under what is left of the screen without the items that have it. Changing it is one
    /// value for the graphics chip, where drawing the page again is a page's worth of work.
    private let paint = CALayer(), paintShape = CALayer()
    private let pill = UIView(), words = UILabel()
    private var names: [SiteThemeNameTag] = []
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

    /// How large a tag with these words is, in the phone's own points.
    func size(_ words: SiteThemeTags.Words) -> CGSize { SiteThemeNameTag.size(words).applying(CGAffineTransform(scaleX: 1 / max(zoom, 0.05), y: 1 / max(zoom, 0.05))) }

    /// The name of each thing beside it. Those of what is picked stand out.
    func show(_ tags: [SiteThemeTags.Tag], picked: Set<String>) {
        while names.count < tags.count {
            let tag = SiteThemeNameTag()
            names.append(tag)
            insertSubview(tag, belowSubview: pill)
        }
        for (index, view) in names.enumerated() {
            view.isHidden = index >= tags.count
            if index < tags.count { view.show(tags[index], isPicked: picked.contains(tags[index].item), zoom: max(zoom, 0.05)) }
        }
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

/// A name beside what has it, with a point towards that.
private final class SiteThemeNameTag: UIView {
    private let words = UILabel(), shape = CAShapeLayer()
    private static let side: CGFloat = 7, rise: CGFloat = 3.5, beak: CGFloat = 4
    private static let ink = UIColor(red: 0.11, green: 0.106, blue: 0.176, alpha: 0.96) // theme-exempt: a tag that shows on any site's colours

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        shape.lineWidth = 0.5
        shape.strokeColor = UIColor.white.withAlphaComponent(0.35).cgColor // theme-exempt: an edge for it on something as dark
        layer.addSublayer(shape)
        addSubview(words)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("made in code") }

    private static func text(_ words: SiteThemeTags.Words) -> NSAttributedString {
        let size = UIFont.ripul(.caption2).pointSize
        let out = NSMutableAttributedString(string: words.name, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: UIColor.white]) // theme-exempt: words on the tag's own ink
        if let follows = words.follows {
            out.append(NSAttributedString(string: " \u{2192} " + follows, attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.white.withAlphaComponent(0.72)])) // theme-exempt: as above
        }
        return out
    }

    static func size(_ words: SiteThemeTags.Words) -> CGSize {
        let text = text(words).boundingRect(with: CGSize(width: 400, height: 40), options: .usesLineFragmentOrigin, context: nil)
        return CGSize(width: ceil(text.width) + side * 2, height: ceil(text.height) + rise * 2)
    }

    func show(_ tag: SiteThemeTags.Tag, isPicked: Bool, zoom: CGFloat) {
        let size = Self.size(tag.words)
        transform = .identity
        bounds = CGRect(origin: .zero, size: size)
        transform = CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom)
        center = CGPoint(x: tag.frame.midX, y: tag.frame.midY)
        words.attributedText = Self.text(tag.words)
        words.frame = bounds.insetBy(dx: Self.side, dy: Self.rise)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = outline(tag, size, zoom).cgPath
        shape.fillColor = (isPicked ? UIColor.ripul(.accent) : Self.ink).cgColor
        CATransaction.commit()
    }

    private func outline(_ tag: SiteThemeTags.Tag, _ size: CGSize, _ zoom: CGFloat) -> UIBezierPath {
        let path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 6), half = Self.beak
        /// Along the tag's edge, across from the middle of the thing.
        let along = min(max((tag.piece.frame.midX - tag.frame.minX) * zoom, 12), size.width - 12), middle = size.height / 2
        func point(_ tip: CGPoint, _ a: CGPoint, _ b: CGPoint) {
            let beak = UIBezierPath()
            beak.move(to: a); beak.addLine(to: tip); beak.addLine(to: b); beak.close()
            path.append(beak)
        }
        switch tag.side {
        case .right: point(CGPoint(x: -half, y: middle), CGPoint(x: 0.3, y: middle - half), CGPoint(x: 0.3, y: middle + half))
        case .left: point(CGPoint(x: size.width + half, y: middle), CGPoint(x: size.width - 0.3, y: middle - half), CGPoint(x: size.width - 0.3, y: middle + half))
        case .below: point(CGPoint(x: along, y: -half), CGPoint(x: along - half, y: 0.3), CGPoint(x: along + half, y: 0.3))
        case .above: point(CGPoint(x: along, y: size.height + half), CGPoint(x: along - half, y: size.height - 0.3), CGPoint(x: along + half, y: size.height - 0.3))
        case .inside: break
        }
        return path
    }
}
#endif
