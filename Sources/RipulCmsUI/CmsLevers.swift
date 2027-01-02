import SwiftUI

// MARK: - Page and block levers (docs/plans/cms-home-records-levers.md)
//
// A page whose title is hidden, blocks that bleed edge to edge, a floating
// action button, and the built-in `{today}` and `{timeOfDay}` slots. Each is
// usable by any site; nothing here knows WAC.

/// How a bleeding block draws: whether it runs under the top safe area (its
/// content kept inside it) and which corners lose their radius.
struct CmsBleed: Equatable {
    /// Extra room at the top of the block's surface, so its content stays
    /// below the status bar while its surface runs under it.
    var underTop: CGFloat = 0
    var squareTop: Bool = true
    var squareBottom: Bool = true

    /// A sideways bleed in mid-page: every corner meets a side of the screen.
    static let sideways = CmsBleed()

    /// The first block of a title-hidden page, under the status bar. A block
    /// that bleeds is square at all four corners, wherever it is (the plan's
    /// rule, 9c15ebbcc): there is no special case for a header.
    static func underStatusBar(_ inset: CGFloat) -> CmsBleed {
        CmsBleed(underTop: inset, squareTop: true, squareBottom: true)
    }

    /// The block's shape with the corners that meet the screen squared.
    func shape(radius: CGFloat) -> UnevenRoundedRectangle {
        let top = squareTop ? 0 : radius
        let bottom = squareBottom ? 0 : radius
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                      bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
    }
}

private struct CmsPageMarginKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct CmsBleedKey: EnvironmentKey { static let defaultValue: CmsBleed? = nil }
private struct CmsScreenSidesKey: EnvironmentKey { static let defaultValue = EdgeInsets() }
private struct CmsTopBleedKey: EnvironmentKey { static let defaultValue: CmsTopBleed? = nil }
private struct CmsFloatingHostKey: EnvironmentKey { static let defaultValue = false }
private struct CmsOverTabBarKey: EnvironmentKey { static let defaultValue = false }
private struct CmsOverlapKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct CmsStackGapKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct CmsPinnedFlowKey: EnvironmentKey { static let defaultValue: String? = nil }

/// Which block of a page bleeds under the status bar, and by how much.
struct CmsTopBleed: Equatable {
    var blockId: String
    var inset: CGFloat
}

extension EnvironmentValues {
    /// The page's side margin, which a bleeding block gives back.
    var cmsPageMargin: CGFloat {
        get { self[CmsPageMarginKey.self] }
        set { self[CmsPageMarginKey.self] = newValue }
    }

    /// Set on a bleeding block: how its own surface draws.
    var cmsBleed: CmsBleed? {
        get { self[CmsBleedKey.self] }
        set { self[CmsBleedKey.self] = newValue }
    }

    /// What the screen keeps clear at its sides, where a page's list stands in from them and its blocks can't tell: on an iPhone Duo
    /// the clock, the camera and the bars are there. A bleeding block's colour goes on under it (`cmsToScreenSides`).
    var cmsScreenSides: EdgeInsets {
        get { self[CmsScreenSidesKey.self] }
        set { self[CmsScreenSidesKey.self] = newValue }
    }

    /// The page's first block when it bleeds on a title-hidden page.
    var cmsTopBleed: CmsTopBleed? {
        get { self[CmsTopBleedKey.self] }
        set { self[CmsTopBleedKey.self] = newValue }
    }

    /// True on a page with the app's tab bar under it, where the round button stands `button.floating.lift` higher.
    var cmsOverTabBar: Bool {
        get { self[CmsOverTabBarKey.self] }
        set { self[CmsOverTabBarKey.self] = newValue }
    }

    /// True where the page draws its floating action button (its overlay).
    var cmsFloatingHost: Bool {
        get { self[CmsFloatingHostKey.self] }
        set { self[CmsFloatingHostKey.self] = newValue }
    }

    /// `overlap`: the empty surface a block's own surface adds at its bottom.
    var cmsOverlap: CGFloat {
        get { self[CmsOverlapKey.self] }
        set { self[CmsOverlapKey.self] = newValue }
    }

    /// The gap of the stack a block sits in (an overlap absorbs it).
    var cmsStackGap: CGFloat {
        get { self[CmsStackGapKey.self] }
        set { self[CmsStackGapKey.self] = newValue }
    }

    /// The pinned block (`pin: 'behind'`) whose place in the scroll content
    /// is held by an invisible copy; the page draws it fixed behind.
    var cmsPinnedFlowId: String? {
        get { self[CmsPinnedFlowKey.self] }
        set { self[CmsPinnedFlowKey.self] = newValue }
    }
}

/// A bleeding surface's colour, on under what the screen keeps clear at its sides. It stopped short there: a strip of the page
/// stood beside every header on an iPhone Duo, with a white clock on it that a light page swallowed (29 December 2026).
private struct CmsToScreenSides: ViewModifier {
    let bleeds: Bool
    @Environment(\.cmsScreenSides) private var sides

    func body(content: Content) -> some View {
        content
            .padding(.leading, bleeds ? -sides.leading : 0)
            .padding(.trailing, bleeds ? -sides.trailing : 0)
            // Where it does stand at the safe area's own edge: a form, a page's fixed header.
            .ignoresSafeArea(edges: bleeds ? .horizontal : [])
    }
}

