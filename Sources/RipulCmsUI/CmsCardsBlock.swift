import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The `cards` block, natively (docs/plans/cms-cards.md §9): cards the site
/// wrote and cards per row of a query or view, as a stack in the page, a
/// paged carousel with the system's page dots, or only the first that shows.
/// Rules are in CmsCards.swift; the look is the theme's card style
/// (CmsCardStyle.swift). A card's lines, chip and pictures are the list
/// row's pieces.
struct CmsCardsBlockView: View {
    let block: CmsBlock
    /// One row a card reads in place of its query's first: the pin tapped on a map (CmsMapBlock.swift).
    var given: (query: String, row: [String: CmsJSON])? = nil
    /// What putting a card away does instead of remembering it on the device.
    var onClose: (() -> Void)? = nil
    @EnvironmentObject var runtime: CmsRuntime
    @Environment(\.dismiss) private var dismissPage
    @Environment(\.cmsCardSheets) private var cardSheets
    @State private var hostSheet: CmsCardSheet.Request?
    @State private var refreshOnDismiss: [String] = []
    @Environment(\.openURL) private var openURL

    /// Cards closed on this device (and this session's closes, before they save).
    @State private var closed: Set<String> = []
    /// A record form opened by a card directly or through a mutation.
    @State private var recordForm: CmsRecordFormRequest?
    /// Cards hidden while their closing mutation runs.
    @State private var closing: Set<String> = []
    /// A variant shown on request (`show`), with the row it was asked on.
    @State private var requested: [String: (variant: String, row: [String: CmsJSON]?)] = [:]
    /// A variant shown while a button's mutation runs (`pending`).
    @State private var running: [String: String] = [:]
    /// Cards currently executing a tap mutation (guards against rapid double-taps).
    /// The mutation each card's press started, until it is answered.
    @State private var inFlightCards: [String: String] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirm: Confirm?
    @State private var asking: Ask?
    @State private var failure: String?
    @State private var note: String?
    @State private var safariLink: CmsInAppBrowserLink?
    #if os(iOS)
    @State private var upload: CmsFileUpload?
    #endif

    private var props: CmsCardsProps { CmsCardsProps(runtime.resolvedProps(for: block)) }
    @Environment(\.cmsBleed) private var bleed
    @Environment(\.cmsOverlap) private var overlap
    /// Closing is remembered per block, by its slug as the web keys it.
    private var blockKey: String { block.slug ?? block.id }

    private var style: CmsResolvedCardStyle {
        CmsResolvedCardStyle(config: runtime.themeConfig, block: props.cardStyle, theme: runtime.theme)
    }

