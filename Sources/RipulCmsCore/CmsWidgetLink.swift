import Foundation

/// Where a tap on a widget goes: `open` as on a card, `{ page, query?, params? }`, and `choose` for
/// the page's own choice lists. Its values are the widget's rows as it is drawn, so they travel in the
/// link: a tap often starts the app, and what a page is about is usually chosen in it.
public struct CmsWidgetLink: Equatable {
    public var page: String
    /// The query whose chosen row the page reads, and that row.
    public var query: String?
    public var row: [String: CmsJSON] = [:]
    /// What to pick in the page's choice lists, by the list's slug.
    public var choices: [String: String] = [:]

    public init(page: String) { self.page = page }

    /// `open`, its values filled from a row. nil with no page, or when a value isn't there: the page
    /// would wait for it, so the tap only opens the app.
    package init?(_ open: CmsJSON?, from row: [String: CmsJSON]) {
        guard let o = open?.objectValue, let page = o.string("page"), !page.isEmpty else { return nil }
        self.page = page
        query = o.string("query").flatMap { $0.isEmpty ? nil : $0 }
        if query != nil {
            for (name, raw) in o.object("params") ?? [:] {
                guard let value = Self.value(raw, from: row) else { return nil }
                self.row[name] = value
            }
        }
        for (list, raw) in o.object("choose") ?? [:] {
            guard let value = Self.value(raw, from: row) else { return nil }
            choices[list] = CmsPrimitives.text(value)
        }
    }

    /// `{pay.job_id}` is that column's own value, a number still a number. Anything else is as written.
    private static func value(_ raw: CmsJSON, from row: [String: CmsJSON]) -> CmsJSON? {
        guard let text = raw.stringValue, text.hasPrefix("{"), text.hasSuffix("}") else { return raw == .null ? nil : raw }
        let value = CmsPrimitives.rowValue(row, String(text.dropFirst().dropLast()))
        return CmsPrimitives.text(value).isEmpty ? nil : value
    }

    // MARK: As an address

    private static let host = "ripul-page", details = "with"

    /// `shop://ripul-page/order?with={"query":"orders","row":{"id":12}}`, from `base` "shop://ripul-page/".
    package func url(base: String) -> URL? {
        guard var parts = URLComponents(string: base + page) else { return nil }
        var with: [String: CmsJSON] = [:]
        if let query, !row.isEmpty { with["query"] = .string(query); with["row"] = .object(row) }
        if !choices.isEmpty { with["choose"] = .object(choices.mapValues(CmsJSON.string)) }
        if !with.isEmpty {
            let encoder = JSONEncoder() // main-thread-ok: a few values, in the widget extension
            encoder.outputFormatting = .sortedKeys
            guard let data = try? encoder.encode(with) else { return nil } // main-thread-ok: as above
            parts.queryItems = [URLQueryItem(name: Self.details, value: String(decoding: data, as: UTF8.self))]
        }
        return parts.url
    }

    /// The link an app was opened with. nil when it isn't one of these.
    package init?(url: URL) {
        guard url.host == Self.host, let page = url.pathComponents.dropFirst().first, !page.isEmpty else { return nil }
        self.page = page
        guard let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == Self.details })?.value,
              text.utf8.count <= 2000, let with = try? JSONDecoder().decode([String: CmsJSON].self, from: Data(text.utf8)) else { return } // main-thread-ok: at most 2 KB
        if let query = with.string("query"), let row = with.object("row") {
            self.query = query
            self.row = row.filter { !CmsPrimitives.text($0.value).isEmpty }
        }
        choices = (with.object("choose") ?? [:]).compactMapValues(\.stringValue)
    }
}

extension CmsWidgetDeclaration {
    /// Whether a tap on this widget could have made the link. Any app or web page can open one, so
    /// the app takes no more from it than the site's own widgets put there.
    package func offers(_ link: CmsWidgetLink) -> Bool {
        opens.contains { open in
            func names(_ key: String) -> Set<String> { Set((open.object(key) ?? [:]).keys) }
            return open.string("page") == link.page && (link.query == nil || open.string("query") == link.query)
                && names("params").isSuperset(of: link.row.keys) && names("choose").isSuperset(of: link.choices.keys)
        }
    }
}