extension View {
    /// For a background only: what stands on it keeps clear of the sides, as the page does.
    func cmsToScreenSides(_ bleeds: Bool = true) -> some View { modifier(CmsToScreenSides(bleeds: bleeds)) }
}

/// Applies a block frame's `bleed`: the page's side margins given back, and
/// for the first block of a title-hidden page, the room under the status
/// bar. The block's own surface reads `cmsBleed` for its corners and inset.
struct CmsBleedModifier: ViewModifier {
    let block: CmsBlock
    @Environment(\.cmsPageMargin) private var margin
    @Environment(\.cmsTopBleed) private var topBleed
    @Environment(\.cmsStackGap) private var gap
    @Environment(\.cmsPinnedHeight) private var place

    func body(content: Content) -> some View {
        if block.frame?.bleed == true {
            if let top = topBleed, top.blockId == block.id {
                content
                    .environment(\.cmsBleed, .underStatusBar(top.inset))
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        let short = CmsPinnedPlaceHeight.short(height, of: margin + top.inset + (block.frame?.overlap.map { CGFloat($0) + gap } ?? 0))
                        if let place, place.short != short { place.short = short }
                    }
                    .padding(.horizontal, -margin)
                    .padding(.top, -(margin + top.inset))
            } else {
                content
                    .environment(\.cmsBleed, .sideways)
                    .padding(.horizontal, -margin)
            }
        } else {
            content
        }
    }
}

/// Applies a block frame's `overlap: N`: its surface grows by N at the
/// bottom (the surface reads `cmsOverlap`), and the block gives back N plus
/// the stack's gap, so the next block's top sits exactly N above the
/// surface's bottom, drawn over it. The block's own content is never covered.
struct CmsOverlapModifier: ViewModifier {
    let block: CmsBlock
    @Environment(\.cmsStackGap) private var gap

    func body(content: Content) -> some View {
        if let n = block.frame?.overlap.map({ CGFloat($0) }) {
            if CmsLevers.overlapGrowsSurface(block) {
                content
                    .environment(\.cmsOverlap, n)
                    .padding(.bottom, -(n + gap))
            } else {
                // No surface to grow: the frame grows, transparent.
                content
                    .padding(.bottom, n)
                    .padding(.bottom, -(n + gap))
            }
        } else {
            content
        }
    }
}

/// `pin: 'behind'`: in the page's list the pinned block is an invisible copy
/// that holds its place and reports where its content starts and where its
/// surface ends; the page draws the real one beneath the list
/// (`CmsPinnedLayers`).
struct CmsPinnedPlaceModifier: ViewModifier {
    let block: CmsBlock
    @Environment(\.cmsPinnedFlowId) private var pinnedId
    @Environment(\.cmsTopBleed) private var topBleed
    @Environment(\.cmsStackGap) private var gap
    @Environment(\.cmsPageMargin) private var margin
    @Environment(\.cmsPinnedHeight) private var pinnedHeight
    @Environment(\.cmsPinnedGeometryReport) private var report
    @Environment(\.cmsHeaderPart) private var part

    func body(content: Content) -> some View {
        if pinnedId == block.id, part == .rest {
            // Drawn here, in the room the place below would have had, and measured for the one that is fixed over it, which has no more
            // than a row of it. One that nothing cuts into is followed at its foot there, with no gap.
            content.padding(.bottom, block.frame?.overlap == nil ? -gap : 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [pinnedHeight] in pinnedHeight?.value = $0 }
        } else if pinnedId == block.id {
            // A top bleed's negative padding leaves its frame where the block
            // would have started; its content starts a margin above, at the
            // top of the page's content, below the status bar.
            let raised = topBleed?.blockId == block.id && block.frame?.bleed == true ? margin : 0
            // The overlap modifier gave back the overlap and the gap below.
            let given = block.frame?.overlap.map { CGFloat($0) + gap } ?? 0
            CmsPinnedPlace(height: pinnedHeight ?? CmsPinnedPlaceHeight(), raised: raised, given: given, report: report)
        } else {
            content
        }
    }
}

/// The held place: an empty frame the real block's height, not a copy (a
/// copy kept its own state, a calendar's month, and so its own height). It
/// alone follows the height, so a block whose height follows a gesture
/// redraws this and not the list.
private struct CmsPinnedPlace: View {
    @ObservedObject var height: CmsPinnedPlaceHeight
    let raised: CGFloat
    let given: CGFloat
    let report: CmsPinnedGeometryReport?

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: max(0, height.value ?? 0))
            .accessibilityHidden(true)
            // Measured and handed straight to the layers, not as a preference: one
            // changed in the frame that read it, SwiftUI dropped the later values,
            // and a stale place hid WAC Next's Home cards (3 November 2026).
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CmsPinnedSpace.name)) } action: { frame in
                report?.send(CmsPinnedGeometry(contentTop: frame.minY - raised, surfaceBottom: frame.maxY + given))
            }
    }
}

/// The list of a page whose header ends in the room kept clear at the top (`CmsFixedPageBand`, `CmsPinnedLayers`). Its place there is
/// less than nothing, which no view can be, so the whole list starts that much higher.
struct CmsPinnedLift: ViewModifier {
    @Environment(\.cmsPinnedHeight) private var height

