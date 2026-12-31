import Foundation
import RipulCmsCore
import RipulCmsUI

/// Every text box of a site on one sheet, away from the forms they are on, for somebody who wants them alike.
///
/// Peter, 31 December 2026: "find me all text input boxes … to be able to check that they're all styled the same … outside of the
/// constructs of the site, so I don't have to drill into every page to get to it".
///
/// They are looked at as they come out (`SiteBoxReader`), and not as they are set. A site never says "text box": counted by their
/// settings WAC Next had 245 of them, or 165, or 282. Drawn, it has 121.
struct SiteBox: Identifiable, Equatable, Sendable {
    /// The form it is on, by its slug.
    let form: String
    /// Its settings, from the form down.
    let path: [SiteKey]
    /// What it is called on the form, or what it is saved as.
    let title: String
    let look: SiteBoxLook

    var id: String { form + "/" + SiteForm.written(path) }
}

/// What a text box looks like: what tells two of them apart at a glance.
struct SiteBoxLook: Hashable, Sendable {
    enum Place: String, Sendable { case over, before, none }
    enum Frame: Hashable, Sendable {
        /// On a ground of its own, in this colour.
        case filled(String)
        case line, bare
    }
    struct Words: Hashable, Sendable {
        let size: Double
        /// 100 to 900, in hundreds.
        let weight: Int
        /// `#12CEA8`.
        let ink: String
    }

    var name: Place
    var nameWords: Words?
    var typed: Words
    /// What is typed stands at the end of the line.
    var isAtEnd = false
    var frame: Frame
    /// Made for several lines.
    var isTall = false
}

// MARK: - In words

extension SiteBoxLook {
    /// "Green", "dark", "grey": a colour as somebody would say it.
    static func word(_ css: String) -> String {
        guard let colour = CmsRGBA(css: css) else { return "" }
        let light = 0.2126 * colour.r + 0.7152 * colour.g + 0.0722 * colour.b
        switch SiteColourFamily(css: css) {
        case .greys: return light > 0.985 ? "white" : light < 0.4 ? "dark" : "grey"
        case .purples: return "purple"
        case .pinks: return "pink"
        case .reds: return "red"
        case .oranges: return "orange"
        case .yellows: return "yellow"
        case .greens, .teals: return "green"
        case .blues: return "blue"
        }
    }

    private var frameWords: String {
        switch frame {
        case .filled(let css): Self.word(css) + " box"
        case .line: "line under"
        case .bare: name == .before ? "no line" : "no box"
        }
    }

    /// What is said of it, what tells most first. The first two are its name, and the rest are said where another has the same.
    private var said: [String] {
        let ink = Self.word(typed.ink) + " words"
        let first = name == .before ? ["name on the left", frameWords] : [frameWords, ink]
        return first + [name == .before ? ink : name == .none ? "no name" : "name over it", isTall ? "several lines" : "one line", isAtEnd ? "typed on the right" : "typed on the left",
                        "\(Self.weight(typed.weight)) words", "size \(typed.size.formatted(.number.precision(.fractionLength(0...1))))"]
            + (nameWords.map { ["\(Self.word($0.ink)) name", "\(Self.weight($0.weight)) name", "name size \($0.size.formatted(.number.precision(.fractionLength(0...1))))"] } ?? [])
    }

    static func weight(_ weight: Int) -> String {
        [100: "thin", 200: "extra light", 300: "light", 400: "regular", 500: "medium", 600: "semibold", 700: "bold", 800: "extra bold", 900: "black"][weight] ?? "\(weight)"
    }

    /// Each by as few words as tell it from the others: "Grey box, dark words".
    static func titles(_ looks: [SiteBoxLook]) -> [SiteBoxLook: String] {
        var out: [SiteBoxLook: String] = [:]
        for look in looks {
            let own = look.said, rest = looks.filter { $0 != look }.map(\.said)
            var kept = Array(own.prefix(2)), alike = rest.filter { Array($0.prefix(2)) == kept }
            for (index, more) in own.enumerated().dropFirst(2) where !alike.isEmpty {
                // Said only of the one that has it: the usual way goes without saying.
                let others = alike.filter { index < $0.count && $0[index] != more }
                guard !others.isEmpty else { continue }
                if !["name over it", "one line"].contains(more) { kept.append(more) }
                alike.removeAll { index >= $0.count || $0[index] != more }
            }
            // Told apart by nothing that has a word: by the colours themselves.
            if !alike.isEmpty { kept.append([look.typed.ink, look.nameWords?.ink].compactMap(\.self).joined(separator: " and ")) }
            let words = kept.joined(separator: ", ")
            out[look] = words.prefix(1).uppercased() + words.dropFirst()
        }
        return out
    }

