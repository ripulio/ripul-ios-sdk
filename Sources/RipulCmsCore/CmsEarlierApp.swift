import Foundation

/// `portalConfig.earlierApp`: what the app that had this one's name before it left on a phone, and what becomes of it
/// (docs/architecture/cmsEarlierApp.md). An update keeps all of it: what that app had scheduled still arrives, and what it
/// watched is still watched, though nobody there knows it any more. This is what the site says of it, as the phone reads it.
package struct CmsEarlierApp: Equatable, Sendable {
    /// How the names of its scheduled notifications begin. They are taken out: the site's own take their place.
    package var notifications: [String]
    /// It watched for places, and for somebody on the move. That ends.
    package var places: Bool
    package var copies: Copies?
    package var runs: [Run]

    /// The copies it made in the person's calendar, of rows the site has too.
    package struct Copies: Equatable, Sendable {
        /// Which of the site's kinds they are (`calendarCopies`), the first unless named.
        package var kind: String?
        /// The setting with a calendar's own name for each copy, by its row's key.
        package var links: String
        /// The settings with whether new ones were copied, and to which calendar.
        package var on, place: String?
    }

    /// An action given what it kept in its settings, once.
    package struct Run: Equatable, Sendable {
        package var run: String
        /// The name of a setting for each input.
        package var inputs: [String: String]
    }

    package init?(_ raw: CmsJSON?) {
        guard let o = raw?.objectValue else { return nil }
        func name(_ value: CmsJSON?) -> String? { value?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        // Short ones would take in more than was meant: "a" is how half of them begin.
        notifications = (o["notifications"]?.arrayValue ?? []).compactMap(name).filter { $0.count >= Self.leastPrefix }
        places = o["places"] == .bool(true)
        let calendar = o["calendarCopies"]?.objectValue
        copies = name(calendar?["links"]).map { Copies(kind: name(calendar?["copies"]), links: $0, on: name(calendar?["on"]), place: name(calendar?["place"])) }
        var seen = Set<String>()
        runs = (o["run"]?.arrayValue ?? []).compactMap { entry in
            guard let run = name(entry.objectValue?["run"]), seen.insert(run).inserted else { return nil }
            let inputs = (entry.objectValue?["inputs"]?.objectValue ?? [:]).compactMapValues(name)
            return inputs.isEmpty ? nil : Run(run: run, inputs: inputs)
        }
        if notifications.isEmpty, !places, copies == nil, runs.isEmpty { return nil }
    }

    package static let leastPrefix = 4

    /// The names of its settings that belong to its copies, and to one action.
    package var copyNames: [String] { [copies?.links, copies?.on, copies?.place].compactMap { $0 } }

    // MARK: The names of its settings

    /// The queries whose first row a name takes something from: `{me.id}`.
    package static func queries(_ names: some Sequence<String>) -> Set<String> {
        var out = Set<String>()
        for name in names { _ = CmsPrimitives.fill(name) { slot, _ in out.insert(split(slot).query); return "x" } }
        out.remove("")
        return out
    }

    /// A name with its slots filled, or nil while one of them has nothing.
    package static func filled(_ name: String, first: (String) -> [String: CmsJSON]?) -> String? {
        var whole = true
        let out = CmsPrimitives.fill(name) { slot, _ in
            let (query, column) = split(slot)
            let text = first(query).map { CmsPrimitives.text($0[column]) } ?? ""
            if text.isEmpty { whole = false }
            return text
        }
        return whole ? out : nil
    }
    private static func split(_ slot: String) -> (query: String, column: String) {
        guard let dot = slot.firstIndex(of: ".") else { return ("", slot) }
        return (String(slot[..<dot]), String(slot[slot.index(after: dot)...]))
    }

    /// The setting a name means: itself, or the first in the order of the alphabet that fits around its one `*`. None of iOS's
    /// or this app's own.
    package static func setting(_ name: String, among all: some Sequence<String>) -> String? {
        guard !isPrivate(name) else { return nil }
        guard let star = name.firstIndex(of: "*") else { return name }
        let head = name[..<star], tail = name[name.index(after: star)...]
        guard head.count >= leastPrefix else { return nil }
        return all.filter { $0.count >= head.count + tail.count && $0.hasPrefix(head) && $0.hasSuffix(tail) && !isPrivate($0) }.min()
    }
    private static func isPrivate(_ name: String) -> Bool { ["io.ripul.", "ripul.", "com.apple.", "Apple", "NS", "WebKit"].contains { name.hasPrefix($0) } }

    /// What a setting holds, as an action's input: words, a number, yes or no, and lists of those. Anything else is left out.
    package static func value(_ raw: Any?) -> CmsJSON? {
        switch raw {
        case let text as String: return .string(text)
        case let number as NSNumber:
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : number.doubleValue.isFinite ? .number(number.doubleValue) : nil
        case let list as [Any]: return .array(list.compactMap(value))
        case let named as [String: Any]: return .object(named.compactMapValues(value))
        default: return nil
        }
    }

    /// Its calendar's names for the copies, by the row's key.
    package static func links(_ raw: Any?) -> [String: String] {
        (raw as? [String: Any] ?? [:]).compactMapValues { ($0 as? String).flatMap { $0.isEmpty ? nil : $0 } }
    }
}