    func body(content: Content) -> some View { content.modifier(Lift(height: height ?? CmsPinnedPlaceHeight())) }

    private struct Lift: ViewModifier {
        @ObservedObject var height: CmsPinnedPlaceHeight
        func body(content: Content) -> some View { content.padding(.top, min(0, height.value ?? 0) + height.short) }
    }
}

/// The spacer and cover must follow the same motion. A card header can
/// measure very tall while a tab is narrow, then reflow as its query loads.
/// Apply those measurements immediately, and a section's too: its words and
/// timers come in with their query, and a header that grew into place on every
/// first opening read as unfinished. Other blocks retain their existing
/// resize animation, including a calendar switching to its slim row, alone or
/// in a section.
struct CmsPinnedResize {
    private let animated: Bool

    init(block: CmsBlock) {
        animated = block.type != "cards" && (block.type != "section" || Self.holdsCalendar(block))
    }

    private static func holdsCalendar(_ block: CmsBlock) -> Bool {
        block.type.lowercased().contains("calendar") || block.children.map(holdsCalendar) ?? false
    }

    private static func holdsCalendar(_ blocks: CmsPageBlocks) -> Bool {
        switch blocks {
        case .list(let items, _), .carousel(let items, _): return items.contains { holdsCalendar($0) }
        case .canvas(let items, _, _, _): return items.contains { holdsCalendar($0) }
        case .template(_, let slots, _), .sidebar(_, let slots, _): return slots.values.contains { holdsCalendar($0) }
        }
    }

    func animation(measured: Bool, live: Bool) -> Animation? {
        animated && measured && !live ? .snappy : nil
    }
}

/// The pinned block's height for its place, as an object the place observes.
/// Not the height itself in the environment: a value that changed every frame
/// (a calendar's height following a swipe) reached every UIKit view in the
/// list, each one's traits updated every frame.
final class CmsPinnedPlaceHeight: ObservableObject {
    @Published var value: CGFloat?
    /// Nothing or less: how far a header ends above where the list would start, as one beside an open iPhone Duo's clock does. Its
    /// place is then nothing, and the list is lifted by this (`CmsPinnedLift`).
    @Published var short: CGFloat = 0

    /// A header of this height that gives back this much room: at the top of the screen, and for what cuts into it.
    static func short(_ height: CGFloat, of room: CGFloat) -> CGFloat { min(0, height - room) }
}

/// What a copy of a page's header is of it. A header too tall to stay over its page (`CmsFixedPageBand`) is drawn twice: in the page, which
/// it scrolls away with, and fixed at the top, where only Back's row and the fill behind it are drawn, cut off under that row. So all of it
/// is in one of the two, to press, to be read out and to put in the system's bar.
enum CmsHeaderPart: Equatable { case whole, row, rest }

extension EnvironmentValues {
    /// Set by a pushed page on its header (`CmsMastheadBlockView`) and on what scrolls under it.
    @Entry var cmsHeaderPart: CmsHeaderPart = .whole
}

private struct CmsPinnedHeightEnvKey: EnvironmentKey { static let defaultValue: CmsPinnedPlaceHeight? = nil }

extension EnvironmentValues {
    var cmsPinnedHeight: CmsPinnedPlaceHeight? {
        get { self[CmsPinnedHeightEnvKey.self] }
        set { self[CmsPinnedHeightEnvKey.self] = newValue }
    }
}

/// A page's header filled with the site's gradient, and the block right under it when that bleeds and has the gradient too: one
/// sweep over the two, as each with its own ends in a line where they meet. The header draws its part (`CmsMastheadFill`), the
/// block the rest (`CmsGradientGround`).
struct CmsJoinedBand: Equatable {
    /// The block right under the header, if it goes on from it: one with no gradient never says how tall it is, and the header's
    /// is then its own.
    let blockId: String
    let heights: CmsJoinedHeights

    static func == (a: CmsJoinedBand, b: CmsJoinedBand) -> Bool { a.blockId == b.blockId && a.heights === b.heights }
}

/// How far down the header the block starts, and how tall it is. An object the two fills observe, as a calendar's height follows a
/// swipe between its months.
final class CmsJoinedHeights: ObservableObject {
    @Published var above: CGFloat = 0
    @Published var below: CGFloat = 0
}

private struct CmsJoinedBandKey: EnvironmentKey { static let defaultValue: CmsJoinedBand? = nil }

extension EnvironmentValues {
    /// Set on what scrolls under a page's header (`CmsFixedPageBand`).
    var cmsJoinedBand: CmsJoinedBand? {
        get { self[CmsJoinedBandKey.self] }
        set { self[CmsJoinedBandKey.self] = newValue }
    }
}

/// The site's gradient behind a block: its own, or the rest of the page's header's where the block goes on from that.
struct CmsGradientGround<Ground: Shape>: View {
    let theme: CmsPortalTheme
    let blockId: String
    let shape: Ground
    @Environment(\.cmsJoinedBand) private var joined