    var body: some View {
        let props = self.props
        let style = self.style
        let places = arrangedPlaces(props)
        let coordinated = runtime.client.launchSession != nil
        let pending = coordinated && props.initialQueries.contains { isLoading($0) }
        let preview = pending && props.initialQueries.contains { runtime.previewRows($0) != nil }
        Group {
            switch props.display {
            case "carousel":
                let cards = places.flatMap(\.cards)
                if cards.isEmpty && pending {
                    CmsCardsLoadingCard(style: style)
                } else if !cards.isEmpty {
                    CmsPagedCarousel(ids: cards.map(\.id), options: props.carousel, style: style,
                                     initialId: CmsCardsProps.Carousel.initialCardID(in: cards, column: props.carousel.initialColumn)) { id in
                        if let card = cards.first(where: { $0.id == id }) { cardView(card, style: style) }
                    }
                }
            case "first":
                // The first place that isn't an error; a query still loading
                // holds it as a loading card.
                if let first = places.first(where: { $0.cards.contains(where: isHeld) }) ?? places.first {
                    if case .loading(_, let template) = first {
                        if let template {
                            cardView(template, style: style)
                        } else {
                            CmsCardsLoadingCard(style: style)
                        }
                    } else if case .card = first, !swipeSet(for: first).isEmpty {
                        GlassSwipeList([first], id: \.id, clips: false, swipe: { swipeSet(for: $0) }) { place in
                            placeView(place, props: props, style: style)
                        }
                    } else if let card = first.cards.first {
                        cardView(card, style: style)
                    }
                }
            default:
                let shown = coordinated ? places : places.filter {
                    if case .loading(_, let template) = $0 { return template != nil }
                    return true
                }
                if shown.contains(where: { !swipeSet(for: $0).isEmpty }) {
                    // Cards that swipe: the stack is a real List (the shared
                    // GlassSwipeList) with each card a row, for the system's
                    // swipe actions; it is as tall as its cards and doesn't scroll.
                    GlassSwipeList(shown, id: \.id, spacing: style.number("surface", "gap"), clips: false,
                                   swipe: { swipeSet(for: $0) }) { place in
                        placeView(place, props: props, style: style)
                            .environment(\.cmsBleed, place.id == shown.first?.id ? bleed : bleed.map { _ in .sideways })
                            .environment(\.cmsOverlap, place.id == shown.last?.id ? overlap : 0)
                    }
                } else {
                    // A query can remove an invisible loading place while a sibling
                    // replaces its placeholders. Animate explicit actions in close()
                    // and run(), so loading never animates the entire stack.
                    CmsContentColumnLayout(stack: VStackLayout(alignment: .leading, spacing: style.number("surface", "gap"))) {
                        ForEach(shown) { place in
                            placeView(place, props: props, style: style)
                                // A bleeding block: only its first card runs under the status bar.
                                .environment(\.cmsBleed, place.id == shown.first?.id ? bleed : bleed.map { _ in .sideways })
                                // `overlap` grows only the last card's surface.
                                .environment(\.cmsOverlap, place.id == shown.last?.id ? overlap : 0)
                                .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
                        }
                    }
                }
            }
        }
        .disabled(preview)
        .allowsHitTesting(!preview)
        .contentTransition(.opacity)
        .animation(coordinated && !reduceMotion ? .easeOut(duration: 0.14) : nil, value: pending)
        .onAppear {
            loadQueries(props)
            if !coordinated { closed = CmsCardsClosedStore.closed(cmsId: runtime.cmsId, blockId: blockKey) }
        }
        .ripulAlert(confirm?.heading ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button(confirm?.cancel ?? "Cancel", role: .cancel) {}
            Button(confirm?.label ?? "Run", role: confirm?.destructive == true ? .destructive : nil) {
                guard let c = confirm else { return }
                if let host = c.host { runHost(host, params: c.params, card: c.card) } else { execute(c.slug, params: c.params, card: c.card, pending: c.pending) }
            }
        } message: {
            if let detail = confirm?.detail { Text(detail) }
        }
        .cmsSheet(isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            if let ask = asking {
                let def = runtime.mutationDefs[ask.slug]
                CmsActionInputSheet(
                    runtime: runtime,
                    title: def?.name.flatMap { $0.isEmpty ? nil : $0 } ?? ask.label,
                    inputs: ask.inputs, mutation: def,
                    question: def?.question(ask.label),
                    onSave: ask.onSave
                )
            }
        }
        .ripulAlert("That didn’t work", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .cmsSheet(item: $hostSheet, onDismiss: {
            for slug in refreshOnDismiss { runtime.invalidate(slug) }
            refreshOnDismiss = []
        }) { request in
            cardSheets[request.name]?.content(request.params, runtime.theme)
        }
        .modifier(CmsRecordFormPresenter(runtime: runtime, request: $recordForm))
        #if os(iOS)
        .modifier(CmsFileUploadPresenter(runtime: runtime, request: $upload))
        #endif
        #if canImport(SafariServices) && os(iOS)
        .cmsSheet(item: $safariLink) { link in
            CmsSafariSheetView(url: link.url).ignoresSafeArea()
        }
        #endif
        .overlay(alignment: .bottom) {
            if let note {
                CmsPassingNote(text: note, theme: runtime.theme)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .cmsInspectorID("Cms.cards")
    }

    // MARK: Places

    private func loadQueries(_ props: CmsCardsProps) {
        for slug in props.initialQueries { runtime.ensureLoaded(slug) }
    }

    private func rows(_ slug: String) -> [[String: CmsJSON]]? {
        if let given, given.query == slug { return [given.row] }
        if case .ok(let result) = runtime.state(for: slug) { return result.rows }
        return nil
    }

    /// A condition's rows, asked for if nobody has yet.
    private func conditionRows(_ slug: String) -> [[String: CmsJSON]]? {
        runtime.ensureLoaded(slug)
        return rows(slug)
    }

    private func isLoading(_ slug: String) -> Bool {
        switch runtime.state(for: slug) {
        case .idle, .loading, .waiting: return true
        default: return false
        }
    }

    private func queryFailure(_ slug: String) -> String? {
        if case .error(let message) = runtime.state(for: slug) { return message }
        return nil
    }

    /// A written card's top-level `when` reads its query's row, still loading.
    /// Variant-only `when` conditions keep the base layout rendered crisply with
    /// granular inline slot placeholders rather than redacting the whole card.
    private func waitsOnQuery(_ card: CmsCardInstance) -> Bool {
        card.queryWaiting && card.card.when?.column != nil
    }

    private func arrangedPlaces(_ props: CmsCardsProps) -> [CmsCardsPlace] {
        CmsCards.places(items: props.items, held: heldPlace, rows: { rows($0) ?? runtime.previewRows($0) },
                        loading: isLoading, failure: queryFailure,
                        visible: isVisible) { spec, value, groupRows in
            guard let header = spec.group?.header else { return nil }
            return CmsCards.headerText(header, groupColumn: spec.group?.by, value: value,
                                       rows: groupRows, columns: spec.columns ?? [])
                .map { runtime.resolveTemplate($0) }
        }
    }

    /// The card that somebody is changing, in the editor and nowhere else.
    private var held: (item: CmsBlockItem, row: [String: CmsJSON]?)? {
        runtime.held.flatMap { held in held.blockId == block.id ? held.item.map { ($0, held.row) } : nil }
    }

    /// Its place among the items that could be read, and the kind its design is for.
    private var heldPlace: (place: Int, kind: String?)? {
        guard let item = held?.item, let raw = block.props["items"]?.arrayValue, raw.indices.contains(item.index), CmsCardsItem(raw[item.index]) != nil else { return nil }
        return (raw[..<item.index].filter { CmsCardsItem($0) != nil }.count, item.kind)
    }

    /// It is what somebody is changing, or the card of its design that they change it by.
    private func isHeld(_ instance: CmsCardInstance) -> Bool {
        guard let held, let item = CmsCards.item(of: instance, look: nil, in: block.props["items"]?.arrayValue ?? []) else { return false }
        return item.index == held.item.index && item.kind == held.item.kind && (held.row == nil || held.row == instance.row)
    }

    /// The look that is being changed.
    private func heldLook(_ instance: CmsCardInstance) -> String? { isHeld(instance) ? held?.item.look ?? CmsCard.usualLook : nil }

    /// Its `when` holds (or waits on a source still coming), today is in its
    /// dates, and it hasn't been closed.
    private func isVisible(_ card: CmsCardInstance) -> Bool {
        if closed.contains(card.closeKey) || closing.contains(card.id) { return false }
        guard card.card.inWindow() else { return false }
        guard let when = card.card.when else { return true }
        if waitsOnSource(card, columns: [when.column].compactMap { $0 }) { return true }
        // Its query still loading: it holds its place, as a placeholder card.
        if card.queryWaiting, when.column != nil { return true }
        return when.holds(row: card.row, rows: conditionRows)
    }

    @ViewBuilder
    private func placeView(_ place: CmsCardsPlace, props: CmsCardsProps, style: CmsResolvedCardStyle) -> some View {
        switch place {
        case .card(let card):
            cardView(card, style: style)
        case .loading(_, let template):
            if let template {
                cardView(template, style: style)
            } else {
                CmsCardsLoadingCard(style: style)
            }
        case .group(_, let header, let display, let cards, let groupCarousel):
            VStack(alignment: .leading, spacing: 8) {
                if let header {
                    Text(header)
                        .font(style.theme.font(size: 13, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(style.color("eyebrow", "color"))
                        .accessibilityAddTraits(.isHeader)
                }
                switch display {
                case "first":
                    if let first = cards.first { cardView(first, style: style) }
                case "stack":
                    CmsContentColumnLayout(stack: VStackLayout(spacing: style.number("surface", "gap"))) {
                        ForEach(cards) { cardView($0, style: style) }
                    }
                default:
                    if cards.count == 1 {
                        cardView(cards[0], style: style)
                    } else {
                        let resolvedCarousel = groupCarousel.map { CmsCardsProps.Carousel($0, fallback: props.carousel) } ?? props.carousel
                        let initialId = CmsCardsProps.Carousel.initialCardID(in: cards, column: resolvedCarousel.initialColumn)
                        CmsPagedCarousel(ids: cards.map(\.id), options: resolvedCarousel, style: style, initialId: initialId) { id in
                            if let card = cards.first(where: { $0.id == id }) { cardView(card, style: style) }
                        }
                    }
                }
            }
        }
    }

    // MARK: A card

    private func cardView(_ instance: CmsCardInstance, style: CmsResolvedCardStyle) -> some View {
        let wanted = heldLook(instance) ?? requested[instance.id].flatMap { $0.row == instance.row ? $0.variant : nil }
        let resolved = instance.card.resolvedParts(row: instance.row, requested: running[instance.id] ?? wanted,
                                                   rows: conditionRows)
        let view = viewDef(instance)
        // Failed: only the sources the drawn parts read.
        let aliases = CmsCards.aliases(of: resolved.parts, card: instance.card, view: view, conditions: false)
        let statuses = aliases.map { status(instance, alias: $0) }
        let pendingAliasSet = Set(aliases.filter { alias in
            switch status(instance, alias: alias) {
            case .pending, .later: return true
            default: return false
            }
        })
        // Waiting: a condition reads a source still coming, or a `rows` condition's query still loads.
        let rowsLoading = ([instance.card.when] + instance.card.variants.map(\.when)).contains { c in
            if case .rows(let q, _)? = c { return isLoading(q) }
            return false
        }
        let waitingCard = rowsLoading || waitsOnQuery(instance)
            || waitsOnSource(instance, columns: instance.card.conditionColumns)
        let failed = instance.queryFailed
            ?? statuses.compactMap { s -> String? in if case .failed(let m) = s { return m }; return nil }.first
        let working = inFlightCards[instance.id], cardBusy = working != nil
        // The control that was pressed says so where there is one; else the whole card does.
        let shownOnControl = working.map { slug in resolved.parts.layout?.runs(slug) == true } ?? false
        return CmsCardFace(
            instance: instance,
            parts: resolved.parts,
            given: style,
            column: { presentation($0, instance: instance) },
            pendingAlias: { pendingAliasSet.contains($0) },
            pendingAliases: pendingAliasSet,
            placeholder: waitingCard,
            queryWaiting: instance.queryWaiting,
            failed: failed,
            retry: {
                if instance.queryFailed != nil, let source = instance.source {
                    runtime.invalidate(source)
                } else if let source = instance.source, let key = instance.rowKey {
                    runtime.retryViewRow(source, key: key)
                }
            },
            perform: { action in
                // What was pressed names its confirm, not "Run".
                let accessory = resolved.parts.accessory.flatMap { $0.action == action ? $0.label : nil }
                let label = (resolved.parts.buttons ?? []).first { $0.action == action }?.label ?? accessory ?? "OK"
                perform(action, card: instance, parts: resolved.parts, label: label)
            },
            closeCard: { close(instance, parts: resolved.parts) },
            performOnRow: { action, row, label, held in
                // A node in the card's layout acts on the row it reads (a repeated row's own).
                var acting = instance
                acting.row = row ?? instance.row
                perform(action, card: acting, parts: resolved.parts, label: label, held: held)
            }
        )
        .modifier(CmsBlockItemPlaceModifier(blockId: block.id, row: instance.row, reads: { text in
            CmsListRowLayout.fill(text, row: instance.row ?? [:], column: { presentation($0, instance: instance) })
                .map { runtime.resolveTemplate($0, rowContext: instance.row) }
        }) { CmsCards.item(of: instance, look: resolved.variant, in: block.props["items"]?.arrayValue ?? []) })
        .environment(\.cmsPrimitiveWorking, working)
        .opacity(cardBusy && !shownOnControl ? 0.65 : 1)
        .allowsHitTesting(!cardBusy)
        .onAppear { askForLaterRows(instance) }
    }

    // MARK: Swipe actions

    /// A card's swipe actions (its parts' `swipe`, against its row); none for groups and loading places.
    private func swipeSet(for place: CmsCardsPlace) -> GlassSwipeSet {
        guard case .card(let instance) = place else { return .none }
        let wanted = requested[instance.id].flatMap { $0.row == instance.row ? $0.variant : nil }
        let parts = instance.card.resolvedParts(row: instance.row, requested: running[instance.id] ?? wanted,
                                                rows: conditionRows).parts
        guard let config = parts.swipe else { return .none }
        return CmsSwipe.glassSet(CmsSwipe.resolve(config, row: instance.row ?? [:]), theme: runtime.theme,
                                 key: instance.id) { action in
            performSwipe(action, card: instance, parts: parts)
        }
    }

    /// A swipe action: its own question first, else the action as a button runs it.
    private func performSwipe(_ swipe: CmsSwipe.Action, card: CmsCardInstance, parts: CmsCardParts) {
        if case .gated(let need, let inner) = swipe.action {
            guard runtime.allows(need, row: card.row, then: inner, query: card.source) else { return }
            var allowed = swipe
            allowed.action = inner
            return performSwipe(allowed, card: card, parts: parts)
        }
        if case .run(let slug, let inputs, _) = swipe.action, let message = swipe.confirm,
           CmsActionForm.askedInputs(runtime.mutationDefs[slug], paramMap: inputs).isEmpty {
            confirm = Confirm(slug: slug, params: CmsCards.inputs(inputs, row: card.row), card: card, pending: nil,
                              title: swipe.confirmTitle, label: swipe.confirmLabel ?? swipe.label, message: message,
                              destructive: swipe.confirmsInRed(runtime.themeConfig))
            return
        }
        perform(swipe.action, card: card, parts: parts, label: swipe.label, destructive: swipe.confirmsInRed(runtime.themeConfig))
    }

    private func viewDef(_ instance: CmsCardInstance) -> CmsViewDef? {
        instance.source.flatMap { runtime.viewDefs[$0] }
    }

    private func status(_ instance: CmsCardInstance, alias: String) -> CmsViewSourceStatus {
        guard let source = instance.source, let row = instance.row else { return .ready }
        return runtime.viewSourceStatus(source, row: row, alias: alias)
    }

    /// Whether any of these columns reads a view source that is still coming.
    private func waitsOnSource(_ instance: CmsCardInstance, columns: [String]) -> Bool {
        guard let view = viewDef(instance) else { return false }
        let known = Set((view.sources ?? []).map(\.alias))
        return columns.contains { column in
            guard let dot = column.firstIndex(of: ".") else { return false }
            let alias = String(column[..<dot])
            guard known.contains(alias) else { return false }
            switch status(instance, alias: alias) {
            case .pending, .later: return true
            default: return false
            }
        }
    }

    /// Rows past the first 20 come back `later`: ask for the next 20 as a card comes into view.
    private func askForLaterRows(_ instance: CmsCardInstance) {
        guard let source = instance.source, let key = instance.rowKey,
              let result = runtime.viewResults[source], result.status[key]?.values.contains(.later) == true else { return }
        let later = result.laterKeys
        guard let start = later.firstIndex(of: key) else { return }
        runtime.requestViewRows(source, keys: Array(later[start..<min(start + 20, later.count)]))
    }

    /// A slot's column: the rows item's column definition (format, rules,
    /// chip, picture), with a slot's own format (`{pay|£#,##0.00}`) over it.
    private func presentation(_ slot: String, instance: CmsCardInstance) -> CmsColumnPresentation {
        CmsCards.presentation(slot, columns: instance.columns)
    }

    // MARK: Actions

    private struct Confirm: CmsAsks {
        var slug: String
        var params: [String: CmsJSON]
        var card: CmsCardInstance
        var pending: String?
        var title: String? = nil
        var label: String
        var cancel = "Cancel"
        var message: String
        var destructive = false
        /// A host action waiting on its question, in place of a mutation.
        var host: String? = nil
    }

    private struct Ask {
        var slug: String
        var inputs: [CmsActionInputDef]
        var label: String
        var onSave: ([String: CmsJSON]) async -> String?
    }

    private func runHost(_ name: String, params: [String: CmsJSON], card: CmsCardInstance) {
        if let sheet = cardSheets[name] {
            refreshOnDismiss = sheet.refreshing
            hostSheet = .init(name: name, params: params, row: card.row)
        } else {
            runtime.invokeCardHostAction(name, params: params, row: card.row)
        }
    }

    private func perform(_ action: CmsCardAction, card: CmsCardInstance, parts: CmsCardParts, label: String = "Run",
                         destructive: Bool = false, held: Bool = false) {
        switch action {
        case .openPage(let page, let params, let other, let choices):
            runtime.choose(other, from: card.source, row: card.row, params: params)
            runtime.pick(choices, on: page, row: card.row)
            runtime.navigate(toPage: page)
        case .openURL(let address, let inApp, let copy, let copyMessage):
            let fill: (String) -> String = { template in
                guard let row = card.row else { return template.contains("{") ? "" : template }
                return CmsListRowLayout.fill(template, row: row) { presentation($0, instance: card) } ?? ""
            }
            if let copy {
                let value = fill(copy).trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    CmsClipboardHelper.copy(value)
                    let msg = copyMessage.map(fill).flatMap { $0.isEmpty ? nil : $0 } ?? "Copied"
                    showNote(msg)
                }
            }
            let filled = fill(address).trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: filled) {
                #if canImport(SafariServices) && os(iOS)
                if inApp, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                    safariLink = CmsInAppBrowserLink(url: url)
                    return
                }
                #endif
                openURL(url)
            }
        case .openCopy(let template, let message):
            let fill: (String) -> String = { text in
                guard let row = card.row else { return text.contains("{") ? "" : text }
                return CmsListRowLayout.fill(text, row: row) { presentation($0, instance: card) } ?? ""
            }
            let value = fill(template).trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty {
                CmsClipboardHelper.copy(value)
                let msg = message.map(fill).flatMap { $0.isEmpty ? nil : $0 } ?? "Copied"
                showNote(msg)
            }
        case .openShare(let share):
            share.filled { template in
                guard let row = card.row else { return template.contains("{") ? "" : template }
                return CmsListRowLayout.fill(template, row: row) { presentation($0, instance: card) } ?? ""
            }?.present()
        case .openModal(let slug):
            let hasRow = card.row.map { !$0.isEmpty } ?? false
            if let source = card.source, let row = card.row, hasRow {
                runtime.setSelectedRows(source, rows: [row])
            }
            let key = CmsCardAction.modalOpenKey(slug)
            if !key.isEmpty {
                runtime.setSelectedRows(key, rows: [hasRow ? (card.row ?? [:]) : ["open": .bool(true)]])
            }
        case .openTab(let tab):
            runtime.navigate(toPage: tab)
        case .openPermission(let channel):
            channel.turnOn()
        case .openSidebar(let edge):
            runtime.openSidebar(edge: edge)
        case .openForm(let spec):
            if let row = card.row, let offline = CmsRecordFormRequest.offlineQueuedItem(from: row, runtime: runtime) {
                recordForm = offline
            } else {
                recordForm = .opening(spec, row: card.row ?? [:], runtime: runtime)
            }
        case .openHost(let name, let params, let asks):
            if let asks, !held {
                confirm = Confirm(slug: "", params: params, card: card, title: asks.title, label: asks.label ?? label,
                                  message: asks.message, destructive: true, host: name)
            } else {
                runHost(name, params: params, card: card)
            }
        case .openWeb(let address, let title):
            CmsWebPage.open(address, title: title, row: card.row, runtime: runtime)
        case .openFile(let address, let title):
            #if os(iOS)
            CmsFilePage.open(address, title: title, row: card.row, query: card.source, runtime: runtime)
            #endif
        case .upload(let spec):
            #if os(iOS)
            upload = CmsFileUpload(spec, row: card.row)
            #endif
        case .gated(let need, let inner):
            if runtime.allows(need, row: card.row, then: inner, query: card.source) {
                perform(inner, card: card, parts: parts, label: label, destructive: destructive, held: held)
            }
        case .telling(let tell, let opening):
            perform(opening, card: card, parts: parts, label: label, destructive: destructive, held: held)
            runtime.tell(tell, row: card.row)
        case .store(let action):
            runtime.selling?.perform(action, row: card.row)
        case .show(let variant):
            requested[card.id] = (variant, card.row)
        case .flip:
            break // a list's card alone has another side
        case .close:
            close(card, parts: parts)
        case .onboarding(let onb):
            switch onb {
            case .reset:
                runtime.resetOnboarding()
            case .complete(let page, let tab):
                let fill: (String?) -> String? = { raw in
                    guard let raw else { return nil }
                    guard let row = card.row else { return raw }
                    return CmsListRowLayout.fill(raw, row: row) { presentation($0, instance: card) } ?? raw
                }
                runtime.completeOnboarding(page: fill(page), tab: fill(tab))
            }
        case .run(let slug, let inputs, let pending):
            requested[card.id] = nil
            let params = CmsCards.inputs(inputs, row: card.row)
            let def = runtime.mutationDefs[slug]
            let asked = CmsActionForm.askedInputs(def, paramMap: inputs)
            if !asked.isEmpty {
                let save: ([String: CmsJSON]) async -> String? = { form in
                    let merged = params.merging(form) { _, new in new }
                    return await run(slug, params: merged, card: card, pending: pending)
                }
                // Like an Action Button, let the shared presenter respect the site's
                // page/sheet choice. Only a plain input prompt always needs a sheet.
                if def?.opensRecordForm == true {
                    recordForm = CmsRecordFormRequest(mutationSlug: slug, inputs: asked, values: params, kept: .given(params), onSave: save)
                } else {
                    asking = Ask(slug: slug, inputs: asked, label: label, onSave: save)
                }
            } else if !held, let asks = def?.question(label) {
                confirm = Confirm(slug: slug, params: params, card: card, pending: pending, title: asks.title, label: asks.label,
                                  cancel: asks.cancel, message: asks.message, destructive: destructive || asks.destructive)
            } else {
                execute(slug, params: params, card: card, pending: pending)
            }
        }
    }

    private func showNote(_ message: String) {
        withAnimation { note = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            withAnimation { if note == message { note = nil } }
        }
    }

    private func execute(_ slug: String, params: [String: CmsJSON], card: CmsCardInstance, pending: String?) {
        guard inFlightCards[card.id] == nil else { return }
        inFlightCards[card.id] = slug
        Task {
            defer { inFlightCards[card.id] = nil }
            if let message = await run(slug, params: params, card: card, pending: pending) { failure = message }
        }
    }

    /// Runs a mutation, showing `pending` on the card meanwhile; the refetched
    /// row's own state takes over after. Returns a failure's message.
    private func run(_ slug: String, params: [String: CmsJSON], card: CmsCardInstance, pending: String?) async -> String? {
        if let pending { withAnimation { running[card.id] = pending } }
        let outcome = await runtime.runMutation(slug, params: params)
        withAnimation { running[card.id] = nil }
        if case .failed(let message) = outcome { return message }
        // A destructive action can retire the record this page represents.
        // Dismiss only this card's own presentation and only after a successful write.
        if block.props.string("dismissAfter") == slug { dismissPage() }
        return nil
    }

    private func close(_ card: CmsCardInstance, parts: CmsCardParts) {
        switch parts.close {
        case .run(let slug, let inputs)?:
            withAnimation(.snappy) { _ = closing.insert(card.id) }
            Task {
                let outcome = await runtime.runMutation(slug, params: CmsCards.inputs(inputs, row: card.row))
                // The refetched rows decide what shows; a failure brings the card back.
                withAnimation(.snappy) { _ = closing.remove(card.id) }
                if case .failed(let message) = outcome { failure = message }
            }
        default:
            if let onClose { onClose(); return }
            if runtime.client.launchSession == nil {
                CmsCardsClosedStore.close(card.closeKey, cmsId: runtime.cmsId, blockId: blockKey)
            }
            withAnimation(.snappy) { _ = closed.insert(card.closeKey) }
        }
    }
}

// MARK: - A card's drawing

struct CmsCardFace: View {
    let instance: CmsCardInstance
    let parts: CmsCardParts
    /// As the block had it. A list that swipes hands its rows a new one a moment after the theme has changed.
    let given: CmsResolvedCardStyle
    private var style: CmsResolvedCardStyle { given.wearing(runtime.theme) }
    let column: (String) -> CmsColumnPresentation
    let pendingAlias: (String) -> Bool
    var pendingAliases: Set<String> = []
    /// The card's `when` waits on a source still coming: drawn as a placeholder.
    let placeholder: Bool
    /// A written card's `query` still loading: its slots draw as placeholders.
    var queryWaiting = false
    let failed: String?
    let retry: () -> Void
    let perform: (CmsCardAction) -> Void
    let closeCard: () -> Void
    /// A `layout` node's tap: the action, and the row that node reads.
    var performOnRow: ((CmsCardAction, [String: CmsJSON]?, String, Bool) -> Void)? = nil
    @EnvironmentObject private var runtime: CmsRuntime
    @Environment(\.cmsBleed) private var bleed
    @Environment(\.cmsOverlap) private var cardOverlap
    @Environment(\.cmsCardBareSurface) private var bareSurface
    @Environment(\.cmsCardIsFlush) private var isFlush
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The host actions this app handles; a part naming another is left out.
    @Environment(\.cmsCardSheets) private var cardSheets
    private var hostActions: Set<String> { Set(runtime.hostActions.keys).union(cardSheets.keys) }
    private var hasCatchAllHostAction: Bool { runtime.onHostAction != nil }

    private var tap: CmsCardAction? { parts.tap.flatMap { $0.available(hostActions: hostActions, hasCatchAll: hasCatchAllHostAction) ? $0 : nil } }
    private var accessory: CmsCardAccessory? {
        parts.accessory.flatMap { $0.action.available(hostActions: hostActions, hasCatchAll: hasCatchAllHostAction) ? $0 : nil }
    }
    private var buttons: [CmsCardButton] { (parts.buttons ?? []).filter { $0.action.available(hostActions: hostActions, hasCatchAll: hasCatchAllHostAction) } }

    /// `text.align: center`: the text and the buttons centred.
    private var centred: Bool { style.string("text", "align") == "center" }

    private var tone: CmsResolvedCardStyle.Tone? {
        guard let raw = parts.tone else { return nil }
        let name = instance.row.flatMap { CmsListRowLayout.fill(raw, row: $0, column: column) } ?? raw
        return style.tone(name)
    }

    /// What a card is drawn on, with the card's shadow.
    private func surface(_ fill: some View, isRaised: Bool) -> some View {
        fill.shadow(color: isRaised ? style.rgba("surface", "shadow", "color").withAlpha(Double(style.number("surface", "shadow", "opacity"))).color : .clear,
                    radius: isRaised ? style.number("surface", "shadow", "radius") : 0, y: isRaised ? style.number("surface", "shadow", "offsetY") : 0)
    }

    /// The site's gradient in place of the fill (`surface.gradient`); a tone's own fill stands over it.
    private var hasGradient: Bool { style.flag("surface", "gradient") && tone == nil }

    /// Under what a card says. A last row of words alone is as tall as a finger, which is room enough under it.
    private var foot: CGFloat {
        let padding = style.number("surface", "padding")
        if bareSurface { return max(6, padding - 8) }
        return parts.buttonLayout == .rows && buttons.last?.look == "plain" && !queryWaiting ? max(4, padding - 12) : padding
    }

    var body: some View {
        let tone = self.tone
        let radius = style.number("surface", "cornerRadius")
        let shape = bleed.map { AnyShape($0.shape(radius: radius)) }
            ?? AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        // `layout` replaces the card's interior parts (media, eyebrow, title,
        // body, value, figures, lines and chip); the surface, tap, buttons,
        // accessory, close and swipe stay the card's.
        let top = parts.layout == nil && parts.mediaPlacement == "top" ? parts.media : nil
        let whole = parts.saysOneThing && tap != nil && !placeholder && !queryWaiting && failed == nil
        let content = VStack(alignment: .leading, spacing: 0) {
            // A picture across the top bleeds to the card's edges.
            if let top { mediaView(top, top: true, tone: tone) }
            VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: parts.isOneLine || style.number("media", "size") > 0 && style.string("media", "shape") == "none" ? .center : .top,
                   spacing: style.number("media", "gap")) {
                if let layout = parts.layout {
                    CmsPrimitiveTree(tree: layout, row: instance.row, column: column,
                                     queryWaiting: queryWaiting, pendingAliases: pendingAliases) { action, row in
                        if let performOnRow { performOnRow(action, row, "OK", false) } else { perform(action) }
                    }
                    .environment(\.cmsPrimitiveDispatch, performOnRow.map(CmsPrimitiveDispatch.init(perform:)))
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    if parts.mediaPlacement != "top", let media = parts.media {
                        mediaView(media, top: false, tone: tone)
                    }
                    CmsContentColumnLayout(stack: VStackLayout(alignment: centred ? .center : .leading, spacing: style.number("text", "gap"))) {
                        textParts(tone: tone)
                    }
                    .multilineTextAlignment(centred ? .center : .leading)
                    .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
                }
                if parts.close != nil {
                    Button(action: closeCard) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: style.number("close", "size")))
                            .foregroundStyle(tone?.muted ?? style.color("close", "color"))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                if let accessory, !placeholder, !queryWaiting {
                    HStack(spacing: 8) {
                        if bleed != nil {
                            let tint = tone?.text ?? style.color("title", "color")
                            CmsOfflineStatusButton(
                                runtime: runtime,
                                connectivity: runtime.connectivity,
                                outbox: runtime.outbox,
                                size: accessory.size,
                                foreground: tint,
                                surfaceFill: tint.opacity(0.18)
                            )
                        }
                        accessoryView(accessory, tone: tone)
                            .accessibilityIdentifier("Cms.cards.card.accessory")
                    }
                }
            }
            // Pressing it is a tap at its middle, which is the card's.
            .accessibilityElement(children: whole ? .combine : .contain)
            if let failed {
                HStack(spacing: 8) {
                    Label("Couldn't load this", systemImage: "exclamationmark.triangle")
                        .font(style.theme.font(size: 13, weight: .regular))
                        .foregroundStyle(tone?.muted ?? style.color("body", "color"))
                        .accessibilityHint(failed)
                    Button("Try again", action: retry)
                        .font(style.theme.font(size: 13, weight: .semibold))
                        .tint(tone?.accent ?? style.color("buttons", "color"))
                }
            }
            if !buttons.isEmpty, !queryWaiting {
                if parts.buttonLayout == .rows {
                    VStack(spacing: 0) {
                        // Over words alone. A button with a fill has an edge of its own, and the line showed along its top.
                        // Two thirds as wide as the card, so from under the middle of the first of three figures to the last's.
                        if buttons[0].look == "plain" { CmsShortRule().fill(style.theme.divider.opacity(0.4)).frame(height: 1).accessibilityHidden(true) }
                        ForEach(buttons.indices, id: \.self) { i in
                            buttonsRow([buttons[i]], tone: tone, fullWidth: true, from: i)
                        }
                    }
                    .disabled(queryWaiting || failed != nil)
                } else if parts.buttonLayout == .equal {
                    buttonsRow(buttons, tone: tone, equalWidth: true)
                } else {
                    buttonsRow(buttons, tone: tone)
                }
            }
            }
            .padding(.top, style.number("surface", "padding") + style.number("surface", "headroom"))
            .padding(.horizontal, isFlush ? 0 : style.number("surface", "padding"))
            .padding(.bottom, foot)
            // Bleeding under the status bar: the surface runs up, the content
            // stays below it (a picture across the top runs up with the surface).
            .padding(.top, top == nil ? bleed?.underTop ?? 0 : 0)
            // `overlap`: empty surface at the bottom for what follows to cover.
            .padding(.bottom, cardOverlap)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The shadow is the surface's. On all of the card, each word and picture on it cast one too, a grey haze around it.
        .background {
            if bareSurface {
                EmptyView()
            } else if hasGradient {
                // scroll-ok: one behind the whole card, whose size a gradient from corner to corner is worked out from
                GeometryReader { surface(shape.fill(style.theme.gradient(across: $0.size)), isRaised: true) }.cmsToScreenSides(bleed != nil)
            } else {
                surface(shape.fill(tone?.fill ?? style.color("surface", "fill")), isRaised: bleed == nil)
            }
        }
        .background { if !bareSurface, bleed != nil, !hasGradient { surface(Rectangle().fill(tone?.fill ?? style.color("surface", "fill")).cmsToScreenSides(), isRaised: true) } }
        .overlay {
            if !bareSurface, style.number("surface", "border", "width") > 0 {
                shape.stroke(style.color("surface", "border", "color"), lineWidth: style.number("surface", "border", "width"))
            }
        }
        .contentShape(shape)
        .redacted(reason: placeholder ? .placeholder : [])

        Group {
            if let tap, !placeholder, !queryWaiting, failed == nil, parts.hasSingleTextAction {
                Button { perform(tap) } label: { content }
                    .buttonStyle(.plain)
            } else if let tap, !placeholder, !queryWaiting {
                content.onTapGesture { perform(tap) }.accessibilityAddTraits(.isButton)
            } else {
                content
            }
        }
        // An image or label arriving mid-move belongs at the card's current
        // position, even when its parent is still travelling to the final frame.
        .geometryGroup()
        .cmsInspectorID("Cms.cards.card")
    }

