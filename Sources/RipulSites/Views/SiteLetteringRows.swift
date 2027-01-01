#if os(iOS)
import SwiftUI
import RipulCmsCore
import RipulCmsUI

/// How large and how heavy a text is, where the name it goes by says that in the theme.
///
/// Peter, 30 December 2026: "certain aspects of the site have drifted from being theme controlled". A size changed beside a name
/// was one more text with a look of its own, and nothing said so. So the two lines have the name's tag on them, as its colour has,
/// and a text is given its own only by asking for that.
extension SiteSettingsRows {
    private static let toTheme = "!theme", toOwn = "!own", toFollow = "!follow", toNew = "!new"

    /// Draws the line, where a name in the theme says it. False where none does, and it is a setting like any other.
    mutating func addLettering(_ field: SiteBlockCatalogue.Field, _ line: SiteLine, isSet: Bool, help: String) -> Bool {
        let context = context, path = line.path, home = Array(path.dropLast())
        guard case .choice(let options, _) = field.kind, let link = context.lettering(ofPieceAt: home) else { return false }
        func option(_ id: String, _ label: String, _ sf: String = "", _ more: [String: CmsJSON] = [:]) -> CmsJSON {
            .object(["id": .string(id), "label": .string(label), "sf": .string(sf), "isChosen": Self.yes(false), "divider": Self.yes(false), "behind": .array([])].merging(more) { $1 })
        }
        func put(_ shown: String, given: String = "", says: String, _ options: [CmsJSON], isNamed: Bool, note: String = "", former: String = "", _ use: @escaping (String, String) -> Void) {
            self.put(line.id, "themeColour", field.label, depth: line.depth, [
                "testId": .string("Sites.field.\(field.key)"), "help": .string(help), "hasUsual": Self.yes(!isNamed && isSet), "shown": .string(shown), "given": .string(given), "ink": .string("text"), "colour": .string(""), "swatch": .string(""),
                "isNamed": Self.yes(isNamed), "isFixed": Self.yes(false), "options": .array(options), "says": .string(says), "note": .string(note), "former": .string(former),
            ], act: use)
        }
        let isSize = field.key == "style", sizes = Self.sizes(options) ?? []
        if !link.isOwn {
            // The name, as the colour has it, and what the name gives beside it. With the value alone it wasn't seen to be the
            // theme's (Peter, 30 December 2026: "they don't use token names. It's still 17 and semibold").
            guard let given = isSize ? link.has.size.map({ SiteThemeWords.lettering(CmsLettering(size: $0)) }) : link.has.weight.map({ weight in options.first { $0.value == weight }?.label ?? weight }) else { return false }
            // Another name can be taken from here as well as from the colour (Peter, 30 December 2026, in this menu: "how would I
            // link that card to a different token name"). Each says what it gives, and it gives all three.
            let first = context.workspace.roles.first { context.workspace.lettering(ofColour: $0.name) != nil }?.name
            let names = context.workspace.roles.compactMap { one in context.workspace.lettering(ofColour: one.name).map { (one, $0) } }.map { one, has in
                option(one.name, "\(one.label) · \(SiteThemeWords.lettering(has))", "", ["colour": .string(CmsHex.of(one.colour)), "isChosen": Self.yes(SiteColourLink(one.name) == .theme(link.name)), "divider": Self.yes(one.name == first)])
            }
            let new = option(Self.toNew, "New Name…", "plus")
            put(link.title, given: given, says: "\(link.title), \(given), follows the theme", [
                option(Self.toTheme, "Change “\(link.title)” Everywhere…", "textformat.size"),
                option("names", "Use Another Name", "tag", ["behind": .array([new] + names)]),
                option(Self.toOwn, "Its Own Size and Weight, Just Here…", "pin", ["divider": Self.yes(true)]),
            ], isNamed: true) { what, to in
                guard what == "set" else { return }
                switch to {
                case Self.toTheme: context.workspace.changeInTheme(link.name)
                case Self.toNew: context.nameAnew(home + [link.key], following: link.name)
                case Self.toOwn: context.letter(home, itself: true, as: link.has, name: "Give It Its Own Size")
                // The menu they are in was pressed, and nothing in that.
                case "names": break
                default: link.key == "color" ? context.colour(home + ["color"], to: .string(to), name: "Use “\(SiteColourLink(to).title ?? to)”")
                    : context.set(home + [link.key], to: .string(to), name: "Use “\(SiteColourLink(to).title ?? to)”")
                }
            }
            return true
        }
        // Its own: the sizes as they always were, with the way back. The line under them has the weight as any text has it.
        guard isSize else { return false }
        let now = context.value(path)?.stringValue ?? "", shown = sizes.first { $0.value == (now.isEmpty || now == "headline" ? "body" : now) }?.label ?? now, back = "Follow “\(link.title)” Again"
        put(shown, says: "\(shown), its own", [option(Self.toFollow, back, "tag")] + sizes.enumerated().map { index, one in
            option(one.value, one.label, "", ["isChosen": Self.yes(one.value == (now.isEmpty ? "body" : now)), "divider": Self.yes(index == 0)])
        }, isNamed: false, note: "Size and weight no longer follow the theme", former: back) { what, to in
            switch (what, to) {
            case ("former", _), ("set", Self.toFollow): context.letter(home, itself: false, as: link.has, name: "Follow \(link.title)")
            case ("reset", _): context.set(path, to: nil, name: "Reset \(field.label)")
            case ("set", _): context.set(path, to: .string(to), name: "Change \(field.label)")
            default: break
            }
        }
        return true
    }
}