    var body: some View {
        if let joined, joined.blockId == blockId {
            Rest(theme: theme, shape: shape, heights: joined.heights)
        } else {
            // scroll-ok: one behind the whole block, whose size a gradient from corner to corner is worked out from
            GeometryReader { shape.fill(theme.gradient(across: $0.size)) }
        }
    }

    private struct Rest: View {
        let theme: CmsPortalTheme
        let shape: Ground
        @ObservedObject var heights: CmsJoinedHeights

        var body: some View {
            // scroll-ok: one behind the whole block, as above
            GeometryReader { place in
                let (width, height) = (place.size.width, place.size.height)
                shape.fill(theme.gradient(across: CGSize(width: width, height: heights.above + height), from: heights.above, height: height))
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if heights.below != $0 { heights.below = $0 } }
            .onDisappear { heights.below = 0 }
        }
    }
}

/// The pinned page content's coordinate space.
enum CmsPinnedSpace { static let name = "cms.page.content" }

/// Where the page starts covering its pinned block, in scroll content
/// points: the top of what follows (the surface's bottom less the overlap),
/// and the kept line (`pinKeep`), which moves down the content as it scrolls.
struct CmsPinnedCover: Equatable {
    var coverTop: CGFloat
    var keepTop: CGFloat?
}

private struct CmsPinnedCoverKey: EnvironmentKey { static let defaultValue: CmsPinnedCover? = nil }

extension EnvironmentValues {
    /// Set inside the pinned block: a pager there takes only drags that
    /// start where the page doesn't cover it.
    var cmsPinnedCover: CmsPinnedCover? {
        get { self[CmsPinnedCoverKey.self] }
        set { self[CmsPinnedCoverKey.self] = newValue }
    }
}

/// Set by a pinned block while its height follows a gesture frame by frame
/// (a calendar growing a week as a six-week month slides in): what follows
/// then takes each height at once, as easing it would leave it behind.
final class CmsPinnedLiveResize: ObservableObject {
    @Published var active = false
}

private struct CmsPinnedLiveResizeKey: EnvironmentKey { static let defaultValue: CmsPinnedLiveResize? = nil }

extension EnvironmentValues {
    /// Set inside the pinned block (`CmsPinnedLayers`).
    var cmsPinnedLiveResize: CmsPinnedLiveResize? {
        get { self[CmsPinnedLiveResizeKey.self] }
        set { self[CmsPinnedLiveResizeKey.self] = newValue }
    }
}

/// Where the pinned block sits in the page's scroll content, at rest.
struct CmsPinnedGeometry: Equatable {
    /// Bound the area that actually stays above the list. A large scrolling
    /// hero with a small retained strip can still keep the strip visible.
    static func canKeep(_ line: CGFloat?, viewport: CGFloat) -> Bool {
        guard let line else { return true }
        return viewport > 0 && line <= viewport * 0.52 && viewport - line >= leastRoom
    }

    /// What a page needs under what stays at its top: three rows or so.
    static let leastRoom: CGFloat = 220

    /// A pushed page's header stays for as long as the page has that room, however much of the screen it takes: one with a large figure in
    /// it is over half of a small iPhone. At the largest text sizes a row is as tall as three, and the half is the page's. One that has let
    /// go (`isAway`) takes a little more room to come back: its height is then read off another copy of it, and at the very line a
    /// fraction between the two would have it change places for good.
    static func canKeep(header line: CGFloat, viewport: CGFloat, largeText: Bool, isAway: Bool = false) -> Bool {
        let line = isAway ? line + 12 : line
        return largeText ? canKeep(line, viewport: viewport) : viewport - line >= leastRoom
    }

    /// Whether a slim header is over a page scrolled this far: once what follows the page's first block, which starts at `next`, has come
    /// up to where the header ends (`header`, from under the status bar), or, on a page whose first block isn't pinned, once as much of the
    /// page has gone. Never at its top; and one that is in takes a few points to go, or a finger resting on the line would have it flicker.
    static func comesIn(scrolled: CGFloat, next: CGFloat?, header: CGFloat, isIn: Bool) -> Bool {
        let line = next.map { max(0, $0 - header) } ?? max(0, header)
        return scrolled > max(1, line - (isIn ? 4 : 0))
    }

    /// The top of its content: below the status bar's area for a top bleed.
    var contentTop: CGFloat
    /// The bottom of its surface, overlap included: where a sheet starts.
    var surfaceBottom: CGFloat
}

/// Where the place hands its geometry to the layers that draw the block.
struct CmsPinnedGeometryReport {
    let send: (CmsPinnedGeometry) -> Void
}

private struct CmsPinnedGeometryReportKey: EnvironmentKey { static let defaultValue: CmsPinnedGeometryReport? = nil }

extension EnvironmentValues {
    /// Set on the list by `CmsPinnedLayers`.
    var cmsPinnedGeometryReport: CmsPinnedGeometryReport? {
        get { self[CmsPinnedGeometryReportKey.self] }
        set { self[CmsPinnedGeometryReportKey.self] = newValue }
    }
}

/// How far the page has scrolled from its top (negative while pulled down),
/// read from the scroll view itself.
@MainActor
final class CmsScrollTracker: ObservableObject {
    @Published var scrolled: CGFloat = 0
    /// Where what follows a pinned first block starts, in the page's own points. Read as the page is scrolled, never drawn from.
    var coverTop: CGFloat?
}

