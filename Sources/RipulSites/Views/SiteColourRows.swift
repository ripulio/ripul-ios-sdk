#if os(iOS)
import SwiftUI
import RipulCmsUI

/// The name a colour went by before it was written out, and the words it was on: a place can be another thing's by then.
struct SiteUnlinked {
    let name: String, words: String?
}

extension SiteSettingsRows {
    private static let toTheme = "!theme", toFixed = "!fixed", toFormer = "!former", toNew = "!new"

    /// A colour. One that follows the theme says which name it goes by, and has no picker beside it: a colour picked there took
    /// the name's place, and nothing said that the theme no longer reached it. To be written out here is asked for by name, and
    /// from then on it is said, with the way back.
    mutating func addColour(_ field: SiteBlockCatalogue.Field, _ line: SiteLine, value: CmsJSON?, isSet: Bool, help: String) {
        let context = context, workspace = context.workspace, path = line.path, now = value?.stringValue, link = SiteColourLink(now)
        // A piece of a design takes a colour by its part in the theme, and one that a row gives.
        let isPiece = SitePiece.path(holding: path) != nil, named = isPiece ? workspace.roles : workspace.colours
        // A swipe's is kept by its role alone ("warning").
        let colour = named.first { $0.name == now }?.colour ?? now.flatMap(workspace.colour(ofRole:))?.colour ?? now.flatMap { workspace.active?.places.runtime?.color($0) } ?? CmsCss.color(now)
        let css = colour.map(CmsHex.of) ?? "", former = link == .fixed ? workspace.former(path, in: context) : nil, formerTitle = former.flatMap { SiteColourLink($0).title }

        func option(_ id: String, _ label: String, _ sf: String = "", _ more: [String: CmsJSON] = [:]) -> [String: CmsJSON] {
            ["id": .string(id), "label": .string(label), "sf": .string(sf), "isChosen": Self.yes(false), "divider": Self.yes(false), "behind": .array([])].merging(more) { $1 }
        }
        // The site's own names say what a thing is, so they come first; then those every site has.
        let own = named.filter { !Self.isEverySites($0.name) }, every = named.filter { Self.isEverySites($0.name) }
        // A new one follows the name this has now, or the theme's colour for text where it has none.
        let isText = isPiece && context.value(Array(path.dropLast()))?.objectValue?.string("kind") == "text" && field.key == "color"
        let follows: String? = switch link { case .theme(let name, nil): name; case .unset where isText: "text"; default: nil }
        let new = follows == nil ? [] : [option(Self.toNew, "New Name…", "plus")]
        let names = new + [option("", "Default", "", ["isChosen": Self.yes(now == nil), "divider": Self.yes(!new.isEmpty)])] + (own + every).map { one in
            option(one.name, one.label, "", ["colour": .string(CmsHex.of(one.colour)), "isChosen": Self.yes(one.name == now), "divider": Self.yes(one.name == own.first?.name || one.name == every.first?.name)])
        }
        let behind: [String: CmsJSON] = ["behind": .array(names.map(CmsJSON.object))]
        var options: [[String: CmsJSON]] = []
        if case .theme(let name, _) = link { options.append(option(Self.toTheme, "Change “\(SiteThemeWords.title(name))” Everywhere…", "paintpalette")) }
        if let formerTitle { options.append(option(Self.toFormer, "Follow “\(formerTitle)” Again", "tag")) }
        options.append(option("names", link.title == nil ? "Use a Name From the Theme" : "Use Another Name", "tag", behind))
        if link != .fixed { options.append(option(Self.toFixed, "Fixed Colour, Just Here…", "pin", ["divider": Self.yes(true)])) }

        // With none set, a text is in the theme's colour for text.
        let usual = isText ? SiteThemeWords.title("text") : "Default"
        let shown = link.title ?? now.map { $0.contains("{") ? SiteTemplate($0).plain { SiteValue.label($0, among: []) } : $0 } ?? usual
        func set(_ value: String?, _ name: String) { context.colour(path, to: value.map(CmsJSON.string), name: name) }
        put(line.id, "themeColour", field.label, depth: line.depth, [
            "testId": .string("Sites.field.\(field.key)"), "help": .string(help), "hasUsual": Self.yes(isSet), "shown": .string(shown), "ink": .string(isSet ? "text" : "mutedText"), "colour": .string(css),
            "isNamed": Self.yes(link.title != nil), "isFixed": Self.yes(link == .fixed), "swatch": .string(link == .fixed ? "" : css), "options": .array(options.map(CmsJSON.object)),
            "says": .string(link.title != nil ? "\(shown), follows the theme" : link == .fixed ? "\(shown), fixed here" : shown),
            // One of a list of places may well have a colour of its own. A design's, or one that had a name, should be known.
            "note": .string(link != .fixed || former == nil && !isPiece ? "" : "No longer follows the theme"),
            "former": .string(formerTitle.map { "Follow “\($0)” Again" } ?? ""),
        ]) { what, to in
            switch (what, to) {
            // What it went by is what stands by itself there.
            case ("reset", _): set(former, "Reset \(field.label)")
            case ("set", Self.toTheme): if case .theme(let name, _) = link { workspace.changeInTheme(name) }
            case ("set", Self.toFormer), ("former", _): if let former, let formerTitle { set(former, "Follow \(formerTitle)") }
            case ("set", Self.toFixed):
                if let now, link.title != nil { workspace.unlink(context.everywhere([path]), from: now, in: context) }
                set(css.isEmpty ? "#808080" : css, "Fix \(field.label)")
            // The menu it is in was pressed, and nothing in that.
            case ("set", "names"): break
            case ("set", Self.toNew): if let follows { context.nameAnew(path, following: follows) }
            case ("set", _): set(to.isEmpty ? nil : to, "Change \(field.label)")
            default: break
            }
        }
    }

