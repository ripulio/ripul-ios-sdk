import RipulCmsCore

/// A thing to draw, and what its pieces go by on the drawing (`CmsBlockPlaces.key(ofPiece:of:)`).
package struct CmsSpecimen: Sendable {
    package enum Kind: Sendable {
        /// A card with these parts, in the look its block has.
        case card([String: CmsJSON], style: String?)
        /// A layout by itself, on the page.
        case layout(CmsJSON)
        /// The same on the page's header.
        case onHeader(CmsJSON, style: String?)
        /// A page's button.
        case button([String: CmsJSON])
    }
    package let home: String
    package let kind: Kind
    /// The row it is drawn from.
    package let row: [String: CmsJSON]

    package init(home: String, kind: Kind, row: [String: CmsJSON]) { (self.home, self.kind, self.row) = (home, kind, row) }
}

#if os(iOS)
import SwiftUI
import UIKit

/// Forms, cards and buttons of a site drawn by themselves and out of sight, for somebody who looks at how they come out (the Sites
/// editor's *Compare*).
///
/// They are the app's own views on a runtime of their own. It has the site's theme and nothing else of a person's: no rows, no
/// sign-in, and a connection that refuses whatever is asked of it at once, so that drawing fifty forms asks no server for anything.
@MainActor
package final class CmsSpecimens {
    private let runtime: CmsRuntime
    /// As the site is drawn: one that is always light is, whatever was asked for.
    package var isDark: Bool { runtime.theme.isDark }

    package init(theme: CmsPortalThemeConfig?, functions: [CmsFunctionDef] = [], platform: CmsThemePlatform = .ios, isDark: Bool) {
        var config = CmsClientConfig(getToken: { nil }, baseUrl: "https://nowhere.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [Nowhere.self]
        config.urlSession = URLSession(configuration: session)
        config.keepsNothing = true
        runtime = CmsRuntime(cmsId: "specimens", client: CmsClient(config: config))
        runtime.functionDefs = Dictionary(functions.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        // Chosen, as on a phone of the editor's: a site that lets people choose starts in its own.
        runtime.updateEffectiveDark(isDark)
        runtime.updateColorMode(isDark ? .dark : .light)
        runtime.show(as: platform)
        runtime.useTheme(theme)
        // What an app does for itself is there to be pressed: this one does whatever it is asked to, and that is nothing.
        runtime.onHostAction = { _, _ in }
        runtime.showsFormsReady = true
    }

    /// A form as a page of the app, with these answers in it. `places` is told where each of its boxes is.
    package func form(_ mutation: CmsMutationDef, values: [String: CmsJSON], places: CmsBlockPlaces) -> AnyView {
        runtime.mutationDefs = [mutation.slug: mutation]
        return around(places, home: mutation.slug) {
            CmsRecordFormSheet(runtime: runtime, mutation: mutation, inputs: mutation.action?.inputs ?? [], values: values, onSave: { _ in nil }, editableValues: true, presentation: .page, onClose: { _ in })
        }
    }

    /// The form of one more thing for a list on a form: the box at `index` of its inputs.
    package func item(ofBox index: Int, on mutation: CmsMutationDef, values: [String: CmsJSON], places: CmsBlockPlaces) -> AnyView? {
        guard let inputs = mutation.action?.inputs, inputs.indices.contains(index), let fields = inputs[index].fields, !fields.isEmpty else { return nil }
        runtime.mutationDefs = [mutation.slug: mutation]
        return around(places) {
            CmsActionInputSheet(runtime: runtime, title: inputs[index].addLabel ?? "Add", inputs: fields, item: .init(values: values, saveLabel: "Add", onDone: { _ in }, onRemove: nil))
                .modifier(CmsFormItemMark(list: inputs[index].name, fields: fields))
                .environment(\.cmsFormPlace, CmsFormPlace(slug: mutation.slug, names: CmsFormPlace.names(inputs), over: nil))
        }
    }

    // MARK: - What is on a page

    /// The same of one of a card's own lines, by what it is there: its title, or what is under that. A card in a tone has that one's colours.
    package func lettered(line: String, ofCard style: String?) -> (size: Double, weight: Int, colour: UIColor) {
        let look = CmsResolvedCardStyle(config: runtime.themeConfig, block: style, theme: runtime.theme)
        return (Double(look.number(line, "size")), Int(look.number(line, "weight")), UIColor(look.color(line, "color")))
    }

    /// How a text of a layout is lettered, as the theme has it, without a drawing: its size, its weight and its colour. Nil for what
    /// only a row says.
    package func lettered(_ node: CmsJSON) -> (size: Double, weight: String, colour: UIColor)? {
        guard let text = CmsPrimitives.resolve(node, row: [:], rows: { _ in .error }).root, text.kind == "text" else { return nil }
        let named = runtime.theme.lettering(of: text), style = text.style ?? "body"
        let colour: Color? = switch text.color { case nil: runtime.theme.color(role: .text); case .role(let role): runtime.theme.color(role: role); default: nil }
        guard let colour, let size = named?.size ?? CmsPrimitives.textStyles[style] else { return nil }
        return (size, named?.weight ?? text.weight ?? (style == "headline" ? "semibold" : "regular"), UIColor(colour))
    }

    /// Some of a page's things one under another, as wide as they are there and on the page's own ground.
    package func designs(_ all: [CmsSpecimen], places: CmsBlockPlaces) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 16) {
            ForEach(all, id: \.home) { design in self.view(design).environment(\.cmsPieceHome, design.home) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(runtime.theme.background)
        .environmentObject(runtime)
        .environment(\.cmsBlockPlaces, places)
        .environment(\.horizontalSizeClass, .compact)
        .environment(\.colorScheme, isDark ? .dark : .light))
    }

    @ViewBuilder
    private func view(_ design: CmsSpecimen) -> some View {
        switch design.kind {
        case .card(let json, let style):
            if let card = CmsCard(.object(json)) {
                CmsCardFace(instance: CmsCardInstance(id: design.home, closeKey: design.home, card: card, row: design.row), parts: card.parts,
                            given: CmsResolvedCardStyle(config: runtime.themeConfig, block: style, theme: runtime.theme),
                            column: { CmsCards.presentation($0, columns: nil) }, pendingAlias: { _ in false }, placeholder: false, failed: nil,
                            retry: {}, perform: { _ in }, closeCard: {})
                    .modifier(CmsPieceMark("card"))
            }
        case .layout(let tree):
            CmsPrimitiveTree(tree: tree, row: design.row) { _, _ in }
        case .onHeader(let tree, let style):
            let band = CmsMasthead.style(runtime.themeConfig, named: style)
            CmsPrimitiveTree(tree: tree, row: design.row) { _, _ in }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background { band.fill.map { runtime.theme.color(role: $0) } ?? runtime.theme.primary }
        case .button(let props):
            CmsActionButtonBlockView(block: CmsBlock(id: design.home, type: "actionButton", props: props)).environment(\.cmsFloatingHost, props.string("placement") == "floating")
        }
    }

    private func around(_ places: CmsBlockPlaces, home: String? = nil, @ViewBuilder _ content: () -> some View) -> AnyView {
        AnyView(NavigationStack { content() }
            .environmentObject(runtime)
            .environment(\.cmsPieceHome, home)
            .environment(\.cmsBlockPlaces, places)
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.colorScheme, isDark ? .dark : .light))
    }

    /// Refuses everything at once.
    private final class Nowhere: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        override func stopLoading() {}
    }
}

extension CmsRuntime {
    /// Open a form over the page as a card would, with nothing from a row in it.
    package func bringUp(form slug: String) {
        guard mutationDefs[slug] != nil, let spec = CmsRowFormSpec(.object(["mutationSlug": .string(slug)])) else { return }
        switchedForm = CmsRecordFormRequest(spec: spec, row: [:])
    }
}
#endif