#if os(iOS)
/// Watches the scroll view it sits in and publishes how far it has scrolled.
struct CmsScrollTrackerProbe: UIViewRepresentable {
    let tracker: CmsScrollTracker

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.isAccessibilityElement = false
        probe.tracker = tracker
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) { probe.tracker = tracker }

    final class Probe: UIView {
        weak var tracker: CmsScrollTracker?
        private weak var scrollView: UIScrollView?
        private var observation: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            guard let found = view as? UIScrollView, found !== scrollView else { return }
            scrollView = found
            observation = found.observe(\.contentOffset, options: [.initial, .new]) { [weak self] scroll, _ in
                let scrolled = scroll.contentOffset.y + scroll.adjustedContentInset.top
                MainActor.assumeIsolated {
                    if self?.tracker?.scrolled != scrolled { self?.tracker?.scrolled = scrolled }
                }
            }
        }
    }
}
#endif

/// The page's scroll content with a pinned block (`pin: 'behind'`):
/// - the real block drawn beneath the page's list, moved by the scroll so it
///   stays where it is (never shrinking, fading or stretching), and taking
///   taps wherever nothing covers it;
/// - `pinCover: 'sheet'`: the list rides on one sheet of the page's
///   background (or of the colour it names, `color.paper`), from the bottom of the block's surface (overlap included)
///   to the end of the page, and at least a screen further;
/// - `pinKeep: K`: the top K points of the block's content are never covered;
///   the list is clipped there, and taps there reach the block.
struct CmsPinnedLayers<Pinned: View, List: View>: View {
    let frame: CmsBlockFrame?
    let resize: CmsPinnedResize
    let viewportHeight: CGFloat
    let tracker: CmsScrollTracker
    /// `pinUnder: rounded`: the corners kept at the cut, and how far in from the sides the cards start.
    var cutRadius: CGFloat = 0
    var cutInset: CGFloat = 16
    @ViewBuilder let pinned: () -> Pinned
    @ViewBuilder let list: () -> List
    @State private var geometry: CmsPinnedGeometry?
    /// The geometry for the cover and the list's taps: held while the
    /// block's height is live and caught up when it ends, as the cover is an
    /// environment value and one that changed every frame reached every
    /// UIKit view in the block.
    @State private var restingGeometry: CmsPinnedGeometry?
    /// Held, not observed: the place observes it.
    @State private var placeHeight = CmsPinnedPlaceHeight()
    @State private var liveResize = CmsPinnedLiveResize()

    var body: some View {
        // Only these two modifiers read the scroll, so a scroll redraws them
        // alone and not the page's blocks.
        // pinUnder: what follows is cut at the cover line (the surface's bottom less the overlap),
        // so it goes under the block there, as WAC's screens do; else at pinKeep from the top.
        let requested: CGFloat? = frame?.pinUnder != nil
            ? geometry.map { $0.surfaceBottom - CGFloat(frame?.overlap ?? 0) }
            : frame?.pinKeep.flatMap { k in geometry.map { $0.contentTop + CGFloat(k) } }
        // Keep the same view, measurements and touch boundary when the
        // header becomes inline. Only the scroll compensation and cut stop.
        let follows = CmsPinnedGeometry.canKeep(requested, viewport: viewportHeight)
        let keepTop = follows ? requested : nil
        let rounded = frame?.pinUnder == "rounded"
        let cover = frame?.pinCover
        ZStack(alignment: .top) {
            pinned()
                .modifier(CmsFollowScroll(tracker: tracker, enabled: follows))
                .environment(\.cmsPinnedCover, (follows ? restingGeometry : nil).map {
                    CmsPinnedCover(coverTop: $0.surfaceBottom - CGFloat(frame?.overlap ?? 0), keepTop: keepTop)
                })
                .environment(\.cmsPinnedLiveResize, liveResize)
                // CmsPinnedHeightReport writes the block's height here; the place observes it.
                .environment(\.cmsPinnedHeight, placeHeight)
            list()
                // At its own height. These layers offer the list the whole height it asked for, and its stacks share an offer out:
                // a home page of cards cut one off at the top and lost a line of another (30 December 2026).
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.cmsPinnedHeight, placeHeight)
                .environment(\.cmsPinnedGeometryReport, CmsPinnedGeometryReport { take($0) })
                .background(alignment: .top) {
                    if let cover, let top = geometry?.surfaceBottom {
                        CmsPageSheet(fill: cover == "sheet" ? nil : cover)
                            .padding(.top, top)
                            .padding(.bottom, -viewportHeight)
                            .padding(.horizontal, -1)
                    }
                }
                // A sheet or a kept strip: the list takes taps only where it
                // covers the block. Clear without a strip: the list's own
                // shapes decide, so the block shows and takes taps between cards.
                .modifier(CmsPinnedListClip(tracker: tracker, keepTop: keepTop,
                                            radius: rounded ? cutRadius : 0, inset: cutInset,
                                            travel: frame?.pinUnder == "straight" ? CGFloat(frame?.overlap ?? 0) : 0,
                                            hitTop: cover != nil || requested != nil
                                                ? restingGeometry.map { $0.surfaceBottom - CGFloat(frame?.overlap ?? 0) } : nil))
        }
        .coordinateSpace(name: CmsPinnedSpace.name)
        // Once known, a change eases with the block (a calendar switching to
        // its slim row eases `.snappy`), so what follows and the sheet move
        // with it rather than jumping ahead of it. A height following a
        // gesture (a calendar's swipe between months of five and six weeks)
        // is taken at once, frame by frame.
        .onReceive(liveResize.$active.removeDuplicates()) { active in
            if !active { restingGeometry = geometry }
        }
    }

    /// The place's geometry, whenever it changes.
    private func take(_ new: CmsPinnedGeometry) {
        guard new != geometry else { return }
        withAnimation(resize.animation(measured: geometry != nil, live: liveResize.active)) {
            geometry = new
        }
        if restingGeometry == nil || !liveResize.active { restingGeometry = new }
        tracker.coverTop = new.surfaceBottom - CGFloat(frame?.overlap ?? 0)
    }
}