    /// What it has that the other hasn't, and how far apart they are.
    func unlike(_ other: SiteBoxLook) -> (words: [String], distance: Int) {
        var words: [String] = [], distance = 0
        func add(_ said: String, _ far: Int) { words.append(said); distance += far }
        if frame != other.frame {
            switch (frame, other.frame) {
            case (.filled(let css), _): add("a \(Self.word(css)) box", 3)
            case (.line, _): add("a line under", 3)
            case (.bare, .line): add("no line under", 3)
            case (.bare, _): add("no box", 3)
            }
        }
        if name != other.name { add(name == .over ? "the name over it" : name == .before ? "the name on the left" : "no name over it", 3) }
        if typed.ink != other.typed.ink { add(Self.word(typed.ink) == Self.word(other.typed.ink) ? "words in another \(Self.word(typed.ink))" : "\(Self.word(typed.ink)) words", 2) }
        if typed.weight != other.typed.weight { add(typed.weight < other.typed.weight ? "lighter words" : "heavier words", 1) }
        if typed.size != other.typed.size { add(typed.size < other.typed.size ? "smaller words" : "larger words", 1) }
        if isAtEnd != other.isAtEnd { distance += 1; if name == other.name { words.append(isAtEnd ? "what is typed on the right" : "what is typed on the left") } }
        if let mine = nameWords, let theirs = other.nameWords, mine != theirs {
            add(mine.ink != theirs.ink ? "its name in another colour" : mine.size != theirs.size ? "a \(mine.size < theirs.size ? "smaller" : "larger") name" : "a \(mine.weight < theirs.weight ? "lighter" : "heavier") name", 1)
        }
        if isTall != other.isTall { distance += 1; if words.isEmpty { words.append(isTall ? "room for several lines" : "room for one line") } }
        return (words, distance)
    }
}

// MARK: - Together

/// All of them, by how they look.
struct SiteBoxSheet: Equatable, Sendable {
    struct Group: Identifiable, Equatable, Sendable {
        let look: SiteBoxLook
        /// "Grey box, dark words".
        let title: String
        let boxes: [SiteBox]
        /// One or two among many: what somebody who wants them alike is looking for.
        let isOdd: Bool
        /// "Like “Grey box, dark words”, but with no name over it".
        let like: String?
        var id: String { title }
    }

    /// Boxes that go by one name and don't look alike.
    struct Name: Identifiable, Equatable, Sendable {
        let title: String
        let groups: [Group]
        var id: String { title.lowercased() }
        var boxes: [SiteBox] { groups.flatMap(\.boxes) }
    }

    let groups: [Group]
    let names: [Name]
    var count: Int { groups.reduce(0) { $0 + $1.boxes.count } }
    var forms: Int { Set(groups.flatMap(\.boxes).map(\.form)).count }

    init(_ boxes: [SiteBox]) {
        var places: [SiteBoxLook: Int] = [:], together: [(look: SiteBoxLook, boxes: [SiteBox])] = []
        for box in boxes {
            if let at = places[box.look] { together[at].boxes.append(box) } else { places[box.look] = together.count; together.append((box.look, [box])) }
        }
        // The commonest first, and as the site has them where as many look one way as another.
        let order = together.enumerated().sorted { ($1.element.boxes.count, $0.offset) < ($0.element.boxes.count, $1.offset) }.map(\.element)
        let titles = SiteBoxLook.titles(order.map(\.look)), usual = order.filter { $0.boxes.count > 2 }
        let hasOdd = boxes.count >= 12 && !usual.isEmpty
        let groups = order.map { look, boxes in
            let isOdd = hasOdd && boxes.count <= 2
            let nearest = usual.map { (look: $0.look, unlike: look.unlike($0.look)) }.min { $0.unlike.distance < $1.unlike.distance }
            let like = isOdd ? nearest.flatMap { near in near.unlike.words.isEmpty || near.unlike.distance > 5 ? nil : "Like “\(titles[near.look] ?? "")”, but with \(near.unlike.words.joined(separator: " and "))" } : nil
            return Group(look: look, title: titles[look] ?? "", boxes: boxes, isOdd: isOdd, like: like)
        }
        self.groups = groups
        let byName = Dictionary(grouping: boxes) { $0.title.trimmingCharacters(in: .whitespaces).lowercased() }
        names = byName.values.compactMap { own -> Name? in
            guard Set(own.map(\.look)).count > 1, let first = own.first else { return nil }
            let own = Set(own.map(\.id))
            return Name(title: first.title, groups: groups.compactMap { group in
                let here = group.boxes.filter { own.contains($0.id) }
                return here.isEmpty ? nil : Group(look: group.look, title: group.title, boxes: here, isOdd: false, like: nil)
            }.sorted { $0.boxes.count > $1.boxes.count })
        }.sorted { ($1.groups.count, $1.boxes.count, $0.title) < ($0.groups.count, $0.boxes.count, $1.title) }
    }
}

