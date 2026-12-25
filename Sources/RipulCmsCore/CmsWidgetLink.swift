import Combine
import Foundation

/// Where a tap on a widget goes: `open` as on a card, `{ page, query?, params? }`, `choose` for the page's
/// own choice lists, and `run`, an action to run once the page is open. Its values are the widget's rows as it
/// is drawn, so they travel in the link: a tap often starts the app, and what a page is about is usually
/// chosen in it.
public struct CmsWidgetLink: Codable, Equatable {
    public var page: String
    /// The query whose chosen row the page reads, and that row.
    public var query: String?
    public var row: [String: CmsJSON] = [:]
    /// What to pick in the page's choice lists, by the list's slug.
    public var choices: [String: String] = [:]
    /// The action, and what it is given.
    public var run: String?
    public var inputs: [String: CmsJSON] = [:]
    /// The secret of the app's own widgets (`CmsWidgetStore.key`), as the link came with it.
    package var key: String?

    public init(page: String) { self.page = page }

    /// `open`, its values filled from a row. nil with no page, or when a value isn't there: the page
    /// would wait for it, so the tap only opens the app. An action short of a value isn't run: the page
    /// opens, and it can be done there.
    package init?(_ open: CmsJSON?, from row: [String: CmsJSON]) {
        guard let o = open?.objectValue, let page = o.string("page"), !page.isEmpty else { return nil }
        self.page = page
        query = o.string("query").flatMap { $0.isEmpty ? nil : $0 }
        if query != nil {
            guard let row = Self.filled(o.object("params"), from: row) else { return nil }
            self.row = row
        }
        guard let choices = Self.filled(o.object("choose"), from: row) else { return nil }
        self.choices = choices.mapValues { CmsPrimitives.text($0) }
        if let run = o.string("run"), !run.isEmpty, let inputs = Self.filled(o.object("inputs"), from: row) {
            self.run = run
            self.inputs = inputs
        }
    }

    /// nil when one of them isn't there.
    private static func filled(_ values: [String: CmsJSON]?, from row: [String: CmsJSON]) -> [String: CmsJSON]? {
        var out: [String: CmsJSON] = [:]
        for (name, raw) in values ?? [:] {
            guard let value = value(raw, from: row) else { return nil }
            out[name] = value
        }
        return out
    }

    /// `{pay.job_id}` is that column's own value, a number still a number. Anything else is as written.
    private static func value(_ raw: CmsJSON, from row: [String: CmsJSON]) -> CmsJSON? {
        guard let text = raw.stringValue, text.hasPrefix("{"), text.hasSuffix("}") else { return raw == .null ? nil : raw }
        let value = CmsPrimitives.rowValue(row, String(text.dropFirst().dropLast()))
        return CmsPrimitives.text(value).isEmpty ? nil : value
    }

    // MARK: As an address

    private static let host = "ripul-page", details = "with"

    /// What a widget's links start with: the app's own `shop://ripul-page/`, with the secret where an
    /// address has its user.
    package static func base(_ base: String?, key: String?) -> String? {
        guard let key, let base, let at = base.range(of: "://") else { return base }
        return base.replacingCharacters(in: at, with: "://\(key)@")
    }

    /// `shop://ripul-page/order?with={"query":"orders","row":{"id":12}}`, from `base` "shop://ripul-page/".
    package func url(base: String) -> URL? {
        guard var parts = URLComponents(string: base + page) else { return nil }
        var with: [String: CmsJSON] = [:]
        if let query, !row.isEmpty { with["query"] = .string(query); with["row"] = .object(row) }
        if !choices.isEmpty { with["choose"] = .object(choices.mapValues(CmsJSON.string)) }
        if let run { with["run"] = .string(run); with["inputs"] = .object(inputs) } else { parts.user = nil }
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
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        key = parts?.user
        guard let text = parts?.queryItems?.first(where: { $0.name == Self.details })?.value,
              text.utf8.count <= 2000, let with = try? JSONDecoder().decode([String: CmsJSON].self, from: Data(text.utf8)) else { return } // main-thread-ok: at most 2 KB
        if let query = with.string("query"), let row = with.object("row") {
            self.query = query
            self.row = row.filter { !CmsPrimitives.text($0.value).isEmpty }
        }
        choices = (with.object("choose") ?? [:]).compactMapValues(\.stringValue)
        run = with.string("run")
        inputs = with.object("inputs") ?? [:]
    }
}

public extension CmsWidgetLink {
    /// Asks the app for a page: a widget's tap or a Control Center button's press, both of which often
    /// start it. The link waits for a site to open the page in, or for the person to sign in, and is
    /// forgotten after ten minutes. False when it isn't one of these.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard let link = CmsWidgetLink(url: url) else { return false }
        waiting.send((link, Date()))
        return true
    }

    package static let waiting = CurrentValueSubject<(link: CmsWidgetLink, at: Date)?, Never>(nil)

    /// A press on one of the app's own notifications (`CmsPlaceReminders`), waiting as a link does. No other app can
    /// make one, so it needs no secret, and it says for itself when it still applies. `at`: when it was pressed.
    package static func pressed(_ link: CmsWidgetLink, when: CmsJSON?, at: Date = Date()) { answers.send((link, when, at)) }

    package static let answers = CurrentValueSubject<(link: CmsWidgetLink, when: CmsJSON?, at: Date)?, Never>(nil)

    package static func takeAnswer(now: Date = Date()) -> (link: CmsWidgetLink, when: CmsJSON?, late: Bool)? {
        guard let waited = answers.value else { return nil }
        answers.send(nil)
        return late(waited.at, now).map { (waited.link, waited.when, $0) }
    }

    /// What was asked for, once.
    package static func take(now: Date = Date()) -> (link: CmsWidgetLink, late: Bool)? {
        guard let waited = waiting.value else { return nil }
        waiting.send(nil)
        return late(waited.at, now).map { (waited.link, $0) }
    }

    /// After a minute only the page is opened: whoever has just signed in, or has a signal again, may have carried on
    /// since, so an action from before is said not to be done. nil after ten: nobody is waiting for the page either.
    private static func late(_ at: Date, _ now: Date) -> Bool? {
        let age = now.timeIntervalSince(at)
        return age < 600 ? age > 60 : nil
    }
}

extension CmsWidgetDeclaration {
    /// The `open` of this widget's that could have made the link. Any app or web page can open one, so
    /// the app takes no more from it than the site's own widgets put there.
    package func offer(_ link: CmsWidgetLink) -> [String: CmsJSON]? {
        opens.first { open in
            func names(_ key: String) -> Set<String> { Set((open.object(key) ?? [:]).keys) }
            return open.string("page") == link.page && (link.query == nil || open.string("query") == link.query)
                && names("params").isSuperset(of: link.row.keys) && names("choose").isSuperset(of: link.choices.keys)
                && (link.run == nil || open.string("run") == link.run) && names("inputs").isSuperset(of: link.inputs.keys)
        }
    }
}