/// A pinned block's sheet: the colour it names, else the site's page background, else the system's.
/// It observes the runtime, so it follows a live switch to dark mode.
struct CmsPageSheet: View {
    var fill: String? = nil
    @EnvironmentObject private var runtime: CmsRuntime

    var body: some View {
        if let fill = runtime.fill(fill) {
            Rectangle().fill(fill)
        } else {
            runtime.theme.setsPageBackground ? runtime.theme.background : Color.ripul(system: .systemBackground)
        }
    }
}

/// Moves the pinned block by the scroll, so it stays where it is on screen.
struct CmsFollowScroll: ViewModifier {
    @ObservedObject var tracker: CmsScrollTracker
    var enabled = true
    /// -1 for something behind a list, to go with it.
    var by: CGFloat = 1
    func body(content: Content) -> some View { content.offset(y: enabled ? tracker.scrolled * by : 0) }
}

/// Tells `tracker` how far the list this is on has been scrolled from its top, while `isOn`. Before iOS 18 nothing says, and it stays 0.
struct CmsScrollReading: ViewModifier {
    let tracker: CmsScrollTracker
    let isOn: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { [isOn] scroll in
                isOn ? max(0, scroll.contentOffset.y + scroll.contentInsets.top) : 0
            } action: { _, scrolled in
                if tracker.scrolled != scrolled { tracker.scrolled = scrolled }
            }
        } else { content }
    }
}

/// Where the list (and its sheet) can be drawn and tapped:
/// - `pinKeep` clips the drawing at the kept line, which moves down the list
///   as it scrolls;
/// - taps are limited to below both the kept line and the top of what
///   follows the pinned block (`hitTop`). A clip alone doesn't stop taps
///   (rows hidden under the strip still took them), and a hit shape that
///   started higher would make the list's empty space catch taps meant for
///   the block's uncovered part. Above `hitTop` there is only the block and
///   the overlap's empty surface, so nothing of the list is lost.
struct CmsPinnedListClip: ViewModifier {
    @ObservedObject var tracker: CmsScrollTracker
    let keepTop: CGFloat?
    var radius: CGFloat = 0
    var inset: CGFloat = 0
    /// As `CmsLappedList`'s.
    var travel: CGFloat = 0
    let hitTop: CGFloat?

    func body(content: Content) -> some View {
        let cut = keepTop.map { $0 + tracker.scrolled + CmsLappedList.lowered(tracker.scrolled, travel: travel) }
        if let hit = CmsPinnedListClip.hitLine(cut: cut, hitTop: hitTop) {
            content
                .clipShape(CmsBelowLine(cut: cut, radius: radius, inset: inset))
                .contentShape(CmsBelowLine(cut: hit))
        } else {
            content
        }
    }

    /// The line the list takes taps below, in its own points; nil = no limit.
    static func hitLine(cut: CGFloat?, hitTop: CGFloat?) -> CGFloat? {
        switch (cut, hitTop) {
        case let (c?, h?): return max(c, h)
        case let (c?, nil): return c
        case let (nil, h?): return h
        default: return nil
        }
    }
}

/// Everything below a line (all of it when there is none), reaching well past
/// the sides and bottom so bleeding blocks and the sheet aren't cut.
struct CmsBelowLine: Shape {
    var cut: CGFloat?
    /// `pinUnder: rounded`: a card's top corners kept at the line, the cards `inset`
    /// from the sides; below the corners the full width again, so shadows aren't cut.
    var radius: CGFloat = 0
    var inset: CGFloat = 0
    /// What the screen keeps clear at its sides, when `rect` is the whole of it: the cards stand in from that.
    var sides = EdgeInsets()

    func path(in rect: CGRect) -> Path {
        let top = cut ?? rect.minY - 10_000
        guard radius > 0, cut != nil else {
            return Path(CGRect(x: rect.minX - 1_000, y: top, width: rect.width + 2_000,
                               height: max(0, rect.maxY + 20_000 - top)))
        }
        var path = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: radius, style: .continuous)
            .path(in: CGRect(x: rect.minX + sides.leading + inset, y: top, width: max(0, rect.width - sides.leading - sides.trailing - inset * 2), height: radius * 2))
        path.addRect(CGRect(x: rect.minX - 1_000, y: top + radius, width: rect.width + 2_000,
                            height: max(0, rect.maxY + 20_000 - top - radius)))
        return path
    }
}

