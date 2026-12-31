#if os(iOS)
import SwiftUI
import UIKit
import RipulCmsUI

/// What Ripul's pages of an open site are given to draw, and what their buttons do: the strip under its phones and what
/// stands over each of them (`site_open`), a Mac's bar over its desk (`site_open_mac`), and the bar over an app whose site is
/// edited in it (`site_app_bar`).
@MainActor
enum SiteOpenRows {
    private typealias Row = [String: CmsJSON]
    private static func yes(_ isSo: Bool) -> CmsJSON { SiteSettingsRows.yes(isSo) }
    /// No tool in hand: the phones work as the app does.
    private static let play = "play"

    /// A line of a menu.
    private static func line(_ id: String, _ label: String, _ symbol: String, isIn: Bool = false, isOff: Bool = false, isGrave: Bool = false, startsGroup: Bool = false, behind: [Row] = []) -> Row {
        ["id": .string(id), "label": .string(label), "sf": .string(symbol), "isIn": yes(isIn), "isOff": yes(isOff), "isGrave": yes(isGrave), "divider": yes(startsGroup), "behind": .array(behind.map(CmsJSON.object))]
    }

    private static func way(_ id: String, _ word: String, _ symbol: String = "", _ material: String = "") -> CmsJSON {
        .object(["value": .string(id), "label": .string(word)].merging(symbol.isEmpty ? [:] : ["sf": .string(symbol), "material": .string(material)]) { $1 })
    }

    /// What any of them says of the site.
    private static func shared(_ workspace: SiteWorkspace) -> Row {
        let editor = workspace.editor
        return [
            "way": .string(workspace.tool?.id ?? play),
            // Another site's pages are looked at, and not changed here.
            "canChange": yes(workspace.borrowsFrom == nil), "hasTool": yes(workspace.tool != nil), "canAdd": yes(workspace.tool is SiteBlocksTool),
            "canUndo": yes(editor.canUndo), "canRedo": yes(editor.canRedo), "canPublish": yes(editor.draft != nil || editor.canUndo),
        ].merging(SiteThemeRows.names((workspace.tool as? SiteThemeTool)?.studio)) { $1 }
    }

    #if targetEnvironment(macCatalyst)
    // MARK: - A Mac's bar

    static let mac = "host:site_open_mac"

    static func mac(of workspace: SiteWorkspace, called name: String, zoom: CGFloat, showsPages: Bool = true, showsSettings: Bool = true) -> [String: CmsJSON] {
        let editor = workspace.editor, showing = workspace.showing
        var state = (words: editor.draft == nil ? "Live" : "Draft saved", ink: "mutedText")
        switch editor.saveState {
        case .waiting, .saving: state.words = "Saving…"
        case .failed: state = ("Not saved", "error")
        case .saved: break
        }
        // The website somebody is signed in at, for as long as they are.
        if let door = showing.door { state.words += " · Signed in at \(door.name)" }
        var phones = [line("tidy", "Arrange in Grid", "square.grid.2x2")]
        if let page = workspace.page(workspace.active?.pageId) {
            phones = [line("another", "Another Phone With \(page.title)", "plus.rectangle.on.rectangle"), line("everySize", "\(page.title) on Every Size", "rectangle.split.3x1")] + phones
        }
        if workspace.phones.count > 1 {
            phones.append(line("together", workspace.isTogether ? "Unlink Phones" : "Link Phones Together", "link", isIn: workspace.isTogether, startsGroup: true))
            phones.append(line("one", "Keep Only This Phone", "iphone"))
        }
        return shared(workspace).merging([
            "name": .string(name), "state": .string(state.words), "stateInk": .string(state.ink), "zoom": .string("\(Int((zoom * 100).rounded()))%"),
            "isSeveral": yes(workspace.phones.count > 1),
            "togetherInk": .string(workspace.isTogether ? "primary" : "text"),
            "togetherWord": .string(workspace.isTogether ? "Linked" : "Link"),
            "togetherLabel": .string(workspace.isTogether ? "Unlink phones (currently driving all phones together)" : "Link phones so clicking and scrolling one drives them all"),
            "pagesInk": .string(showsPages ? "primary" : "text"),
            "settingsInk": .string(showsSettings ? "primary" : "text"),
            "ways": .array(workspace.tools.map { way($0.id, $0.word) } + [way(play, "Use")]),
            "undoLabel": .string(editor.undoName.map { "Undo \($0)" } ?? "Undo"), "redoLabel": .string(editor.redoName.map { "Redo \($0)" } ?? "Redo"),
            "phones": .array(phones.map(CmsJSON.object)),
            "more": .array(([line("versions", "Versions and Drafts", "clock.arrow.circlepath"), line("boxes", "Text Boxes", "character.textbox"), line("refresh", "Check for Changes", "arrow.clockwise")] + people(showing)).map(CmsJSON.object)),
        ]) { $1 }
    }

