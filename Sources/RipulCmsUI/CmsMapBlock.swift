import RipulUI
import SwiftUI

/// Words read over a row, as a card's are, off the main thread.
enum CmsMapWords {
    static func fill(_ text: String, _ row: [String: CmsJSON]) -> String {
        CmsListRowLayout.fill(text, row: row) { CmsCards.presentation($0, columns: nil) } ?? ""
    }

    /// When one end of a trail was, on the viewer's clock.
    static func moment(_ at: Double) -> String {
        Date(timeIntervalSince1970: at / 1000).formatted(CmsCalendar.style.day().month(.abbreviated).hour().minute())
    }

    /// A pin's words: its own, else which one it is.
    static func words(_ pin: CmsMapModel.Pin) -> (title: String, body: String) {
        let end = pin.end.map { $0 == .start ? "Start" : "Finish" }
        let title = [pin.title, end ?? "", pin.subtitle].first { !$0.isEmpty } ?? "Place \(pin.row + 1)"
        let when = [title == end ? nil : end, pin.at.map(moment)].compactMap { $0 }.joined(separator: ", ")
        return (title, [title == pin.subtitle ? "" : pin.subtitle, when].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    static func numbered(_ pin: CmsMapModel.Pin) -> String { (pin.number.map { "\($0). " } ?? "") + words(pin).title }
}

/// The `map` block, natively: rows as pins, places written on the block, a numbered round or a trail, on Apple's map
/// (chrome-extension/docs/architecture/cmsMap.md; the rules are CmsMapModel.swift). The pin tapped is the query's
/// selected row, and its card is the site's own, so whatever a card's button does works here.
struct CmsMapBlockView: View {
    let block: CmsBlock
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.dynamicTypeSize) private var typeSize
    /// What is drawn, worked out away from the main thread, and the rows it was worked out from.
    @State private var drawn: (model: CmsMapModel, rows: [[String: CmsJSON]])?
    /// The place picked when it is written on the block, and which end of a trail was tapped.
    @State private var own: (row: Int, end: CmsMapModel.End?)?
    @State private var together: [CmsMapModel.Pin] = []
    @State private var refused = false

    private struct Source: Equatable { var props: [String: CmsJSON], rows: [[String: CmsJSON]] }

    var body: some View {
        let props = runtime.resolvedProps(for: block)
        let slug = props.string("querySlug") ?? ""
        Group {
            switch slug.isEmpty ? .ok(CmsQueryResult(rows: [], schema: [])) : runtime.state(for: slug) {
            case .error(let message): note(CmsQueryErrorText.describe(message).message, failed: true)
            case .waiting: note("Pick something to see it on the map.")
            case .idle, .loading: waiting(props)
            case .ok(let result): content(props, slug: slug, rows: result.rows)
            }
        }
        .onAppear { if !slug.isEmpty { runtime.ensureLoaded(slug) } }
    }

    private func height(_ props: [String: CmsJSON]) -> CGFloat {
        guard let said = props.double("height"), said > 0 else { return 320 }
        return min(1200, max(160, said.rounded()))
    }

    private func waiting(_ props: [String: CmsJSON]) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(runtime.theme.surfaceMuted)
            .frame(height: height(props))
            .overlay { ProgressView() }
            .accessibilityLabel("Loading the map")
    }

    private func note(_ words: String, failed: Bool = false) -> some View {
        Text(words)
            .font(runtime.theme.words(.subheadline))
            .foregroundStyle(failed ? runtime.theme.error : runtime.theme.textSecondary)
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 120)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(runtime.theme.divider, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
            .cmsInspectorID("Cms.map.note")
    }

    @ViewBuilder
    private func content(_ props: [String: CmsJSON], slug: String, rows: [[String: CmsJSON]]) -> some View {
        Group {
            if let drawn {
                if drawn.model.pins.isEmpty, drawn.model.trails.isEmpty {
                    let said = props.string("emptyText") ?? ""
                    note(said.isEmpty ? "Nothing to show on the map yet." : said)
                } else {
                    map(props, slug: slug, model: drawn.model, rows: drawn.rows)
                }
            } else {
                waiting(props)
            }
        }
        .task(id: Source(props: props, rows: rows)) {
            let model = await Task.detached(priority: .userInitiated) { CmsMapModel(props, rows: rows, fill: CmsMapWords.fill) }.value
            if !Task.isCancelled { drawn = (model, rows) }
        }
    }