extension SiteFieldContext {
    /// The name a text goes by, what the theme says with it of its size and weight, and whether the text has its own all the same.
    /// `key`: where the text has the name, which is its colour, or another it is only as large and heavy as.
    struct Lettering { let name: String, title: String, has: CmsLettering, isOwn: Bool, key: SiteKey }

    /// Nil where no name says anything of it, and the text is as large and heavy as is set here.
    func lettering(ofPieceAt home: [SiteKey]) -> Lettering? {
        guard let node = value(home)?.objectValue, node.string("kind") == "text" else { return nil }
        let isOwn = node.string("lettering") == "own", other = isOwn ? nil : node.string("lettering")
        guard let word = other ?? node.string("color"), let has = workspace.lettering(ofColour: word),
              case .theme(let name, _) = SiteColourLink(word), let title = SiteColourLink(word).title else { return nil }
        return Lettering(name: name, title: title, has: has, isOwn: isOwn, key: other == nil ? "color" : "lettering")
    }

    /// Give a text a size and weight of its own, which are those it has now, or have it follow its name again. Either way what is
    /// written on it is what the name says today, for an app that doesn't read that in the theme.
    func letter(_ home: [SiteKey], itself: Bool, as has: CmsLettering, name: String) {
        let homes = everywhere([home + ["color"]]).map { Array($0.dropLast()) }, ref = ref
        workspace.editor.change(name) { site in
            homes.reduce(false) { did, home in
                let changed = site.set(ref, home + ["lettering"], to: itself ? .string("own") : nil)
                return site.letter(ref, home, as: has) || changed || did
            }
        }
    }

    /// Ask for a name nobody has, and have this go by it. It follows the name this has now, so nothing looks different until the
    /// new one is changed (Peter, 30 December 2026: "Add it").
    func nameAnew(_ path: [SiteKey], following item: String) {
        let paths = everywhere([path]), ref = ref, workspace = workspace
        workspace.naming = SiteNaming(follows: SiteThemeWords.title(item)) { [weak workspace] typed in
            guard let workspace else { return nil }
            guard let name = SiteDocument.ownName(from: typed) else { return "“\(typed)” can’t be a name in the theme. Start with a letter." }
            guard workspace.editor.document.canName(name) else { return "The theme already has “\(SiteThemeWords.title(name))”. You can choose it in Use Another Name." }
            workspace.editor.change("Name It “\(SiteThemeWords.title(name))”") { site in
                site.addOwn(name, following: item)
                return paths.reduce(false) { site.set(ref, $1, to: .string("color.\(name)")) || $0 }
            }
            return nil
        }
    }

    /// Give a text another colour. Where its size and weight came with the old one's name and don't with this, it keeps them.
    func colour(_ path: [SiteKey], to value: CmsJSON?, name: String) {
        let home = Array(path.dropLast())
        guard path.last == "color", let had = lettering(ofPieceAt: home), !had.isOwn, had.key == "color", value?.stringValue.flatMap(workspace.lettering(ofColour:)) == nil else { return set(path, to: value, name: name) }
        let homes = everywhere([path]).map { Array($0.dropLast()) }, ref = ref
        workspace.editor.change(name) { site in
            homes.reduce(false) { did, home in
                let changed = site.set(ref, home + ["color"], to: value)
                return site.letter(ref, home, as: had.has) || changed || did
            }
        }
    }
}

private extension SiteDocument {
    /// Write on a text how large and heavy it is: the nearest of the sizes a text can be given.
    mutating func letter(_ ref: SiteBlockRef, _ home: [SiteKey], as has: CmsLettering) -> Bool {
        var did = false
        if let size = has.size { did = set(ref, home + ["style"], to: .string(CmsLettering.style(near: size))) }
        if let weight = has.weight { did = set(ref, home + ["weight"], to: .string(weight)) || did }
        return did
    }
}

extension SiteWorkspace {
    /// What the theme says of the size and weight of words in a colour, by the name a text has for it.
    func lettering(ofColour colour: String) -> CmsLettering? { active?.places.runtime?.theme.ownLettering[colour] }
}
#endif