    /// Each website of the site's own: a way in, or who is in and the way out.
    private static func people(_ showing: SiteShowing) -> [Row] {
        let isOff = showing.isChanging
        return showing.doors.flatMap { door -> [Row] in
            // Run out while the site is open, it is still shown until it is next asked for.
            guard showing.held.contains(door.id) || showing.door == door else {
                return [line("in:" + door.id, "Sign In at \(door.name)…", "person.badge.key", isOff: isOff, startsGroup: true)]
                    + (door.form.fields.isEmpty ? [line("private:" + door.id, "Sign In in Private…", "eye.slash", isOff: isOff)] : [])
            }
            return [line("at:" + door.id, "Signed in at \(door.name)", "person.crop.circle.badge.checkmark", isOff: true, startsGroup: true)]
                + (showing.door == door ? [] : [line("as:" + door.id, "Show the Site as Them", "person", isOff: isOff)])
                + [line("out:" + door.id, "Sign Out", "rectangle.portrait.and.arrow.right", isOff: isOff, isGrave: true)]
        }
    }
    #else
    // MARK: - The bar over an app

    static let appBar = "host:site_app_bar"

    static func appBar(of workspace: SiteWorkspace) -> [String: CmsJSON] {
        let editor = workspace.editor, canPublish = editor.draft != nil || editor.canUndo
        let more = workspace.tools.map { line("tool:" + $0.id, $0.word, $0.symbol, isIn: workspace.tool?.id == $0.id) } + [
            line("redo", "Redo", "arrow.uturn.forward", isOff: !editor.canRedo, startsGroup: true), line("pages", "Pages", "doc.on.doc"), line("newPage", "New Page", "doc.badge.plus"),
            line("versions", "Versions", "clock.arrow.circlepath"), line("boxes", "Text Boxes", "character.textbox"), line("refresh", "Check for Changes", "arrow.clockwise"),
        ]
        return shared(workspace).merging(["isEditing": yes(workspace.tool != nil), "publishInk": .string(canPublish ? "accent" : "mutedText"), "more": .array(more.map(CmsJSON.object))]) { $1 }
    }

    // MARK: - The strip under the phones

    static let strip = "host:site_open"

    static func strip(of workspace: SiteWorkspace) -> [String: CmsJSON] {
        let isWide = workspace.isWide, isTogether = workspace.isTogether
        return shared(workspace).merging([
            "ways": .array([way(play, "Play", "play.fill", "play_arrow")] + workspace.tools.map { way($0.id, $0.word, $0.symbol, $0 is SiteBlocksTool ? "widgets" : "palette") }),
            "isFilled": yes(workspace.isFilled), "isSeveral": yes(isWide && workspace.phones.count > 1),
            "togetherLabel": .string(isTogether ? "Move by Themselves" : "Move Together"), "togetherInk": .string(isTogether ? "accent" : "text"), "togetherSays": .string(isTogether ? "On" : ""),
            "wideLabel": .string(isWide ? "One Phone" : "Side by Side"), "wideSf": .string(isWide ? "iphone" : "rectangle.split.3x1"), "wideMaterial": .string(isWide ? "smartphone" : "view_column"),
        ]) { $1 }
    }

    // MARK: - Over a phone

    /// The buttons over one phone. Side by side there is less room, and the model goes by its number.
    static func head(of phone: SitePhone, in workspace: SiteWorkspace, isShort: Bool, canFloat: Bool) -> [String: CmsJSON] {
        [
            "phone": .string(phone.id.uuidString), "page": .string(workspace.page(phone.pageId)?.title ?? "Page"),
            "model": .string(isShort ? phone.setup.label : phone.setup.name), "modelName": .string(phone.setup.name),
            "isShort": yes(isShort), "isFloating": yes(phone.isFloating), "canFloat": yes(canFloat && !phone.isFloating),
            "pages": .array(pages(for: phone, in: workspace).map(CmsJSON.object)),
            "models": .array(models(for: phone, in: workspace, canFloat: isShort && canFloat && !phone.isFloating).map(CmsJSON.object)),
        ]
    }

    private static func pages(for phone: SitePhone, in workspace: SiteWorkspace) -> [Row] {
        workspace.pages.map { line($0.id, $0.title, $0.symbol ?? "doc", isIn: $0.id == phone.pageId) }
            + [line(newPage, "New Page…", "plus", startsGroup: true), line(allPages, "All Pages…", "doc.on.doc")]
    }

    private static let newPage = "new", allPages = "all"

    // MARK: - Its model, and light or dark