// MARK: - A form all at once

extension SiteForm {
    /// What makes a box wait, shut or open something by itself.
    private static let waits: Set<String> = ["showWhen", "conditional", "visibleWhen", "readOnlyWhen", "lockWhenBound", "needs", "autoOpen", "requiresPlan"]

    /// A saved action whose form has everything on one page at once: each of its steps, what is folded away, and what waits for an
    /// answer. Each box is as it is set, and comes out as it does on its own form.
    static func whole(_ kept: [String: CmsJSON]) -> [String: CmsJSON] {
        var out = kept, action = kept.object("action") ?? [:]
        func open(_ sections: CmsJSON?) -> [CmsJSON] {
            (sections?.arrayValue ?? []).compactMap(\.objectValue).map { section in
                var section = section.filter { !waits.contains($0.key) }
                if section["collapsible"] != nil || section["collapsed"] != nil { section["collapsed"] = .bool(false) }
                return .object(section)
            }
        }
        var boxes = (action["inputs"]?.arrayValue ?? []).map { box in (box.objectValue ?? [:]).filter { !waits.contains($0.key) } }
        if var form = action.object("form") {
            let sections = open(form["sections"]) + (form["steps"]?.arrayValue ?? []).flatMap { open($0[["sections"]]) }
            // One with no place on a form that has a layout is what the page gives it as it opens: the record's own number, as a rule.
            func names(_ value: CmsJSON) -> [String] { value.stringValue.map { [$0] } ?? value.arrayValue?.flatMap(names) ?? value.objectValue?["row"].map(names) ?? [] }
            let placed = Set(sections.flatMap { names($0[["items"]] ?? .null) })
            if !placed.isEmpty { for index in boxes.indices where !placed.contains(boxes[index].string("name") ?? "") { boxes[index]["hidden"] = .bool(true) } }
            // Its steps are gone, and with them what opens or asks by itself, or is read again from a server.
            for key in ["steps", "start", "finishLater", "editSessionSlug", "presets", "confirmOnSubmit", "requireAny", "progress", "minCardHeight"] { form[key] = nil }
            form["sections"] = .array(sections)
            action["form"] = .object(form)
        }
        action["inputs"] = .array(boxes.map(CmsJSON.object))
        out["action"] = .object(action)
        return out
    }

    /// What somebody might type in it: its own hint, where that is an example. Nil for what isn't typed.
    static func likely(_ box: [String: CmsJSON]) -> CmsJSON? {
        guard box["options"] == nil || box["options"] == .null, box["optionsQuery"] == nil || box["optionsQuery"] == .null else { return nil }
        switch box.string("type") {
        case "integer": return .number(12)
        case "float", "number", "numeric", "decimal", "money": return .number(12.5)
        case "string", "text", nil: break
        default: return nil
        }
        let hint = box.string("placeholder") ?? "", name = name(of: box).lowercased()
        if hint.lowercased().hasPrefix("e.g.") || hint.lowercased().hasPrefix("eg.") || hint.lowercased().hasPrefix("for example") {
            let example = hint.split(separator: " ", maxSplits: hint.lowercased().hasPrefix("for example") ? 2 : 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if !example.isEmpty { return .string(example) }
        }
        for (part, words) in [("email", "alex@example.com"), ("note", "Swapped with Sam"), ("full name", "Alex Smith"), ("first name", "Alex"), ("preferred name", "Alex"), ("phone", "07700 900123"), ("address", "12 High Street"), ("location", "12 High Street"),
                              ("job name", "Example shop"), ("title", "Team lunch"), ("name", "Night shift")] where name.contains(part) { return .string(words) }
        return .string("Example")
    }
}

extension SiteDocument {
    /// The forms people meet: those with a layout, and those that a page opens as one. An action that a button runs asks for nothing.
    var forms: [String] {
        var opened: Set<String> = []
        func look(_ value: CmsJSON) {
            switch value {
            case .object(let object):
                for (key, value) in object { if let slug = value.stringValue { if ["form", "itemForm", "mutationSlug"].contains(key) { opened.insert(slug) } } else { look(value) } }
            case .array(let list): list.forEach(look)
            default: break
            }
        }
        (json["pages"]?.arrayValue ?? []).forEach(look)
        return (json["mutations"]?.arrayValue ?? []).compactMap(\.objectValue).compactMap { kept in
            guard let slug = kept.string("slug"), let action = kept.object("action") else { return nil }
            let form = action.object("form"), isLaidOut = form?["sections"]?.arrayValue?.isEmpty == false || form?["steps"]?.arrayValue?.isEmpty == false
            let asks = (action["inputs"]?.arrayValue ?? []).compactMap(\.objectValue).contains { $0.bool("hidden") != true && (isLaidOut || $0.string("label")?.isEmpty == false) }
            return asks && (isLaidOut || opened.contains(slug)) ? slug : nil
        }
    }
}

// MARK: - What it stands on

/// A picture of a form, asked what a box on it stands on. In the picture's own pixels, four bytes to each.
struct SiteBoxGround {
    let pixels: UnsafeBufferPointer<UInt8>
    let width: Int, height: Int
    /// Pixels to a point.
    let scale: CGFloat

