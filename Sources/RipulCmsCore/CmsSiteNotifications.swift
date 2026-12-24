import Foundation

/// `portalConfig.notifications`: what the notifications a site's own server sends do in its iPhone app
/// (docs/architecture/cmsNotifications.md). The server says what kind each one is; what a tap or a button of that kind
/// opens is the site's to say, so a new kind needs no new app.
package struct CmsSiteNotifications: Equatable {
    package struct Button: Equatable {
        package var label: String
        /// Where it goes, as a card's `open`, with `run` for an action there. One with none only puts the notification away.
        package var open: CmsJSON?
    }

    package struct Kind: Equatable {
        /// What the server calls it, and its Apple `category`: iOS looks its buttons up by that.
        package var name: String
        package var open: CmsJSON?
        package var buttons: [Button] = []
        /// Queries to read again when one arrives with the app open.
        package var refetch: [String] = []
    }

    /// The action that tells the site's server where this phone can be reached. (A setting called `token` would be refused
    /// by the copy of the site a phone keeps: `CmsPublicField`.)
    package struct Register: Equatable {
        package var run: String
        package var inputs: [String: CmsJSON]
    }

    /// A service the site's server sends through, other than Apple's own, and what it knows each build of the app by
    /// (`bundle`, with names of the service's). None of it is a secret: every copy of an app that uses it carries it.
    package struct Service: Equatable {
        package var kind: String
        package var apps: [[String: String]]

        /// What it knows this build by. The first, when a build is listed twice.
        package func settings(for bundle: String?) -> [String: String]? { apps.first { $0["bundle"] == bundle && bundle != nil } }
    }

    package var kinds: [Kind] = []
    /// The value of a notification that says its kind. Its Apple `category` when the site names none.
    package var kindIn: String?
    /// The value that may hold an address to open.
    package var linkIn: String?
    /// Where one goes that is of no kind listed here.
    package var otherwise: CmsJSON?
    package var register: Register?
    package var service: Service?
    /// The app asks to show them as soon as somebody is signed in. iOS puts the question once, and keeps the answer.
    package var asksSignedIn = false

    package init?(_ raw: CmsJSON?) {
        guard let o = raw?.objectValue else { return nil }
        func named(_ key: String) -> String? { o.string(key).flatMap { $0.isEmpty ? nil : $0 } }
        kindIn = named("kindIn")
        linkIn = named("linkIn")
        otherwise = o["otherwise"]
        if let r = o.object("register"), let run = r.string("run"), !run.isEmpty {
            register = Register(run: run, inputs: r.object("inputs") ?? ["token": .string("{token}")])
        }
        if let v = o.object("service"), let kind = v.string("kind"), !kind.isEmpty {
            service = Service(kind: kind, apps: (v["apps"]?.arrayValue ?? []).compactMap { $0.objectValue?.compactMapValues(\.stringValue) })
        }
        kinds = (o["kinds"]?.arrayValue ?? []).flatMap { raw -> [Kind] in
            guard let k = raw.objectValue else { return [] }
            let names = k["kind"]?.stringValue.map { [$0] } ?? (k["kind"]?.arrayValue ?? []).compactMap(\.stringValue)
            // iOS shows four at most.
            let buttons = (k["buttons"]?.arrayValue ?? []).prefix(4).compactMap { raw -> Button? in
                guard let b = raw.objectValue, let label = b.string("label"), !label.isEmpty else { return nil }
                return Button(label: label, open: b["open"] == .null ? nil : b["open"])
            }
            let refetch = (k["refetch"]?.arrayValue ?? []).compactMap(\.stringValue)
            return names.filter { !$0.isEmpty }.map { Kind(name: $0, open: k["open"], buttons: buttons, refetch: refetch) }
        }
        asksSignedIn = o.string("ask") == "signedIn"
        guard !kinds.isEmpty || linkIn != nil || otherwise != nil || register != nil || asksSignedIn else { return nil }
    }

    // MARK: One of them

    /// What a notification says for itself: each value beside Apple's own (`aps`), and what is inside one of them as
    /// `details.order_id`. Many servers send such a part as JSON text.
    package static func values(_ sent: [AnyHashable: Any]) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        for (key, value) in sent {
            guard let key = key as? String, key != "aps" else { continue }
            var said = json(value)
            if let text = said.stringValue, text.hasPrefix("{"),
               let inside = try? JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8)) { said = inside } // main-thread-ok: Apple delivers 4 KB at most
            out[key] = said
            for (name, inner) in said.objectValue ?? [:] { out[key + "." + name] = inner }
        }
        return out
    }

    private static func json(_ value: Any) -> CmsJSON {
        switch value {
        case let text as String: return .string(text)
        case let number as NSNumber:
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        case let fields as [AnyHashable: Any]:
            return .object(Dictionary(fields.compactMap { key, value in (key as? String).map { ($0, json(value)) } }, uniquingKeysWith: { first, _ in first }))
        case let items as [Any]: return .array(items.map(json))
        default: return .null
        }
    }

    package func kind(of values: [String: CmsJSON], category: String) -> Kind? {
        let name = kindIn.map { CmsPrimitives.text(values[$0]) } ?? category
        return kinds.first { $0.name == name }
    }

    package enum Press: Equatable {
        /// A page, with an action to run there when `when` still holds.
        case page(CmsWidgetLink, when: CmsJSON?)
        case address(URL)
        /// The app opens as it was.
        case nothing
    }

    /// What a tap (no button) or one of the buttons asks for. A button is known by its words, not its place: iOS may still
    /// show the ones the site had yesterday.
    package func press(_ button: String?, values: [String: CmsJSON], category: String) -> Press {
        guard let open = open(button, values: values, category: category)?.objectValue else { return .nothing }
        if let address = open.string("url") {
            let text = CmsPrimitives.fill(address) { name, _ in CmsPrimitives.text(CmsPrimitives.rowValue(values, name)) }
            return text.flatMap(URL.init(string:)).flatMap { $0.scheme == nil ? nil : .address($0) } ?? .nothing
        }
        guard let page = open.string("page"), !page.isEmpty else { return .nothing }
        // Short of a value the page wanted, the page itself still opens.
        return .page(CmsWidgetLink(.object(open), from: values) ?? CmsWidgetLink(page: page), when: open["when"])
    }

    private func open(_ button: String?, values: [String: CmsJSON], category: String) -> CmsJSON? {
        let kind = kind(of: values, category: category)
        if let button { return kind?.buttons.first { $0.label == button }?.open }
        if let open = kind?.open, open != .null { return open }
        if let linkIn, let address = values[linkIn], !CmsPrimitives.text(address).isEmpty { return .object(["url": address]) }
        return otherwise
    }

    /// The names before a dot, in what a press opens, that the notification carries nothing under: `current_visit` for
    /// `{current_visit.id}`. The site may have a query called that, whose first row says it.
    package func wants(_ button: String?, values: [String: CmsJSON], category: String) -> Set<String> {
        guard let open = open(button, values: values, category: category)?.objectValue else { return [] }
        let slots = ["params", "choose", "inputs"].flatMap { (open.object($0) ?? [:]).values.compactMap(\.stringValue) }
        return Set(slots.compactMap { text in
            guard text.hasPrefix("{"), text.hasSuffix("}"), let dot = text.firstIndex(of: ".") else { return nil }
            let name = String(text[text.index(after: text.startIndex)..<dot])
            return values[name] == nil ? name : nil
        })
    }

    // MARK: Where they are sent

    /// What the action is given: `{token}` is this phone's, and anything else is as written.
    package func telling(_ token: String) -> (run: String, inputs: [String: CmsJSON])? {
        register.map { r in (r.run, r.inputs.mapValues { $0 == .string("{token}") ? .string(token) : $0 }) }
    }
}