    private static func models(for phone: SitePhone, in workspace: SiteWorkspace, canFloat: Bool) -> [Row] {
        let theme = phone.places.runtime?.themeConfig
        var all = choices(chosen: phone.setup.custom == nil ? phone.setup.phone : nil) + [line("turn", "Turn", "rotate.right", startsGroup: true)]
        if let theme, !theme.letsPeopleChooseMode, let forced = theme.forcedColorScheme {
            // Whatever is chosen here, the site would not follow it.
            all.append(line("held", forced == .dark ? "Always Dark, by the Site's Theme" : "Always Light, by the Site's Theme", forced == .dark ? "moon" : "sun.max", isOff: true, startsGroup: true))
        } else {
            let inUse = phone.look ?? theme?.mode.flatMap(CmsColorMode.init(rawValue:)) ?? .system
            let asThis = UIDevice.current.userInterfaceIdiom == .pad ? "Same as This iPad" : "Same as This iPhone"
            all += [(CmsColorMode.system, asThis, "circle.lefthalf.filled"), (.light, "Light", "sun.max"), (.dark, "Dark", "moon")].map { mode, name, symbol in
                line(look + mode.rawValue, name, symbol, isIn: inUse == mode, startsGroup: mode == .system)
            }
        }
        if canFloat { all.append(line("float", "Float Over the App", "pip.enter")) }
        if workspace.phones.count > 1 { all.append(line("remove", "Remove This Phone", "xmark")) }
        return all
    }

    /// Every model, in families: each behind its own name, unless there is one of it.
    private static func choices(chosen: RipulPhone?) -> [Row] {
        func item(_ model: RipulPhone) -> Row {
            // Too long for a line, it is broken before its size and not inside it.
            line(Self.model + model.id, "\(model.name), \(Int(model.width))\u{A0}×\u{A0}\(Int(model.height))", model.symbol, isIn: model == chosen)
        }
        return RipulPhone.families.map { family in
            if family.phones.count == 1, let only = family.phones.first { return item(only) }
            return line(family.name, family.name, family.symbol, isIn: family.phones.contains { $0 == chosen }, behind: family.phones.map(item))
        }
    }

    private static let model = "model:", look = "look:"
    #endif

    // MARK: - What a press does

    static func act(_ name: String, _ said: [String: CmsJSON], on workspace: SiteWorkspace) {
        func word(_ key: String) -> String { said.string(key) ?? "" }
        switch name {
        case "open.way": workspace.use(word("to") == play ? nil : word("to"))
        case "open.undo", "bar.undo": workspace.editor.undo()
        case "open.redo": workspace.editor.redo()
        case "open.add", "bar.add": workspace.adds = SiteAddition(place: nil, index: nil)
        case "open.names", "bar.names": (workspace.tool as? SiteThemeTool)?.studio?.showsNames.toggle()
        case "open.list": workspace.lists = .tool
        case "open.pages": workspace.lists = .pages
        case "open.together": withAnimation(.snappy) { workspace.isTogether.toggle() }
        #if !targetEnvironment(macCatalyst)
        case "open.wide": withAnimation(.snappy) { workspace.isWide.toggle() }
        default: if let phone = workspace.phones.first(where: { $0.id.uuidString == word("phone") }) { act(name, word("id"), on: phone, in: workspace) }
        #else
        default: break
        #endif
        }
    }

    #if !targetEnvironment(macCatalyst)
    private static func act(_ name: String, _ id: String, on phone: SitePhone, in workspace: SiteWorkspace) {
        switch name {
        case "phone.page" where id == newPage: workspace.isNamingPage = true
        case "phone.page" where id == allPages: workspace.lists = .pages
        case "phone.page": if let page = workspace.page(id) { phone.controller.open(pageSlug: page.slug); workspace.activeID = phone.id }
        case "phone.model" where id.hasPrefix(model): if let model = RipulPhone.all.first(where: { model + $0.id == id }) { phone.setup = RipulPhoneSetup(phone: model, isTurned: phone.setup.isTurned) }
        case "phone.model" where id.hasPrefix(look): phone.look = CmsColorMode(rawValue: String(id.dropFirst(look.count)))
        case "phone.model" where id == "turn": phone.setup = phone.setup.turned()
        case "phone.model" where id == "remove": withAnimation(.snappy) { workspace.close(phone) }
        case "phone.fill": withAnimation(.snappy) { workspace.activeID = phone.id; workspace.isFilled = true }
        case "phone.float", "phone.model": withAnimation(.snappy) { SitePhoneFloat.shared.float(phone, of: workspace) }
        default: break
        }
    }
    #endif
}

extension SiteShowing {
    /// One of the lines a Mac's menu has for the site's websites.
    func act(_ line: String) {
        guard let cut = line.firstIndex(of: ":"), let door = doors.first(where: { $0.id == line[line.index(after: cut)...] }) else { return }
        switch line[..<cut] {
        case "in": wanted.send((door, false))
        case "private": wanted.send((door, true))
        case "as": Task { await look(through: door) }
        case "out": Task { await signOut(of: door) }
        default: break
        }
    }
}

#if !targetEnvironment(macCatalyst)
/// What the page has over a phone. It is drawn again when something it says changes, and not for each letter typed elsewhere.
struct SitePhoneHead: View, Equatable {
    static let height: CGFloat = 44
    /// The layout, as the page wrote it in its slot.
    let part: [String: CmsJSON]
    let row: [String: CmsJSON]

    nonisolated static func == (one: Self, other: Self) -> Bool { one.row == other.row }

    var body: some View { CmsSlotPart("head", of: part, row: row).frame(height: Self.height) }
}
#endif
#endif
