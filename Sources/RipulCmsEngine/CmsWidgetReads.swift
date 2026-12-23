import Foundation
import RipulCmsCore

/// What the app leaves so that its widgets can fill themselves with it closed: how to read their
/// rows, and each widget as the site declares it now, on the Home Screen or not.
public struct CmsWidgetReads: Codable, Equatable {
    package struct Widget: Codable, Equatable {
        package var declaration: CmsJSON
        package var light: [String: String]
        package var dark: [String: String]
        package var fonts: [String: String]?

        package init(declaration: CmsJSON, look: CmsWidgetLook) {
            self.declaration = declaration
            light = look.light
            dark = look.dark
            fonts = look.fonts
        }
    }

    package static let currentVersion = 1
    package static let file = "reads"
    package var version = CmsWidgetReads.currentVersion
    package var pack: CmsReadPack
    /// By slug.
    package var widgets: [String: Widget]
    package var linkBase: String?

    /// A widget that reads something the pack hasn't got is left out: only the app can fill it.
    package init(pack: CmsReadPack, widgets: [String: Widget], linkBase: String?) {
        self.pack = pack
        self.widgets = widgets.filter { pack.slugs.isSuperset(of: CmsWidgetDeclaration($0.value.declaration)?.queries ?? []) }
        self.linkBase = linkBase
    }

    /// The widget with its rows read now. Throws rather than give half an answer.
    package func snapshot(_ slug: String, from library: CmsApiOperationRunner) async throws -> CmsWidgetSnapshot? {
        guard let entry = widgets[slug], let widget = CmsWidgetDeclaration(entry.declaration) else { return nil }
        var rows: [String: [[String: CmsJSON]]] = [:]
        for (name, source) in widget.data where source.of == nil {
            rows[name] = widget.kept(try await library.rows(source.query), of: source)
        }
        return CmsWidgetSnapshot(declaration: entry.declaration, rows: rows, light: entry.light, dark: entry.dark,
                                 linkBase: linkBase, fonts: entry.fonts)
    }
}
