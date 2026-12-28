import Foundation

/// One unfinished form (`action.form.finishLater`, chrome-extension/docs/architecture/cmsKeptForms.md). Values are the
/// action contract's own, by input name; times are ISO 8601. `sentAt` is the server's `changedAt` when this phone's copy
/// and the server's were last the same.
package struct CmsKeptForm: Equatable {
    package var key: String
    package var mutation: String
    /// The form's title as it read when it was left.
    package var title: String
    package var startedAt: String
    package var changedAt: String
    /// When it runs out, if nobody touches it.
    package var until: String
    /// What the form was opened with: the record's values, its key among them.
    package var opened: [String: CmsJSON]
    /// Those of them the form didn't show, such as the record's key.
    package var unseen: [String]?
    /// What was entered: everything on a new record's form, only what was changed on one that is there already.
    package var values: [String: CmsJSON]
    /// The step it was left on, counted from 0 among those shown.
    package var step: Int?
    /// Inputs whose pictures stayed on the device they were added on.
    package var missing: [String]?
    /// The same, of what the form was opened with, and what of it is never kept.
    package var missingOpened: [String]?
    package var sentAt: String?

    /// The one in a server's answer or in a file. A list's entry has no answers.
    package init?(_ json: CmsJSON?) {
        guard let o = json?.objectValue, let key = o.string("key"), let mutation = o.string("mutation"),
              let startedAt = o.string("startedAt"), let changedAt = o.string("changedAt"), let until = o.string("until") else { return nil }
        func names(_ name: String) -> [String]? {
            let list = o[name]?.arrayValue?.compactMap(\.stringValue) ?? []
            return list.isEmpty ? nil : list
        }
        self.key = key
        self.mutation = mutation
        self.startedAt = startedAt
        self.changedAt = changedAt
        self.until = until
        title = o.string("title") ?? ""
        opened = o.object("opened") ?? [:]
        values = o.object("values") ?? [:]
        unseen = names("unseen")
        step = o.double("step").flatMap { $0 >= 1 ? Int($0) : nil }
        missing = names("missing")
        missingOpened = names("missingOpened")
        sentAt = o.string("sentAt")
    }

    /// As it is written in a file, and sent.
    package var json: [String: CmsJSON] {
        var out: [String: CmsJSON] = ["key": .string(key), "mutation": .string(mutation), "title": .string(title), "startedAt": .string(startedAt),
                                      "changedAt": .string(changedAt), "until": .string(until), "opened": .object(opened), "values": .object(values)]
        for (name, list) in [("unseen", unseen), ("missing", missing), ("missingOpened", missingOpened)] {
            if let list, !list.isEmpty { out[name] = .array(list.map(CmsJSON.string)) }
        }
        if let step { out["step"] = .number(Double(step)) }
        if let sentAt { out["sentAt"] = .string(sentAt) }
        return out
    }

    /// What a list needs of it.
    package var entry: CmsKeptForm {
        var form = CmsKeptForm(key: key, mutation: mutation, title: title, startedAt: startedAt, changedAt: changedAt, until: until)
        form.sentAt = sentAt
        return form
    }

    package init(key: String, mutation: String, title: String, startedAt: String, changedAt: String, until: String,
                 opened: [String: CmsJSON] = [:], values: [String: CmsJSON] = [:]) {
        (self.key, self.mutation, self.title) = (key, mutation, title)
        (self.startedAt, self.changedAt, self.until) = (startedAt, changedAt, until)
        (self.opened, self.values) = (opened, values)
    }
}