    // MARK: Text

    @ViewBuilder
    private func textParts(tone: CmsResolvedCardStyle.Tone?) -> some View {
        if let eyebrow = parts.eyebrow {
            line(eyebrow, look: "eyebrow", color: tone?.muted, relativeTo: .caption, uppercase: style.flag("eyebrow", "uppercase"),
                 tracking: style.number("eyebrow", "letterSpacing")).modifier(CmsPieceMark("line.eyebrow"))
        }
        if let title = parts.title { line(title, look: "title", color: tone?.text, relativeTo: .headline).modifier(CmsPieceMark("line.title")) }
        if let body = parts.body { line(body, look: "body", color: tone?.text, relativeTo: .body).modifier(CmsPieceMark("line.body")) }
        if let value = parts.value { line(value, look: "value", color: tone?.text, relativeTo: .largeTitle).modifier(CmsPieceMark("line.value")) }
        if let figures = parts.figures, let summaries = breakdowns(for: figures) {
            CmsCardBreakdowns(values: summaries, foreground: tone?.text ?? style.color("figures", "valueColor"), theme: runtime.theme, runtime: runtime)
        } else if let figures = parts.figures, !figures.isEmpty {
            CmsSideBySide(spacing: style.number("figures", "gap"), alignment: .top) {
                ForEach(figures.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(figures[i].label)
                            .cmsWholeWords(figures[i].label)
                            .modifier(CmsScaledFont(theme: style.theme, size: style.number("figures", "labelSize"),
                                                    weight: .regular, relativeTo: .caption))
                            .foregroundStyle(tone?.muted ?? style.color("figures", "labelColor"))
                        filled(figures[i].value) { text in
                            Text(text)
                                .cmsWholeWords(String(text.characters))
                                .modifier(CmsScaledFont(theme: style.theme, size: style.number("figures", "valueSize"),
                                                        weight: CmsTypography.weight(css: Double(style.number("figures", "valueWeight"))),
                                                        relativeTo: .headline))
                                .foregroundStyle(tone?.text ?? style.color("figures", "valueColor"))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        if let lines = parts.lines {
            ForEach(lines.indices, id: \.self) { i in
                let listStyle = style.listStyle
                HStack(spacing: 6) {
                    if let image = lines[i].image, !column(image).pictureCandidates(instance.row ?? [:]).isEmpty {
                        CmsColumnPicture(candidates: column(image).pictureCandidates(instance.row ?? [:]),
                                         size: listStyle.inlineImageSize, cornerRadius: listStyle.inlineImageRadius)
                            .accessibilityHidden(true)
                    }
                    filled(lines[i]) { text in
                        Text(text)
                            .modifier(listStyle.scaledFont(listStyle.style.lines?.size, fallback: 14,
                                                           weight: listStyle.style.lines?.weight, relativeTo: .subheadline))
                            .foregroundStyle(tone?.muted ?? listStyle.color(listStyle.style.lines?.color) ?? listStyle.subtitleColor)
                    }
                }
            }
        }
        if let chip = parts.chip, let row = instance.row, let look = column(chip).chip(row) {
            CmsChipView(style: style.listStyle, chip: look)
        }
    }

    private func line(_ line: CmsCardLine, look: String, color: Color?, relativeTo: Font.TextStyle,
                      uppercase: Bool = false, tracking: CGFloat = 0) -> some View {
        filled(line, uppercase: uppercase) { text in
            Text(text)
                .tracking(tracking)
                .modifier(CmsScaledFont(theme: style.theme, size: style.number(look, "size"),
                                        weight: CmsTypography.weight(css: Double(style.number(look, "weight"))),
                                        relativeTo: relativeTo))
                .foregroundStyle(color ?? style.color(look, "color"))
        }
    }

    /// A line's words, or a placeholder of the same look while a source it
    /// reads is still coming. While a written card's query loads, only that
    /// query's slots are placeholders, inline, and the words around them and
    /// built-in slots (`{today}`) draw at once. An empty line draws nothing.
    @ViewBuilder
    private func filled<V: View>(_ line: CmsCardLine, uppercase: Bool = false,
                                 @ViewBuilder _ draw: (AttributedString) -> V) -> some View {
        let slots = CmsListRowLayout.slots(line.text).map { CmsCards.splitSlot($0).column }
        let waiting = slots.contains { slot in
            guard let dot = slot.firstIndex(of: ".") else { return false }
            return pendingAlias(String(slot[..<dot]))
        }
        let cased: (String) -> String = { uppercase ? $0.uppercased() : $0 }
        if waiting {
            draw(AttributedString("Loading value")).redacted(reason: .placeholder)
        } else if queryWaiting, let row = CmsCards.waitingRow(for: line.text, row: instance.row) {
            let words = CmsListRowLayout.fill(line.text, row: row, column: column)
                .map { runtime.resolveTemplate($0, rowContext: row) } ?? CmsCards.waitingMark
            draw(waitingText(CmsCards.waitingSegments(words), cased: cased))
                .accessibilityLabel(Text(cased(words.replacingOccurrences(of: CmsCards.waitingMark, with: "loading"))))
        } else if let text = filledText(line.text) {
            draw(AttributedString(cased(text)))
        }
    }

    /// Words with an inline placeholder for each slot still waiting: the
    /// slot's room in the line's own font, filled with the system fill.
    private func waitingText(_ segments: [(text: String, placeholder: Bool)],
                             cased: (String) -> String) -> AttributedString {
        var out = AttributedString()
        for segment in segments {
            if segment.placeholder {
                var mark = AttributedString("\u{2007}\u{2007}\u{2007}\u{2007}\u{2007}\u{2007}")
                if !placeholder { mark.backgroundColor = Color.ripul(system: .systemFill) }
                out += mark
            } else {
                out += AttributedString(cased(segment.text))
            }
        }
        return out
    }

    private func breakdowns(for figures: [CmsCardParts.Figure]) -> [CmsCardBreakdown]? {
        guard !placeholder, !queryWaiting, let row = instance.row, !figures.isEmpty,
              figures.allSatisfy({ $0.breakdownColumn != nil }) else { return nil }
        let results = figures.compactMap { figure in
            CmsCardBreakdown(figure, row: row, value: filledText(figure.value.text),
                             parameter: figure.periodParameter.flatMap { runtime.parameters[$0] })
        }
        return results.count == figures.count ? results : nil
    }

    private func filledText(_ text: String) -> String? {
        // A written card without a query still fills built-in slots ({today}).
        let words = CmsListRowLayout.fill(text, row: instance.row ?? [:], column: column)
        return words.map { runtime.resolveTemplate($0, rowContext: instance.row) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: Media

    @ViewBuilder
    private func mediaView(_ media: CmsCardMedia, top: Bool, tone: CmsResolvedCardStyle.Tone?) -> some View {
        let size = style.number("media", "size")
        let shapeName = style.string("media", "shape") ?? "roundedSquare"
        let radius: CGFloat = shapeName == "circle" ? size / 2 : shapeName == "square" || shapeName == "none" ? 0 : size * 0.25
        let glyphColour = tone?.text ?? style.color("media", "tint")
        switch media {
        case .badge(let iconColumn, let colorColumn):
            if let row = instance.row, let name = row.string(iconColumn), !name.isEmpty {
                let fill = colorColumn.flatMap { row.string($0) }.flatMap { runtime.color($0) ?? CmsCss.color($0) }
                CmsMarkerView(candidates: [], color: fill ?? runtime.theme.primary, size: size, request: 0,
                              cache: nil, fallback: .icon(name), rounded: shapeName != "circle")
                    .accessibilityHidden(true)
            }
        case .symbol(let name) where shapeName == "none":
            // No tile: the symbol fills the size, as an app's own glyph does.
            Image(systemName: CmsNavIcon.symbol(for: name) ?? name)
                .resizable().scaledToFit()
                .foregroundStyle(glyphColour)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        case .glyph(let source):
            let candidates = CmsCards.mediaCandidates(source, chain: [], row: instance.row, column: column)
            if !candidates.isEmpty {
                CmsColumnPicture(candidates: candidates, size: size, cornerRadius: 0, template: glyphColour)
                    .padding(shapeName == "none" ? 0 : size * 0.2)
                    .frame(width: size, height: size)
                    .background(shapeName == "none" ? nil : RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(tone.map { $0.text.opacity(0.18) } ?? style.color("media", "fill")))
                    .accessibilityHidden(true)
            }
        case .symbol(let name):
            Image(systemName: CmsNavIcon.symbol(for: name) ?? name)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(tone?.text ?? style.color("media", "tint"))
                .frame(width: size, height: size)
                // On a toned card the badge is the tone's text colour at 18%, the
                // symbol in it (the web's rule), so the symbol reads.
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(tone.map { $0.text.opacity(0.18) } ?? style.color("media", "fill")))
                .accessibilityHidden(true)
        case .image(let source, let chain):
            let candidates = CmsCards.mediaCandidates(source, chain: chain, row: instance.row, column: column)
            if !candidates.isEmpty {
                if top {
                    CmsChainImage(candidates: candidates)
                        .frame(maxWidth: .infinity)
                        .frame(height: style.number("media", "topHeight"))
                        .clipped()
                } else {
                    // No tile: the picture whole, in its own colours, as an app's own icon.
                    CmsColumnPicture(candidates: candidates, size: size, cornerRadius: radius, fit: shapeName == "none")
                }
            }
        case .date(let columnName):
            let parts = CmsListRowLayout.dateParts(instance.row.flatMap { CmsColumnPresentation.field($0, columnName) })
            if parts != nil {
                CmsDateBlock(style: style.listStyle, parts: parts)
                    .frame(width: size + 8)
            }
        }
    }

    // MARK: The accessory

    @ViewBuilder
    private func accessoryView(_ accessory: CmsCardAccessory, tone: CmsResolvedCardStyle.Tone?) -> some View {
        if let look = accessory.textLook {
            Button(accessory.label) { perform(accessory.action) }
                .buttonStyle(CmsCardButtonStyle(look: look, style: style, accent: tone?.accent))
                .modifier(CmsPieceMark("accessory"))
        } else {
            roundAccessory(accessory, tone: tone)
        }
    }

    /// A round button at the top trailing corner: the picture when there is one,
    /// else the initials of its name, else its symbol; the tone's text on 18% of it,
    /// as a toned card's symbol badge. Passing the badge as `CmsColumnPicture`'s
    /// fallback (rather than stacking it behind in a `ZStack`) ensures images with
    /// transparent cutouts (such as icon silhouettes) show the card surface cleanly
    /// without a fallback glyph bleeding through.
    private func roundAccessory(_ accessory: CmsCardAccessory, tone: CmsResolvedCardStyle.Tone?) -> some View {
        let size = accessory.size
        let text = tone?.text ?? style.color("title", "color")
        let name = accessory.initials.flatMap(filledText)
        let initials = CmsCardAccessory.initials(name)
        let candidates = accessory.image.map { CmsCards.mediaCandidates($0, chain: [], row: instance.row, column: column) } ?? []
        let fallbackBadge = ZStack {
            Circle().fill(text.opacity(0.18))
            if initials.isEmpty {
                Image(systemName: CmsNavIcon.symbol(for: accessory.symbol ?? "person") ?? "person.fill")
                    .font(.system(size: size * 0.45, weight: .semibold))
            } else {
                Text(initials)
                    .font(style.theme.font(size: size * 0.4, weight: .bold))
                    .minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(text)
        .frame(width: size, height: size)

        return Button { perform(accessory.action) } label: {
            Group {
                if !candidates.isEmpty {
                    CmsColumnPicture(
                        candidates: candidates,
                        size: size,
                        cornerRadius: size / 2,
                        fallback: AnyView(fallbackBadge)
                    )
                } else {
                    fallbackBadge
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessory.label)
    }

    // MARK: Buttons

    private func buttonsRow(_ buttons: [CmsCardButton], tone: CmsResolvedCardStyle.Tone?,
                            fullWidth: Bool = false, equalWidth: Bool = false, from: Int = 0) -> some View {
        let accent = tone?.accent ?? (fullWidth ? style.theme.color(role: .accent) : nil)
        let colour = accent ?? style.color("buttons", "color")
        let iconSize = style.number("buttons", "iconSize")
        let centred = style.string("buttons", "align") == "center"
        let buildButton: (CmsCardButton) -> AnyView = { b in
            let customColour = b.color.flatMap { runtime.color($0) ?? CmsCss.color($0) }
            let customText = b.textColor.flatMap { runtime.color($0) ?? CmsCss.color($0) }
            let btnAccent = customColour ?? accent
            let btnColour = btnAccent ?? colour
            if b.look == "icon" {
                return AnyView(
                    Button { perform(b.action) } label: {
                        buttonIcon(b, colour: btnColour, size: iconSize)
                            .frame(width: max(44, iconSize), height: max(44, iconSize))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(b.label)
                    .disabled(placeholder)
                )
            }
            return AnyView(
                Button { perform(b.action) } label: {
                    HStack(spacing: 6) {
                        if b.image != nil {
                            buttonIcon(b, colour: b.look == "filled" ? style.color("buttons", "onColor") : (customText ?? btnColour),
                                       size: style.number("buttons", "size") + 2)
                                .frame(height: style.number("buttons", "size"))
                        }
                        else if let symbol = CmsNavIcon.symbol(for: b.icon) { Image(systemName: symbol).frame(height: style.number("buttons", "size")) }
                        Text(b.label)
                            .lineLimit(equalWidth && !typeSize.isAccessibilitySize ? 1 : nil)
                            .minimumScaleFactor(equalWidth ? 0.8 : 1)
                    }
                    .frame(maxWidth: (fullWidth || equalWidth) ? .infinity : nil,
                           minHeight: fullWidth ? max(0, (b.look == "plain" ? 36 : 44) - 2 * style.number("buttons", "paddingVertical")) : nil)
                }
                .buttonStyle(CmsCardButtonStyle(look: b.look, style: style, accent: btnAccent,
                                                textColor: customText, strokeWidth: customColour != nil ? 1.5 : 1))
                .disabled(placeholder)
            )
        }
        return Group {
            if equalWidth {
                CmsSideBySide(spacing: style.number("buttons", "gap")) {
                    ForEach(buttons.indices, id: \.self) { i in
                        buildButton(buttons[i]).modifier(CmsPieceMark("button.\(from + i)"))
                    }
                }
            } else {
                CmsSideBySide(spacing: style.number("buttons", "gap"), centred: centred, stacks: !buttons.contains { $0.look == "icon" }, wraps: true) {
                    ForEach(buttons.indices, id: \.self) { i in
                        buildButton(buttons[i]).modifier(CmsPieceMark("button.\(from + i)"))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: centred ? .center : .leading)
    }

    /// A button's picture as a glyph in its colour, else its symbol.
    @ViewBuilder
    private func buttonIcon(_ b: CmsCardButton, colour: Color, size: CGFloat) -> some View {
        if let image = b.image {
            let candidates = CmsCards.mediaCandidates(image, chain: [], row: instance.row, column: column)
            CmsColumnPicture(candidates: candidates, size: size, cornerRadius: 0, template: colour)
        } else if let symbol = CmsNavIcon.symbol(for: b.icon) ?? b.icon {
            Image(systemName: symbol).resizable().scaledToFit()
                .foregroundStyle(colour)
                .frame(width: size, height: size)
        }
    }
}

/// The middle two thirds of a line.
private struct CmsShortRule: Shape {
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: rect.width / 6, dy: 0)) }
}

/// A card's button in the style's look: filled, outlined, tinted or plain.
struct CmsCardButtonStyle: ButtonStyle {
    let look: String
    let style: CmsResolvedCardStyle
    let accent: Color?
    var textColor: Color? = nil
    var strokeWidth: CGFloat = 1

    func makeBody(configuration: Configuration) -> some View {
        let colour = accent ?? style.color("buttons", "color")
        let labelColor = textColor ?? (look == "filled" ? style.color("buttons", "onColor") : colour)
        let shape = RoundedRectangle(cornerRadius: min(style.number("buttons", "cornerRadius"), 999), style: .continuous)
        return configuration.label
            .labelStyle(CmsCardButtonLabel(line: style.number("buttons", "size")))
            .modifier(CmsScaledFont(theme: style.theme, size: style.number("buttons", "size"),
                                    weight: CmsTypography.weight(css: Double(style.number("buttons", "weight"))), relativeTo: .body))
            .foregroundStyle(labelColor)
            .padding(.horizontal, look == "plain" ? 0 : style.number("buttons", "paddingHorizontal"))
            .padding(.vertical, style.number("buttons", "paddingVertical"))
            .background {
                switch look {
                case "filled": shape.fill(CmsPortalTheme.fill(colour, to: accent == nil ? style.run("buttons", "color") : nil))
                case "tinted": shape.fill(colour.opacity(0.12))
                case "outlined": shape.strokeBorder(colour, lineWidth: strokeWidth)
                default: Color.clear
                }
            }
            // Words alone stand close to what is over them, and are still as easy to press as the rest.
            .contentShape(look == "plain" ? AnyShape(Rectangle().inset(by: -4)) : AnyShape(shape))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// A symbol and the words beside it. The words say how tall the button is: a tall symbol (Share's) made its button taller than the next one.
private struct CmsCardButtonLabel: LabelStyle {
    let line: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.frame(height: line)
            configuration.title
        }
    }
}

private struct CmsCardBareSurfaceKey: EnvironmentKey {
    static let defaultValue = false
}

private struct CmsCardIsFlushKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var cmsCardBareSurface: Bool {
        get { self[CmsCardBareSurfaceKey.self] }
        set { self[CmsCardBareSurfaceKey.self] = newValue }
    }

    /// A card with no room at its sides: a page in the middle of a surface that several share, which stands away from that surface's own.
    var cmsCardIsFlush: Bool {
        get { self[CmsCardIsFlushKey.self] }
        set { self[CmsCardIsFlushKey.self] = newValue }
    }
}

// MARK: - The carousel

/// A paged sideways carousel: one card at a time, the system's page dots
/// and the count beside them, a height that follows the card on show (or the
/// tallest), a glimpse of the next, autoplay and loop. Also the section
/// carousel's pages. A `centered` one has a strip of its own.
struct CmsPagedCarousel<Page: View>: View {
    let ids: [String]
    let options: CmsCardsProps.Carousel
    let style: CmsResolvedCardStyle
    let initialId: String?
    @ViewBuilder let page: (String) -> Page

    @State private var current: String?
    @State private var heights: [String: CGFloat] = [:]
    @State private var liveProgress: CGFloat? = nil
    @State private var displayedHeight: CGFloat? = nil
    @State private var didApplyInitialScroll = false
    @Environment(\.cmsBleed) private var bleed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(ids: [String], options: CmsCardsProps.Carousel, style: CmsResolvedCardStyle,
         initialId: String? = nil, @ViewBuilder page: @escaping (String) -> Page) {
        self.ids = ids
        self.options = options
        self.style = style
        self.initialId = initialId
        self.page = page
        let start = initialId.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        _current = State(initialValue: start)
    }

    private var index: Int {
        if let current, let i = ids.firstIndex(of: current) { return i }
        if let initialId, let i = ids.firstIndex(of: initialId) { return i }
        return 0
    }

    private var displayIndex: Int {
        if let p = liveProgress, !ids.isEmpty {
            return min(max(Int(p.rounded()), 0), ids.count - 1)
        }
        return index
    }

    private var shouldAnimateHeight: Bool {
        options.animateHeight && !reduceMotion && options.height != "tallest"
    }

    /// Interpolates smoothly between adjacent slide heights for a fractional scroll position.
    static func interpolatedHeight(progress: CGFloat, ids: [String], heights: [String: CGFloat], fallback: CGFloat?) -> CGFloat? {
        guard !ids.isEmpty else { return fallback }
        let clamped = min(max(progress, 0), CGFloat(ids.count - 1))
        let lo = Int(floor(clamped))
        let hi = Int(ceil(clamped))
        guard ids.indices.contains(lo), ids.indices.contains(hi),
              let hLo = heights[ids[lo]], let hHi = heights[ids[hi]] else { return fallback }
        if lo == hi { return hLo }
        let t = clamped - CGFloat(lo)
        return hLo + (hHi - hLo) * t
    }

    @ViewBuilder
    private func slides(shared: Bool) -> some View {
        let gap = shared ? 0 : style.number("carousel", "gap")
        let content = ForEach(ids, id: \.self) { id in
            page(id)
                .environment(\.cmsCardBareSurface, shared)
                // A card narrower than the block (a glimpse of the next one
                // showing) keeps its radius inside a bleeding block.
                .environment(\.cmsBleed, options.peek > 0 ? nil : bleed)
                .containerRelativeFrame(.horizontal) { width, _ in max(width - options.peek, 0) }
                .modifier(CmsCarouselPageHeight(id: id))
                .id(id)
        }
        // Small carousels pre-measure all slides on frame 1 so the very first swipe animates smoothly.
        if ids.count <= 12 {
            HStack(alignment: .top, spacing: gap) { content }.scrollTargetLayout()
        } else {
            LazyHStack(alignment: .top, spacing: gap) { content }.scrollTargetLayout()
        }
    }

    var body: some View {
        let activeId = current ?? initialId ?? ids.first ?? ""
        let settledHeight = options.height == "tallest" ? heights.values.max() : heights[activeId]
        let shared = options.sharedSurface && options.peek == 0
        let gap = shared && options.centered == nil ? 0 : style.number("carousel", "gap")
        let liveHeight: CGFloat? = {
            if shouldAnimateHeight, let p = liveProgress {
                return Self.interpolatedHeight(progress: p, ids: ids, heights: heights, fallback: displayedHeight ?? settledHeight)
            }
            return displayedHeight ?? settledHeight
        }()
        let radius = style.number("surface", "cornerRadius")
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let scroll = Group {
            if let centered = options.centered {
                CmsCenteredStrip(ids: ids, centered: centered, gap: gap, loops: options.loop, stopPerCard: options.stopPerCard, current: $current) { id in
                    page(id)
                        .environment(\.cmsCardBareSurface, shared)
                        .environment(\.cmsCardIsFlush, shared)
                        .environment(\.cmsBleed, nil)
                        .modifier(CmsCarouselPageHeight(id: id))
                }
                .frame(height: liveHeight, alignment: .top)
                .onPreferenceChange(CmsCarouselHeights.self) { heights.merge($0) { _, new in new } }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        slides(shared: shared)
                    }
                    .modifier(CmsCarouselScrollTargetModifier(stopPerCard: options.stopPerCard, pagingFits: shared && gap == 0))
                    .scrollPosition(id: $current)
                    .modifier(CmsCarouselScrollProgressTracker(
                        enabled: shouldAnimateHeight && ids.count > 1,
                        peek: options.peek,
                        gap: gap,
                        progress: $liveProgress
                    ))
                    .frame(height: liveHeight, alignment: .top)
                    .onPreferenceChange(CmsCarouselHeights.self) { newHeights in
                        heights.merge(newHeights) { _, new in new }
                        if !didApplyInitialScroll, let target = initialId, ids.contains(target), heights[target] != nil {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                proxy.scrollTo(target, anchor: .leading)
                                current = target
                            }
                            didApplyInitialScroll = true
                        }
                    }
                    .task(id: "\(initialId ?? "")-\(ids.joined(separator: ","))") {
                        guard !didApplyInitialScroll, let target = initialId, ids.contains(target) else { return }
                        await Task.yield()
                        guard !didApplyInitialScroll else { return }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            proxy.scrollTo(target, anchor: .leading)
                            current = target
                        }
                        didApplyInitialScroll = true
                    }
                }
            }
        }
        .onChange(of: settledHeight) { _, newHeight in
            guard liveProgress == nil else { return }
            guard let newHeight else { return }
            if displayedHeight == nil || !shouldAnimateHeight {
                displayedHeight = newHeight
            } else if abs((displayedHeight ?? 0) - newHeight) > 0.5 {
                withAnimation(.easeInOut(duration: 0.28)) {
                    displayedHeight = newHeight
                }
            }
        }
        .onChange(of: liveProgress) { oldVal, newVal in
            if oldVal != nil && newVal == nil, let settledHeight {
                if !shouldAnimateHeight {
                    displayedHeight = settledHeight
                } else if abs((displayedHeight ?? 0) - settledHeight) > 0.5 {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        displayedHeight = settledHeight
                    }
                } else {
                    displayedHeight = settledHeight
                }
            } else if let newVal, shouldAnimateHeight,
                      let interp = Self.interpolatedHeight(progress: newVal, ids: ids, heights: heights, fallback: displayedHeight) {
                displayedHeight = interp
            }
        }

        Group {
            if shared {
                VStack(spacing: 0) {
                    scroll.clipped()
                    if ids.count > 1 && options.indicator != "none" {
                        ZStack {
                            if options.indicator != "count" {
                                CmsPageDots(count: ids.count, current: displayIndex, style: style, isSmall: options.hasSmallDots) { i in
                                    withAnimation(shouldAnimateHeight ? .easeInOut(duration: 0.28) : nil) { current = ids[i] }
                                }
                                .fixedSize()
                            }
                            if options.indicator != "dots" {
                                HStack {
                                    Spacer(minLength: 0)
                                    Text("\(displayIndex + 1) of \(ids.count)")
                                        .font(style.theme.font(size: style.number("carousel", "countSize"), weight: .medium))
                                        .foregroundStyle(style.color("carousel", "countColor"))
                                        .monospacedDigit()
                                }
                                .padding(.trailing, style.number("surface", "padding"))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        // The system's dots have room of their own over them and under them.
                        .padding(.top, options.hasSmallDots ? 4 : 0)
                        .padding(.bottom, options.hasSmallDots ? 18 : 10)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Card \(displayIndex + 1) of \(ids.count)")
                    }
                }
                .background {
                    shape.fill(style.color("surface", "fill"))
                        .shadow(color: style.rgba("surface", "shadow", "color").withAlpha(Double(style.number("surface", "shadow", "opacity"))).color,
                                radius: style.number("surface", "shadow", "radius"), y: style.number("surface", "shadow", "offsetY"))
                }
                .overlay {
                    if style.number("surface", "border", "width") > 0 {
                        shape.stroke(style.color("surface", "border", "color"), lineWidth: style.number("surface", "border", "width"))
                    }
                }
            } else {
                VStack(spacing: 8) {
                    scroll.scrollClipDisabled()
                    if ids.count > 1 && options.indicator != "none" {
                        HStack(spacing: 8) {
                            if options.indicator != "count" {
                                CmsPageDots(count: ids.count, current: displayIndex, style: style, isSmall: options.hasSmallDots) { i in
                                    withAnimation(shouldAnimateHeight ? .easeInOut(duration: 0.28) : nil) { current = ids[i] }
                                }
                                .fixedSize()
                            }
                            if options.indicator != "dots" {
                                Text("\(displayIndex + 1) of \(ids.count)")
                                    .font(style.theme.font(size: style.number("carousel", "countSize"), weight: .regular))
                                    .foregroundStyle(style.color("carousel", "countColor"))
                                    .monospacedDigit()
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Card \(displayIndex + 1) of \(ids.count)")
                    }
                }
            }
        }
        .onAppear {
            if current == nil || !(ids.contains(current!)) {
                current = initialId.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
            }
            if displayedHeight == nil, let settledHeight {
                displayedHeight = settledHeight
            }
        }
        .onChange(of: ids) { _, newIds in
            if let current, newIds.contains(current) { return }
            didApplyInitialScroll = false
            current = initialId.flatMap { newIds.contains($0) ? $0 : nil } ?? newIds.first
        }
        .task(id: "\(options.autoplayMs ?? 0)-\(ids.count)") {
            guard let ms = options.autoplayMs, ms > 0, ids.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
                guard !Task.isCancelled else { return }
                let next = index + 1
                if next < ids.count { withAnimation(shouldAnimateHeight ? .easeInOut(duration: 0.28) : nil) { current = ids[next] } }
                else if options.loop { withAnimation(shouldAnimateHeight ? .easeInOut(duration: 0.28) : nil) { current = ids[0] } }
            }
        }
    }
}

/// Switches carousel scroll physics between free view-aligned flicks (default) and strict one-card-per-flick stops.
private struct CmsCarouselScrollTargetModifier: ViewModifier {
    let stopPerCard: Bool
    let pagingFits: Bool

    func body(content: Content) -> some View {
        if stopPerCard {
            if pagingFits {
                content.scrollTargetBehavior(.paging)
            } else {
                content.scrollTargetBehavior(.viewAligned(limitBehavior: .always))
            }
        } else {
            content.scrollTargetBehavior(.viewAligned)
        }
    }
}

/// Reports live fractional horizontal page progress while a carousel is actively scrolling (iOS 18+ / macOS 15+).
private struct CmsCarouselScrollProgressTracker: ViewModifier {
    let enabled: Bool
    let peek: CGFloat
    let gap: CGFloat
    @Binding var progress: CGFloat?
    @State private var isScrolling = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *), enabled {
            content
                .onScrollPhaseChange { _, newPhase in
                    // Track live scroll offset during user drag and momentum deceleration; programmatic
                    // dot taps (.animating) use withAnimation on displayedHeight instead of snapping.
                    let active = newPhase == .interacting || newPhase == .decelerating
                    isScrolling = active
                    if !active { progress = nil }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    let step = max(geo.containerSize.width - peek, 1) + gap
                    return (geo.contentOffset.x + geo.contentInsets.leading) / step
                } action: { _, newProgress in
                    guard isScrolling else { return }
                    progress = newProgress
                }
        } else {
            content
        }
    }
}

/// A page as tall as it asks to be, told to its carousel.
private struct CmsCarouselPageHeight: ViewModifier {
    let id: String

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            // scroll-ok: one behind each page, for the height the carousel takes from it
            .background(GeometryReader { proxy in
                Color.clear.preference(key: CmsCarouselHeights.self, value: [id: proxy.size.height])
            })
    }
}

private struct CmsCarouselHeights: PreferenceKey {
    static var defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// The system's page dots (`UIPageControl`), in the style's colours; when
/// there are more dots than fit, they scroll as the system's do.
struct CmsPageDots: View {
    let count: Int
    let current: Int
    let style: CmsResolvedCardStyle
    /// Six points across and as far apart, in place of the system's.
    var isSmall = false
    let select: (Int) -> Void

    var body: some View {
        #if canImport(UIKit)
        if isSmall { dots(6) } else {
            CmsPageControl(count: count, current: current,
                           dot: UIColor(style.color("carousel", "dot")),
                           active: UIColor(style.color("carousel", "dotActive")),
                           select: select)
        }
        #else
        dots(isSmall ? 6 : 7)
        #endif
    }

    private func dots(_ size: CGFloat) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == current ? style.color("carousel", "dotActive") : style.color("carousel", "dot"))
                    .frame(width: size, height: size)
            }
        }
    }
}

#if canImport(UIKit)
private struct CmsPageControl: UIViewRepresentable {
    let count: Int
    let current: Int
    let dot: UIColor
    let active: UIColor
    let select: (Int) -> Void