    private static func isEverySites(_ name: String) -> Bool {
        if case .theme(let name, _) = SiteColourLink(name) { return CmsPaletteRole.allCases.contains { $0.rawValue == name } }
        return true
    }

    /// What a text goes by: the site's own name for it, or the one it went by until its colour was written out.
    func themeName(ofPieceAt home: [SiteKey]) -> String? {
        guard let node = context.value(home)?.objectValue else { return nil }
        if let name = SitePiece.themeName(of: node) { return name }
        guard SiteColourLink(node.string("color")) == .fixed, let former = context.workspace.former(home + ["color"], in: context) else { return nil }
        return SitePiece.themeName(of: ["color": .string(former)])
    }

    /// Colours that people choose among, such as a job's, are the site's own words and no part of its look.
    static func isChosenFrom(_ path: [SiteKey]) -> Bool { path.contains("choices") }

    /// How big a text is, as a number. It went by "Heading · 17", which reads as a name the theme would have (Peter, 30 December
    /// 2026: "is that a theme link ?"). A heading is as big as plain text, and is semibold by itself.
    static func sizes(_ options: [SiteBlockCatalogue.Field.Option]) -> [(value: String, label: String)]? {
        let sizes = options.compactMap { option in option.label.split(separator: "·").last.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.map { (option.value, $0) } }
        guard sizes.count == options.count, options.contains(where: { $0.value == "headline" }) else { return nil }
        return sizes.map { value, size in (value, value == "headline" ? "\(size), semibold" : "\(size)") }
    }
}

extension SiteFieldContext {
    /// How the theme has a text look that says nothing of that itself: one of a card with no layout, or a page's title.
    func themed(_ phrase: SitePhrase) -> String? {
        guard case .key(let key)? = phrase.path.last, let theme = workspace.active?.places.runtime?.themeConfig else { return nil }
        func said(_ size: Double?, _ weight: Double?, _ colour: String?, _ style: String) -> String {
            let weights: [Double: String] = [100: "thin", 200: "extra light", 300: "light", 400: "regular", 500: "medium", 600: "semibold", 700: "bold", 800: "extra bold", 900: "black"]
            let parts = [size.map { "size \(Int($0))" }, weight.flatMap { weights[$0] }, SiteColourLink(colour).title.map { "in \($0)" }].compactMap(\.self).joined(separator: ", ")
            return "The theme decides how it looks: \(parts), from “\(SiteFieldShape.words(style))”"
        }
        switch block.string("type") {
        case "cards":
            let card = Array(phrase.path.dropLast())
            guard ["eyebrow", "title", "body", "value"].contains(key), !phrase.path.contains("layout"), let own = value(card)?.objectValue, own["layout"] == nil else { return nil }
            let style = CmsCardStyles.resolve(config: theme, name: CmsCardStyles.name(config: theme, block: props.string("cardStyle")))
            guard let look = style.json.object(key) else { return nil }
            // A tone has inks of its own.
            return said(look.double("size"), look.double("weight"), own["tone"] == nil ? look.string("color") : nil, style.name)
        case "masthead" where key == "title" && phrase.path.count == 2:
            let style = CmsMasthead.style(theme, named: props.string("style"))
            return said(style.titleSize, style.titleWeight, style.text.rawValue, style.name)
        default: return nil
        }
    }
}

extension SiteWorkspace {
    /// The theme editor, on one of its names.
    func changeInTheme(_ item: String) {
        use("theme")
        guard let studio = (tool as? SiteThemeTool)?.studio else { return }
        studio.take(.item(item))
        showsPanel = true
    }

    /// Keep what these go by now, to go back to.
    func unlink(_ paths: [[SiteKey]], from name: String, in context: SiteFieldContext) {
        for path in paths { unlinked[context.ref, default: [:]][path] = SiteUnlinked(name: name, words: Self.words(at: path, in: context.block)) }
    }

    /// What a colour that is written out went by: as it was left here, or as the site had it when the draft was made.
    func former(_ path: [SiteKey], in context: SiteFieldContext) -> String? {
        let words = Self.words(at: path, in: context.block)
        if let kept = unlinked[context.ref]?[path], kept.words == words { return kept.name }
        guard let draft = editor.draft?.id else { return nil }
        guard before?.draft == draft else { readBefore(draft); return nil }
        guard let was = before?.site.block(context.ref), Self.words(at: path, in: was) == words, let name = CmsJSON.object(was)[path]?.stringValue, SiteColourLink(name).title != nil else { return nil }
        return name
    }

    private func readBefore(_ draft: String) {
        guard readsBefore != draft else { return }
        readsBefore = draft
        Task { if let site = try? await editor.beforeDraft(), editor.draft?.id == draft { before = (draft, site) } }
    }

    private static func words(at path: [SiteKey], in block: [String: CmsJSON]) -> String? { CmsJSON.object(block)[Array(path.dropLast())]?.objectValue.flatMap(SiteThemeCut.words(of:)) }
}
#endif