/// What is drawn of a list that goes under a header, and what of it can be pressed. At rest its first card laps over the header (`overlap`); as the
/// page goes up the line comes down with it to the header's own edge, so no card is seen there cut off square. That is for a list of cards
/// (`straight`): one card with its corners kept (`rounded`) laps over the header however far it goes. The line moves while the page goes that
/// far and then no more. Before iOS 18 nothing says how far a page has gone, and it stays where it was.
struct CmsLappedList: ViewModifier {
    /// Where it is cut, in the screen's points.
    let line: CmsBelowLine
    /// The same line in the list's own, for what is pressed.
    let hitTop: CGFloat?
    /// How far the line comes down: the overlap, or 0 for one that stays.
    let travel: CGFloat
    @State private var lowered: CGFloat = 0

    /// The line's way down for a page scrolled this far from its top. One pulled down further than that is at rest.
    static func lowered(_ scrolled: CGFloat, travel: CGFloat) -> CGFloat { min(max(0, scrolled), travel) }

    func body(content: Content) -> some View {
        let down = min(lowered, travel)
        following(content)
            .mask { CmsBelowLine(cut: line.cut.map { $0 + down }, radius: line.radius, inset: line.inset, sides: line.sides).ignoresSafeArea() }
            .contentShape(CmsBelowLine(cut: hitTop.map { $0 + down }))
    }

    @ViewBuilder
    private func following(_ content: Content) -> some View {
        if #available(iOS 18, macOS 15, *) {
            content.onScrollGeometryChange(for: CGFloat.self) { [travel] scroll in
                Self.lowered(scroll.contentOffset.y + scroll.contentInsets.top, travel: travel)
            } action: { _, down in lowered = down }
        } else { content }
    }
}

/// Everything above a line (all of it when there is none), past the sides and the top as `CmsBelowLine` is past the bottom.
struct CmsAboveLine: Shape {
    var cut: CGFloat?

    func path(in rect: CGRect) -> Path {
        let bottom = cut ?? rect.maxY + 10_000
        return Path(CGRect(x: rect.minX - 1_000, y: rect.minY - 1_000, width: rect.width + 2_000, height: max(0, bottom - rect.minY + 1_000)))
    }
}

enum CmsLevers {
    /// Out of the page's flow: hidden, not on phones, the tab bar (drawn as
    /// the system's bar) or a floating action button (drawn over the page).
    /// Such a block takes no place in its list.
    static func outOfFlow(_ block: CmsBlock) -> Bool {
        if block.hidden == true { return true }
        if let on = block.visibleOn, !on.isEmpty, !on.contains("mobile") { return true }
        if block.type == CmsTabBarConfig.blockType { return true }
        return isFloatingButton(block) || isToolbarButton(block) || isPinnedPageTabs(block)
    }

    /// A trailing, bottom-pinned host slot can hold actions outside a page's
    /// scroll view. Preserve the list frame on the scrolling content only.
    /// Nested lists (including drawers) have their own placement rules.
    static func pageParts(_ blocks: CmsPageBlocks?) -> (body: CmsPageBlocks?, footer: CmsBlock?) {
        guard case let .list(items, frame)? = blocks, let last = items.last,
              last.type == "hostSlot", last.frame?.pin == "bottom", last.frame?.size != "fill",
              !outOfFlow(last) else { return (blocks, nil) }
        return (.list(items: Array(items.dropLast()), frame: frame), last)
    }

    /// The page's pinned block: its first, when its frame has `pin: 'behind'`.
    static func pinnedBlock(_ blocks: CmsPageBlocks?) -> CmsBlock? {
        firstBlock(blocks).flatMap { $0.frame?.pin == "behind" ? $0 : nil }
    }

    /// Whether `overlap` grows a surface of the block: the frame's own fill,
    /// or the face of a cards block or a calendar. Any other block grows its
    /// frame, transparent (the plan's settled rule).
    static func overlapGrowsSurface(_ block: CmsBlock) -> Bool {
        block.frame?.background != nil || block.type == "cards" || block.type == "simpleCalendar" || block.type == "masthead"
    }

    static func isFloatingButton(_ block: CmsBlock) -> Bool {
        block.type == "actionButton" && block.props.string("placement") == "floating"
    }

    static func isToolbarButton(_ block: CmsBlock) -> Bool {
        block.type == "actionButton" && block.props.string("placement") == "toolbar"
    }

    /// Whether any tab of a `pageTabs` block shows another page of the site.
    static func tabsShowPages(_ block: CmsBlock) -> Bool {
        block.props["tabs"]?.arrayValue?.contains { $0.objectValue?.string("page")?.isEmpty == false } == true
    }

    /// Tabs with pages under them stay where they are: the page scrolls, and pinned above the scroll view it couldn't.
    static func isPinnedPageTabs(_ block: CmsBlock) -> Bool {
        block.type == "pageTabs" && block.props.bool("pinned") == true && !tabsShowPages(block)
    }