    func makeUIView(context: Context) -> UIPageControl {
        let control = UIPageControl()
        control.hidesForSinglePage = true
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UIPageControl, context: Context) {
        context.coordinator.select = select
        control.numberOfPages = count
        control.currentPage = current
        control.pageIndicatorTintColor = dot
        control.currentPageIndicatorTintColor = active
    }

    func makeCoordinator() -> Coordinator { Coordinator(select: select) }

    final class Coordinator: NSObject {
        var select: (Int) -> Void
        init(select: @escaping (Int) -> Void) { self.select = select }
        @objc func changed(_ control: UIPageControl) { select(control.currentPage) }
    }
}
#endif

/// A card held while its query loads: the system's placeholder look.
struct CmsCardsLoadingCard: View {
    let style: CmsResolvedCardStyle

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.number("surface", "cornerRadius"), style: .continuous)
        VStack(alignment: .leading, spacing: 6) {
            Text("Loading this card").font(style.theme.font(size: style.number("title", "size"), weight: .semibold))
            Text("Loading the details of this card").font(style.theme.font(size: style.number("body", "size"), weight: .regular))
        }
        .lineLimit(1)
        // A style whose cards have no margin of their own leaves it to each card's layout, which isn't here yet.
        .padding(max(16, style.number("surface", "padding")))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(style.color("surface", "fill")))
        .redacted(reason: .placeholder)
        .accessibilityLabel("Loading")
    }
}
