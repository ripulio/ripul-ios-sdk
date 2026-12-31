#if os(iOS)
import SwiftUI
import UIKit

/// Forms of a site drawn by themselves and out of sight, for somebody who looks at what is on them (the Sites editor's sheet of
/// every text box).
///
/// They are the app's own form views on a runtime of their own. It has the site's theme and nothing else of a person's: no rows, no
/// sign-in, and a connection that refuses whatever is asked of it at once, so that drawing fifty forms asks no server for anything.
@MainActor
package final class CmsFormSpecimens {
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
    }

    /// A form as a page of the app, with these answers in it. `places` is told where each of its boxes is.
    package func form(_ mutation: CmsMutationDef, values: [String: CmsJSON], places: CmsBlockPlaces) -> AnyView {
        runtime.mutationDefs = [mutation.slug: mutation]
        return around(places) {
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

    private func around(_ places: CmsBlockPlaces, @ViewBuilder _ content: () -> some View) -> AnyView {
        AnyView(NavigationStack { content() }
            .environmentObject(runtime)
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
