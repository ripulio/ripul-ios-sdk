import Combine
import Foundation

/// Addresses that open a page of the site's own app (`portalConfig.links`): the link in an email or a text, a tag to
/// tap, a code to scan. The web's `cmsSiteLinks.ts`, held equal by `cmsSiteLinks.cases.json`.
///
/// Which addresses reach the app is settled when it is built: its scheme, and its associated domains. What each one
/// opens is the site's. It opens a page, with what the address says chosen there, and never saves anything: any app or
/// web page can open an address.
struct CmsSiteLinks: Equatable {
    struct Link: Equatable {
        var words: [String]
        /// As a card's `open`: `{ page, query?, params?, choose? }`.
        var open: CmsJSON
    }

    var links: [Link] = []

    init(_ raw: CmsJSON? = nil) {
        links = (raw?.arrayValue ?? []).compactMap { entry in
            guard let o = entry.objectValue, let open = o["open"], open.objectValue?.string("page")?.isEmpty == false else { return nil }
            let paths = o["path"]?.stringValue.map { [$0] } ?? (o["path"]?.arrayValue ?? []).compactMap(\.stringValue)
            let words = paths.map(Self.word).filter { !$0.isEmpty }
            return words.isEmpty ? nil : Link(words: words, open: open)
        }
    }

    /// What an address asks for. Short of a value the site wanted from it, the page itself still opens.
    func link(for url: URL) -> CmsWidgetLink? {
        let word = Self.word(of: url)
        guard !word.isEmpty, let link = links.first(where: { $0.words.contains(word) }),
              let page = link.open.objectValue?.string("page") else { return nil }
        let said = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .compactMap { item in item.value.map { (item.name, CmsJSON.string($0)) } }
        var found = CmsWidgetLink(link.open, from: Dictionary(said, uniquingKeysWith: { first, _ in first })) ?? CmsWidgetLink(page: page)
        found.run = nil
        found.inputs = [:]
        return found
    }

    /// `basic_rights`, `Basic-Rights` and `basicRights` are one.
    static func word(_ text: String) -> String {
        text.lowercased().filter { $0 != "-" && $0 != "_" && !$0.isWhitespace }
    }

    /// An address's own word: the last part of its path, or its host when it has no path (`shop://documents`).
    static func word(of url: URL) -> String {
        guard let host = url.host, !host.isEmpty else { return "" }
        if let last = url.pathComponents.last(where: { $0 != "/" }) { return word(last) }
        return isWeb(url) ? "" : word(host)
    }

    private static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased() ?? "") }

    // MARK: Until there is a site to read it by

    static let waiting = CurrentValueSubject<(url: URL, at: Date)?, Never>(nil)

    /// Keeps the address the app was opened with. An address often starts the app, and then waits for the site to load
    /// or for the person to sign in. True for a web address, which can only have been meant for this. One in the app's
    /// own scheme may be somebody else's (a sign-in coming back), so the app looks at it as well.
    static func open(_ url: URL) -> Bool {
        guard url.host?.isEmpty == false else { return false }
        waiting.send((url, Date()))
        return isWeb(url)
    }

    /// The address that waits, once. It is forgotten after ten minutes.
    static func take(now: Date = Date()) -> URL? {
        guard let waited = waiting.value else { return nil }
        waiting.send(nil)
        return now.timeIntervalSince(waited.at) < 600 ? waited.url : nil
    }
}