    /// Toolbar action buttons lifted into the native iOS navigation bar (`placement: "toolbar"`).
    static func toolbarButtons(_ blocks: CmsPageBlocks?) -> [CmsBlock] {
        var out: [CmsBlock] = []
        func walk(_ container: CmsPageBlocks?) {
            switch container {
            case .list(let items, _)?, .canvas(let items, _, _, _)?, .carousel(let items, _)?:
                for item in items where item.hidden != true {
                    if isToolbarButton(item) { out.append(item) }
                    walk(item.children)
                }
            case .template(_, let slots, _)?, .sidebar(_, let slots, _)?:
                for key in slots.keys.sorted(by: { ($0 == "main" ? 0 : 1, $0) < ($1 == "main" ? 0 : 1, $1) }) {
                    walk(slots[key])
                }
            default:
                break
            }
        }
        walk(blocks)
        return out
    }

    /// Pinned segmented `pageTabs` block lifted above the scroll view (`pinned: true`).
    static func pinnedTabs(_ blocks: CmsPageBlocks?) -> CmsBlock? {
        func search(_ container: CmsPageBlocks?) -> CmsBlock? {
            switch container {
            case .list(let items, _)?, .canvas(let items, _, _, _)?, .carousel(let items, _)?:
                for item in items where item.hidden != true {
                    if isPinnedPageTabs(item) { return item }
                    if let found = search(item.children) { return found }
                }
                return nil
            case .template(_, let slots, _)?, .sidebar(_, let slots, _)?:
                for key in slots.keys.sorted(by: { ($0 == "main" ? 0 : 1, $0) < ($1 == "main" ? 0 : 1, $1) }) {
                    if let found = search(slots[key]) { return found }
                }
                return nil
            default:
                return nil
            }
        }
        return search(blocks)
    }

    /// First visible (not hidden, not closed by pageTabs) `comments` block with `composerPlacement: "stickyBottom"`.
    @MainActor
    static func stickyBottomComments(_ blocks: CmsPageBlocks?, runtime: CmsRuntime) -> CmsBlock? {
        func search(_ container: CmsPageBlocks?) -> CmsBlock? {
            switch container {
            case .list(let items, _)?, .canvas(let items, _, _, _)?, .carousel(let items, _)?:
                for item in items where item.hidden != true {
                    if runtime.isTabHidden(item) { continue }
                    if item.type == "comments",
                       item.props.string("composerPlacement") == "stickyBottom",
                       let mut = item.props.string("mutationSlug"), !mut.isEmpty {
                        return item
                    }
                    if let found = search(item.children) { return found }
                }
                return nil
            case .template(_, let slots, _)?, .sidebar(_, let slots, _)?:
                for key in slots.keys.sorted(by: { ($0 == "main" ? 0 : 1, $0) < ($1 == "main" ? 0 : 1, $1) }) {
                    if let found = search(slots[key]) { return found }
                }
                return nil
            default:
                return nil
            }
        }
        return search(blocks)
    }

    /// The page's first block in reading order that takes room: a bleeding
    /// one reaches the top only when nothing sits above it.
    static func firstBlock(_ blocks: CmsPageBlocks?) -> CmsBlock? {
        switch blocks {
        case .list(let items, _)?, .canvas(let items, _, _, _)?, .carousel(let items, _)?:
            return items.first { !outOfFlow($0) }
        case .template(_, let slots, _)?, .sidebar(_, let slots, _)?:
            return firstBlock(slots["main"] ?? slots.values.first)
        default:
            return nil
        }
    }

    /// The page's floating action button: the first action button with
    /// `placement: 'floating'`, anywhere in the page (one per page).
    static func floatingButton(_ blocks: CmsPageBlocks?) -> CmsBlock? {
        func search(_ container: CmsPageBlocks?) -> CmsBlock? {
            switch container {
            case .list(let items, _)?, .canvas(let items, _, _, _)?, .carousel(let items, _)?:
                for item in items where item.hidden != true {
                    if isFloatingButton(item) { return item }
                    if let found = search(item.children) { return found }
                }
                return nil
            case .template(_, let slots, _)?, .sidebar(_, let slots, _)?:
                // The main region first: on a sidebar page the page's levers are its.
                for key in slots.keys.sorted(by: { ($0 == "main" ? 0 : 1, $0) < ($1 == "main" ? 0 : 1, $1) }) {
                    if let found = search(slots[key]) { return found }
                }
                return nil
            default:
                return nil
            }
        }
        return search(blocks)
    }

    // MARK: Built-in slots

    /// The device's clock, replaceable in tests.
    static var now: () -> Date {
        get { CmsSlots.now }
        set { CmsSlots.now = newValue }
    }

    /// `{today}` and `{timeOfDay}`: today's date (formatted with the slot's
    /// own format, unset = `d MMM yyyy`) and "morning" before 12:00,
    /// "afternoon" before 18:00, else "evening", on the viewer's clock and
    /// calendar. nil for any other name.
    static func builtIn(_ name: String, format: String?, now: Date = CmsLevers.now(),
                        calendar: Calendar = CmsCalendar.current) -> String? {
        CmsSlots.builtIn(name, format: format, now: now, calendar: calendar)
    }

    /// `groupDefaultExpanded`: AG Grid's depth. The iPhone list has one level
    /// of groups, so any depth but 0 starts them open.
    static func groupsStartOpen(_ depth: Double?) -> Bool {
        guard let depth else { return false }
        return depth != 0
    }
}
