import SwiftUI

extension CmsCardsProps.Carousel {
    /// `centered`: the card on show stands in the middle at a width of its own, with those beside it at both sides, smaller and paler
    /// (docs/architecture/cmsCards.md). `carouselCentered` and `centeredLook` in `cmsCards.ts`, held to the same cases.
    struct Centered: Equatable {
        var cardWidth: CGFloat
        var sideScale: CGFloat = 0.85
        var sideOpacity: CGFloat = 1

        init?(_ o: [String: CmsJSON]) {
            guard let width = o.double("cardWidth"), width > 0 else { return nil }
            cardWidth = CGFloat(width)
            if let scale = o.double("sideScale") { sideScale = min(max(CGFloat(scale), 0.2), 1) }
            if let opacity = o.double("sideOpacity") { sideOpacity = min(max(CGFloat(opacity), 0), 1) }
        }

        struct Look: Equatable { var scale, opacity, shift: CGFloat }

        /// How a card is drawn `away` from the middle, in cards and less than nothing to the left: its size, how strong it is, and how far from its own
        /// place among cards of full width. The small ones are drawn in, so that they stand as far from each other as large ones do.
        func look(away: CGFloat, width: CGFloat) -> Look {
            let far = abs(away), near = min(far, 1), drawnIn = (1 - sideScale) * width * (far <= 1 ? far / 2 : far - 0.5)
            return Look(scale: 1 - (1 - sideScale) * near, opacity: 1 - (1 - sideOpacity) * near, shift: away < 0 ? drawnIn : -drawnIn)
        }
    }
}

/// Which card stands at each place of a centred carousel's strip. One that goes round has each card many times over and opens in the middle of them, so that
/// there is always one at both sides: a strip makes only those in sight.
struct CmsCenteredPlaces: Equatable {
    let count: Int
    /// The card it opens on.
    let first: Int
    let isRound: Bool

    init(count: Int, first: Int, loops: Bool) {
        self.count = count
        self.first = min(max(first, 0), max(count - 1, 0))
        // Of two, the one at the left would be the one at the right.
        isRound = loops && count > 2
    }

    /// About this many, and one more than an even number of times round, so the one it opens on is the middle one of all. Far enough that nobody swipes to an
    /// end, and no further: a layer's place loses its last digits with a strip of millions of points.
    private static let most = 2_000
    var total: Int { isRound ? count * max(1, Self.most / 2 / count) * 2 + 1 : count }
    var opening: Int { isRound ? total / 2 : first }
    /// How far along the strip that is, from 0 at its start to 1 at its end.
    var openingPoint: CGFloat { total > 1 ? CGFloat(opening) / CGFloat(total - 1) : 0 }

    private func steps(_ place: Int) -> Int { place - opening + first }
    func card(at place: Int) -> Int { isRound ? ((steps(place) % count) + count) % count : place }
    /// Which time round a place is on. VoiceOver is given the cards of one, each once.
    func round(of place: Int) -> Int { isRound ? Int((Double(steps(place)) / Double(count)).rounded(.down)) : 0 }
    /// The place nearest to another with this card. Nil past an end, which one that turns by itself comes to after an hour or so.
    func place(of card: Int, near place: Int) -> Int? {
        guard isRound else { return card }
        let on = (((card - self.card(at: place)) % count) + count) % count, to = place + (on > count / 2 ? on - count : on)
        return (0..<total).contains(to) ? to : nil
    }
}

/// The strip of a carousel whose card on show stands in the middle.
struct CmsCenteredStrip<Page: View>: View {
    let ids: [String]
    let centered: CmsCardsProps.Carousel.Centered
    let gap: CGFloat
    let loops: Bool
    let stopPerCard: Bool
    @Binding var current: String?
    @ViewBuilder let page: (String) -> Page

    @State private var room: CGFloat = 0
    /// How often it has come to its end.
    @State private var ends = 0

    private struct Made: Hashable { var room: CGFloat; var ids: [String]; var ends: Int }