    @ViewBuilder
    private func map(_ props: [String: CmsJSON], slug: String, model: CmsMapModel, rows: [[String: CmsJSON]]) -> some View {
        let row = slug.isEmpty ? own?.row : CmsMapModel.selected(runtime.selectedRow(slug), in: rows)
        let here = model.pins.filter { $0.row == row }
        let selected = here.first { $0.end == own?.end } ?? here.first
        // At the accessibility sizes a card would hide the map, so it stands under it, as a trail's length does.
        let under = typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 8) {
            surface(props, model: model, rows: rows, selected: selected, slug: slug)
                .frame(height: height(props))
                .overlay(alignment: .topLeading) { if !under { trailLength(model).padding(10) } }
                .overlay(alignment: .top) { refusal }
                .overlay(alignment: .bottom) {
                    if !under, let selected {
                        card(selected, props: props, slug: slug, rows: rows)
                            .frame(maxWidth: 420)
                            // Apple's name and "Legal" stay in sight below it.
                            .padding(.horizontal, 12)
                            .padding(.bottom, 32)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)) // scroll-ok: one map, whose own layer it rounds
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(runtime.theme.divider, lineWidth: 0.5).allowsHitTesting(false) }
            if under { trailLength(model) }
            if under, let selected { card(selected, props: props, slug: slug, rows: rows) }
            if model.missing > 0 {
                Text(model.missing == 1 ? "1 has no place, so it isn’t on the map." : "\(model.missing) have no place, so they aren’t on the map.")
                    .font(runtime.theme.words(.caption))
                    .foregroundStyle(runtime.theme.textSecondary)
            }
        }
        .cmsInspectorID("Cms.map")
        // Pins in one building, which coming nearer never parts.
        .ripulConfirmationDialog("Which one?", isPresented: Binding(get: { !together.isEmpty }, set: { if !$0 { together = [] } })) {
            ForEach(Array(together.enumerated()), id: \.offset) { _, pin in
                Button(CmsMapWords.numbered(pin)) { select(pin, slug: slug, rows: rows) }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func surface(_ props: [String: CmsJSON], model: CmsMapModel, rows: [[String: CmsJSON]], selected: CmsMapModel.Pin?, slug: String) -> some View {
        #if os(iOS)
        let byColumn = props["colorBy"]?.objectValue?.string("column")
        let joined = props["line"]?.objectValue
        CmsMapSurface(
            model: model,
            selected: selected,
            zoom: min(20, max(1, props.double("zoom") ?? 14)),
            // A group hides the numbers of a round and breaks the line that joins the stops.
            clusters: props.bool("cluster") ?? (props.bool("numbered") != true && joined == nil),
            lineColor: joined?.string("color") ?? "",
            lineWeight: CGFloat(min(12, max(1, joined?.double("weight") ?? 4))),
            covered: typeSize.isAccessibilitySize ? 0 : 160,
            showsMe: props.bool("myLocation") == true,
            theme: runtime.theme,
            nameOf: { pin in
                let (title, body) = CmsMapWords.words(pin)
                // The colour says it to those who see it.
                let value = byColumn.flatMap { pin.end == nil && rows.indices.contains(pin.row) ? rows[pin.row][$0]?.displayString : nil } ?? ""
                return [CmsMapWords.numbered(pin), body, "\(title) \(body)".contains(value) ? "" : value].filter { !$0.isEmpty }.joined(separator: ", ")
            },
            onSelect: { select($0, slug: slug, rows: rows) },
            onTogether: { together = $0 },
            onRefused: { refused = true }
        )
        #else
        Color.clear
        #endif
    }

    private func select(_ pin: CmsMapModel.Pin?, slug: String, rows: [[String: CmsJSON]]) {
        own = pin.map { ($0.row, $0.end) }
        guard !slug.isEmpty else { return }
        runtime.setSelectedRows(slug, rows: pin.flatMap { rows.indices.contains($0.row) ? [rows[$0.row]] : nil } ?? [])
    }

    /// The tapped pin's card: a cards block of one, so its look, its actions and what they ask are the site's own.
    private func card(_ pin: CmsMapModel.Pin, props: [String: CmsJSON], slug: String, rows: [[String: CmsJSON]]) -> some View {
        let row = !slug.isEmpty && rows.indices.contains(pin.row) ? rows[pin.row] : [:]
        var buttons: [CmsJSON] = []
        if var open = props["open"]?.objectValue, !open.isEmpty {
            open["label"] = .string(props.string("openLabel").flatMap { $0.isEmpty ? nil : $0 } ?? "Open")
            open["look"] = .string("filled")
            buttons.append(.object(open))
        }
        if props.bool("directions") == true {
            buttons.append(.object(["label": .string("Directions"), "look": .string("tinted"),
                                    "open": .object(["url": .string("maps://?daddr=\(pin.point.lat),\(pin.point.lng)")])]))
        }
        var card: [String: CmsJSON] = ["id": .string("pin\(pin.row)\(pin.end?.rawValue ?? "")"), "title": .string(CmsMapWords.numbered(pin)),
                                       "buttons": .array(buttons), "close": .object(["remember": .string("device")])]
        let body = CmsMapWords.words(pin).body
        if !body.isEmpty { card["body"] = .string(body) }
        if !slug.isEmpty { card["query"] = .string(slug) }
        let one = CmsBlock(id: "\(block.id)-card", type: "cards", props: ["items": .array([.object(["card": .object(card)])])])
        return CmsCardsBlockView(block: one, given: slug.isEmpty ? nil : (slug, row), onClose: { select(nil, slug: slug, rows: rows) })
            .id(card["id"]?.stringValue)
            .cmsInspectorID("Cms.map.card")
    }

    @ViewBuilder
    private func trailLength(_ model: CmsMapModel) -> some View {
        if model.trails.count == 1, let trail = model.trails.first {
            Text(CmsMapModel.trailText(trail.points))
                .font(runtime.theme.words(.footnote).weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(runtime.theme.textPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(runtime.theme.paper, in: Capsule())
                .overlay { Capsule().strokeBorder(runtime.theme.divider, lineWidth: 1) }
        }
    }

    @ViewBuilder
    private var refusal: some View {
        if refused {
            Button { refused = false } label: {
                Text("Your location isn’t available. Allow it for this app in Settings.")
                    .font(runtime.theme.words(.footnote))
                    .foregroundStyle(runtime.theme.textPrimary)
                    .padding(10)
                    .background(runtime.theme.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.leading, 10)
            .padding(.trailing, 62)
            .padding(.top, 10)
        }
    }
}