    private typealias Colour = (r: Int, g: Int, b: Int)

    private func at(_ x: Int, _ y: Int) -> Colour {
        let place = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return (Int(pixels[place]), Int(pixels[place + 1]), Int(pixels[place + 2]))
    }

    private func far(_ a: Colour, _ b: Colour) -> Int { abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) }

    /// The colour there is most of. A gradient's or a shadow's next shade is the same one.
    private func most(_ points: some Sequence<(Int, Int)>) -> Colour {
        var count: [Int: (many: Int, colour: Colour)] = [:]
        for (x, y) in points { let colour = at(x, y); count[colour.r / 4 << 16 | colour.g / 4 << 8 | colour.b / 4, default: (0, colour)].many += 1 }
        return count.values.max { $0.many < $1.many }?.colour ?? (0, 0, 0)
    }

    private func grid(_ rect: CGRect, step: Int) -> [(Int, Int)] {
        let x = stride(from: Int(rect.minX * scale), to: Int(rect.maxX * scale), by: step), y = stride(from: Int(rect.minY * scale), to: Int(rect.maxY * scale), by: step)
        return y.flatMap { y in x.map { ($0, y) } }
    }

    /// The card a box is on: what is just at its sides.
    private func card(round place: CGRect) -> Colour {
        most(grid(CGRect(x: place.minX - 7, y: place.minY, width: 5, height: place.height), step: 2) + grid(CGRect(x: place.maxX + 2, y: place.minY, width: 5, height: place.height), step: 2))
    }

    /// A box with as much of its card round it as there is, up to so much: not the edge of the card, nor what lies beyond.
    func room(round place: CGRect, most margin: CGSize) -> CGRect {
        let card = card(round: place)
        var x = (Int(place.minX * scale), Int(place.maxX * scale)), y = (Int(place.minY * scale), Int(place.maxY * scale))
        func isCard(_ points: some Sequence<(Int, Int)>) -> Bool { points.allSatisfy { point in (0..<width).contains(point.0) && (0..<height).contains(point.1) && far(at(point.0, point.1), card) < 15 } }
        func down(_ at: Int) -> Bool { isCard(stride(from: y.0, through: y.1, by: 4).map { (at, $0) }) }
        func across(_ at: Int) -> Bool { isCard(stride(from: x.0, through: x.1, by: 4).map { ($0, at) }) }
        for _ in 0..<Int(margin.width * scale) where down(x.0 - 1) { x.0 -= 1 }
        for _ in 0..<Int(margin.width * scale) where down(x.1 + 1) { x.1 += 1 }
        for _ in 0..<Int(margin.height * scale) where across(y.0 - 1) { y.0 -= 1 }
        for _ in 0..<Int(margin.height * scale) where across(y.1 + 1) { y.1 += 1 }
        return CGRect(x: CGFloat(x.0) / scale, y: CGFloat(y.0) / scale, width: CGFloat(x.1 - x.0) / scale, height: CGFloat(y.1 - y.0) / scale)
    }

    /// `field` is what is typed in, and `place` the whole box with its name.
    func frame(of field: CGRect, in place: CGRect) -> SiteBoxLook.Frame {
        let card = card(round: place)
        let inside = most(grid(field.insetBy(dx: 1, dy: 1), step: 3))
        if far(inside, card) > 14 { return .filled(String(format: "#%02X%02X%02X", inside.r, inside.g, inside.b)) }
        // Its own line, under what is typed and within the box. One beyond it parts it from the next thing in a list.
        let across = Array(stride(from: Int((field.minX + 4) * scale), to: Int((field.maxX - 4) * scale), by: 5))
        guard across.count > 3 else { return .bare }
        for y in Int(field.maxY * scale)..<max(Int(field.maxY * scale), Int((place.maxY + 0.5) * scale)) {
            let colour = at(across[across.count / 2], y)
            if far(colour, card) > 14, across.filter({ far(at($0, y), colour) < 12 }).count > across.count * 9 / 10 { return .line }
        }
        return .bare
    }
}