    var body: some View {
        Group {
            if room > 0, !ids.isEmpty {
                Row(ids: ids, centered: centered, room: room, gap: gap, stopPerCard: stopPerCard, loops: loops, current: $current, page: page) { ends += 1 }
                    // At another width, with other cards or at its end it is made again, on the card that is to be on show.
                    .id(Made(room: room, ids: ids, ends: ends))
            } else {
                Color.clear.frame(height: 1)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }

    private struct Row: View {
        let ids: [String]
        let centered: CmsCardsProps.Carousel.Centered
        let room: CGFloat
        let gap: CGFloat
        let stopPerCard: Bool
        @Binding var current: String?
        let page: (String) -> Page
        let atEnd: () -> Void

        /// Worked out once, as it is made: from the card on show after a swipe, the strip would slide along under that card.
        @State private var places: CmsCenteredPlaces
        @State private var place: Int?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        init(ids: [String], centered: CmsCardsProps.Carousel.Centered, room: CGFloat, gap: CGFloat, stopPerCard: Bool, loops: Bool,
             current: Binding<String?>, page: @escaping (String) -> Page, atEnd: @escaping () -> Void) {
            self.ids = ids
            self.centered = centered
            self.room = room
            self.gap = gap
            self.stopPerCard = stopPerCard
            self.page = page
            self.atEnd = atEnd
            _current = current
            let places = CmsCenteredPlaces(count: ids.count, first: current.wrappedValue.flatMap(ids.firstIndex(of:)) ?? 0, loops: loops)
            _places = State(initialValue: places)
            _place = State(initialValue: places.opening)
        }

        var body: some View {
            let width = min(centered.cardWidth, room)
            // From one to the next is as far as the one in the middle goes to stand at the side, so it stays under the finger that moves it. That is less than
            // a card, which is drawn over the edges of its place.
            let span = (width + width * centered.sideScale) / 2, step = span + gap
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: gap) {
                    ForEach(0..<places.total, id: \.self) { at in
                        page(ids[places.card(at: at)])
                            .frame(width: width)
                            .visualEffect { [centered, gap] content, proxy in
                                let middle = proxy.bounds(of: .scrollView(axis: .horizontal))?.midX ?? proxy.size.width / 2
                                let away = (proxy.size.width / 2 - middle) / step
                                let look = centered.look(away: away, width: width)
                                return content
                                    .scaleEffect(look.scale)
                                    .opacity(look.opacity)
                                    .offset(x: look.shift + away * (width + gap - step))
                            }
                            .frame(width: span)
                            .accessibilityHidden(places.round(of: at) != places.round(of: place ?? places.opening))
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, max((room - span) / 2, 0), for: .scrollContent)
            .modifier(StopsAtCards(oneAtATime: stopPerCard))
            .scrollPosition(id: $place, anchor: .center)
            .modifier(OpensAt(point: places.openingPoint))
            .onChange(of: place) { _, new in
                guard let new, ids.indices.contains(places.card(at: new)) else { return }
                let card = ids[places.card(at: new)]
                if current != card { current = card }
            }
            // A dot, or its turning by itself.
            .onChange(of: current) { _, new in
                guard let new, let card = ids.firstIndex(of: new) else { return }
                let at = place ?? places.opening
                guard places.card(at: at) != card else { return }
                guard let to = places.place(of: card, near: at) else { return atEnd() }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { place = to }
            }
        }
    }

    /// It comes to rest with a card in the middle: the next one, however fast the flick, or wherever the flick goes.
    private struct StopsAtCards: ViewModifier {
        let oneAtATime: Bool

        func body(content: Content) -> some View {
            if !oneAtATime {
                content.scrollTargetBehavior(.viewAligned)
            } else if #available(iOS 18.0, macOS 15.0, *) {
                content.scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            } else {
                // As many as there is room for, which for cards beside each other is two.
                content.scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            }
        }
    }

    /// It is drawn first where it opens, with nothing to scroll to.
    private struct OpensAt: ViewModifier {
        let point: CGFloat

        func body(content: Content) -> some View {
            if #available(iOS 18.0, macOS 15.0, *) {
                content.defaultScrollAnchor(UnitPoint(x: point, y: 0), for: .initialOffset)
            } else {
                content.defaultScrollAnchor(UnitPoint(x: point, y: 0))
            }
        }
    }
}