/// The rules of finishing a form later: what a form is kept under, what is and isn't kept of it, when it has run out, and
/// which copy counts. The native twin of `packages/shared-types/src/cmsKeptForms.ts`, held to `cmsKeptForms.cases.json`, so
/// a form kept on the website opens here.
package enum CmsKeptForms {
    package typealias Row = [String: CmsJSON]

    /// The unfinished forms of whoever is looking, as rows any block can draw.
    package static let query = "host:kept_forms"
    static let days = 30
    static let maxDays = 365
    /// Pictures and files together: over this they stay on the phone.
    static let pictureBytes = 1_000_000

    /// How many days the form keeps one, or nil when it isn't one that can be finished later.
    package static func days(_ setting: CmsJSON?) -> Int? {
        switch setting {
        case .bool(true)?: return days
        case .object(let o)?:
            guard case .number(let n)? = o["days"], n.isFinite, n >= 1 else { return days }
            return Int(min(Double(maxDays), n.rounded(.down)))
        default: return nil
        }
    }

    // MARK: Times

    package static func time(_ text: String) -> Date? { CmsActionForm.parseTimestamp(text) }

    package static func text(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // To the whole millisecond, as the website writes it.
        return f.string(from: Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000))
    }

    package static func until(_ changedAt: String, days: Int) -> String {
        time(changedAt).map { text($0.addingTimeInterval(Double(days) * 86_400)) } ?? changedAt
    }

    package static func hasRunOut(_ until: String, now: Date) -> Bool { time(until).map { $0 <= now } ?? true }

    // MARK: What it belongs to

    /// What a form was opened with, those of it the form doesn't show, and whether its mutation only ever adds.
    package struct Opening: Equatable {
        package var mutation: String
        package var opened: Row
        package var unseen: [String]
        package var adds = false

        package init(mutation: String, opened: Row, unseen: [String], adds: Bool = false) {
            (self.mutation, self.opened, self.unseen, self.adds) = (mutation, opened, unseen, adds)
        }

        /// The record it was opened on, by the values that tell it apart: its `id`, else whatever the form was opened with
        /// and doesn't show. Nil for a new one.
        package var record: [String: String]? {
            guard !adds else { return nil }
            var by: [String: String] = [:]
            for name in unseen { if let text = CmsKeptForms.told(opened[name]) { by[name] = text } }
            if let id = by["id"] { return ["id": id] }
            return by.isEmpty ? nil : by
        }

        /// What it is kept under, for one person: the mutation, and the record; for a new one, the values it opened with.
        package var key: String {
            let by = record ?? opened.compactMapValues(CmsKeptForms.told)
            guard !by.isEmpty else { return mutation + ".new" }
            let names = by.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            return mutation + "." + CmsKeptForms.digest(names.map { $0 + "\u{1f}" + by[$0]! }.joined(separator: "\u{1e}"))
        }
    }

    private static func told(_ value: CmsJSON?) -> String? {
        switch value {
        case .string(let s)?: return s.isEmpty ? nil : s
        case .bool(let b)?: return b ? "true" : "false"
        case .number(let n)? where n.isFinite: return CmsSlots.numberString(n)
        default: return nil
        }
    }

    /// FNV-1a, 64 bits, over UTF-8: short, and the same in every language.
    private static func digest(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        let hex = String(h, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    // MARK: What is kept

    private static let secretName = try! NSRegularExpression(
        pattern: #"(^|_)(password|passcode|passphrase|secret|cvc|cvv)(_|$)|(^|_)pin(_code|_number)?$"#)
    private static let camel = try! NSRegularExpression(pattern: "([a-z0-9])([A-Z])")
    private static let notWord = try! NSRegularExpression(pattern: "[^A-Za-z0-9]+")

    /// An input that is never kept: one said to be `private`, or named for a password or a PIN.
    package static func neverKept(_ input: CmsActionInputDef) -> Bool {
        if input.private == true { return true }
        func replacing(_ rule: NSRegularExpression, in text: String, with template: String) -> String {
            rule.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }
        let name = replacing(notWord, in: replacing(camel, in: input.name, with: "$1_$2"), with: "_").lowercased()
        return secretName.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// `values` with only what the form still has and may keep. `leave`: more names that stay out (`presets.privateFills`).
    package static func keepable(_ inputs: [CmsActionInputDef], _ values: Row, leave: [String] = []) -> Row {
        var out: Row = [:]
        for input in inputs {
            guard let value = values[input.name], !neverKept(input), !leave.contains(input.name) else { continue }
            let secret = Set((input.fields ?? []).filter(neverKept).map(\.name))
            if !secret.isEmpty, case .array(let items) = value {
                out[input.name] = .array(items.map { item in
                    guard case .object(let o) = item else { return item }
                    return .object(o.filter { !secret.contains($0.key) })
                })
            } else {
                out[input.name] = value
            }
        }
        return out
    }

    /// What a form was opened with, as it may be kept. `lost`: names that held something and may not be, which only the
    /// record itself can give again.
    package static func opened(_ inputs: [CmsActionInputDef], _ values: Row, leave: [String] = []) -> (opened: Row, lost: [String]) {
        let kept = keepable(inputs, values, leave: leave)
        let lost = inputs.map(\.name).filter { name in
            switch values[name] {
            case nil, .null?, .string("")?, .array([])?: return false
            case let value?: return kept[name] != value
            }
        }
        return (kept, lost.sorted())
    }

    /// The size of the pictures and files in a value, as they are written in it (`dataUrl`).
    package static func pictures(_ value: CmsJSON?) -> Int {
        switch value {
        case .string(let s)?: return s.hasPrefix("data:") || (s.hasPrefix("{") && s.contains("\"dataUrl\"")) ? s.utf8.count : 0
        case .array(let list)?: return list.reduce(0) { $0 + pictures($1) }
        case .object(let o)?: return pictures(o)
        default: return 0
        }
    }
    package static func pictures(_ values: Row) -> Int { values.values.reduce(0) { $0 + pictures($1) } }

    /// The form as the server is sent it: its pictures left out, and said to be, when they are over the limit together.
    package static func forServer(_ kept: CmsKeptForm) -> CmsKeptForm {
        var form = kept
        form.sentAt = nil
        guard pictures(form.values) + pictures(form.opened) > pictureBytes else { return form }
        func away(_ values: inout Row, _ names: [String]?) -> [String]? {
            let left = values.filter { pictures($0.value) > 0 }.map(\.key)
            for name in left { values[name] = nil }
            let all = Set(names ?? []).union(left).sorted()
            return all.isEmpty ? nil : all
        }
        form.missing = away(&form.values, form.missing)
        form.missingOpened = away(&form.opened, form.missingOpened)
        return form
    }

    // MARK: Two copies of one

    /// What the server has of one: `unknown` when it wasn't asked or didn't answer.
    package enum There: Equatable { case unknown, none, form(CmsKeptForm) }

    /// The copy that counts: the one touched last. One the server had, untouched here since, that it has no more was finished
    /// or discarded on another device. Pictures that never left this phone are put back into the server's copy.
    package static func newest(_ here: CmsKeptForm?, _ there: There, now: Date) -> CmsKeptForm? {
        let mine = here.flatMap { hasRunOut($0.until, now: now) ? nil : $0 }
        var theirs: CmsKeptForm?
        switch there {
        case .unknown: return mine
        case .none: break
        case .form(let form): theirs = hasRunOut(form.until, now: now) ? nil : form
        }
        guard var form = theirs else { return mine.flatMap { $0.sentAt == $0.changedAt ? nil : $0 } }
        if let mine, isLater(mine.changedAt, orSameAs: form.changedAt) { return mine }
        func back(_ names: [String]?, from: Row?, into: inout Row) -> [String]? {
            var left: [String] = []
            for name in names ?? [] {
                if let value = from?[name], pictures(value) > 0 { into[name] = value } else { left.append(name) }
            }
            return left.isEmpty ? nil : left
        }
        form.missing = back(form.missing, from: mine?.values, into: &form.values)
        form.missingOpened = back(form.missingOpened, from: mine?.opened, into: &form.opened)
        form.sentAt = form.changedAt
        return form
    }

    private static func isLater(_ a: String, orSameAs b: String) -> Bool {
        (time(a) ?? .distantPast) >= (time(b) ?? .distantPast)
    }

    /// The rows of `host:kept_forms`: each form once, the last touched first. `there` is nil when the server didn't say.
    package static func rows(_ here: [CmsKeptForm], _ there: [CmsKeptForm]?, now: Date) -> [Row] {
        let listed = Set((there ?? []).map(\.key))
        var by: [String: CmsKeptForm] = [:]
        for form in here where !hasRunOut(form.until, now: now) {
            if there != nil, !listed.contains(form.key), form.sentAt == form.changedAt { continue }
            by[form.key] = form
        }
        for form in there ?? [] where !hasRunOut(form.until, now: now) {
            if let mine = by[form.key], isLater(mine.changedAt, orSameAs: form.changedAt) { continue }
            by[form.key] = form
        }
        return by.values.sorted { a, b in
            let (x, y) = (time(a.changedAt) ?? .distantPast, time(b.changedAt) ?? .distantPast)
            return x == y ? a.key < b.key : x > y
        }.map {
            ["key": .string($0.key), "mutation": .string($0.mutation), "title": .string($0.title),
             "started_at": .string($0.startedAt), "changed_at": .string($0.changedAt)]
        }
    }

    // MARK: Answers

    /// A half-filled form's answers as they are kept: the contract's values, blank ones null, right or not. With `than`, only
    /// those that differ from it: a record's edits.
    package static func values(_ inputs: [CmsActionInputDef], draft: [String: CmsActionForm.Draft],
                               than: [String: CmsActionForm.Draft]? = nil) -> Row {
        var out: Row = [:]
        for input in inputs where input.fromComputed == nil && CmsActionForm.control(for: input) != .unsupported {
            guard let answer = draft[input.name], than == nil || than?[input.name] != answer else { continue }
            let control = CmsActionForm.control(for: input)
            switch answer {
            case .bool(let on): out[input.name] = .bool(on)
            case .date(let date): out[input.name] = date.map { .string(CmsActionForm.wireMoment($0, control: control, timeZone: .current)) } ?? .null
            case .tags(let tags): out[input.name] = .array(tags.map(CmsJSON.string))
            case .preserved(let raw): out[input.name] = raw
            case .list(let items, let removed): out[input.name] = CmsActionForm.listWire(input, items: items, removed: removed)
            case .text(let text) where control == .dates:
                out[input.name] = .array(CmsDateSets.value(itemField: nil, .string(text)).map(CmsJSON.string))
            case .text(let text):
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out[input.name] = .null }
                else if [.number, .duration].contains(control) {
                    out[input.name] = CmsTypedAmount.number(text, format: input.validation?.format).map(CmsJSON.number) ?? .string(text)
                } else { out[input.name] = .string(text) }
            }
        }
        return out
    }

    /// What was kept, as the form's controls hold it. Names the form no longer has are left out.
    package static func draft(_ inputs: [CmsActionInputDef], values: Row) -> [String: CmsActionForm.Draft] {
        let here = inputs.filter { values[$0.name] != nil && $0.fromComputed == nil && CmsActionForm.control(for: $0) != .unsupported }
        var draft = CmsActionForm.draft(here, values: values)
        for input in here {
            if values[input.name] == .null {
                // It was left blank: its default doesn't come back.
                switch draft[input.name] {
                case .bool?: draft[input.name] = .bool(false)
                case .date?: draft[input.name] = .date(nil)
                case .tags?: draft[input.name] = .tags([])
                case .list?: draft[input.name] = .list([], removed: [])
                default: draft[input.name] = .text("")
                }
            } else if let flag = input.removedItems?.flag, case .list(let items, _)? = draft[input.name] {
                // An item taken off a record's list is its id and the mark that says so.
                func gone(_ item: Row) -> Bool { item[flag] == .bool(true) }
                draft[input.name] = .list(items.filter { !gone($0) }, removed: items.filter(gone))
            }
        }
        return draft
    }
}
