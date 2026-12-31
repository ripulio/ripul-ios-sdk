#if os(iOS)
import SwiftUI
import RipulCmsUI

/// The form that is open on a phone, and what is on it.
extension SiteWorkspace {
    /// The one over the page of the phone in hand, as something to pick. Nil with none up.
    var openForm: SiteBlockRef? { active.flatMap { phone in phone.form.flatMap { $0.slug.isEmpty ? nil : SiteBlockRef(form: $0.slug, over: phone.pageId) } } }

    /// What is on a form, from the top down. The boxes are those it asks for as it is open now.
    func parts(of ref: SiteBlockRef, _ block: [String: CmsJSON]? = nil) -> [SiteFormPart] {
        guard let block = block ?? editor.document.block(ref) else { return [] }
        return SiteForm.parts(of: block, asks: asks(of: ref), showing: editor.selection == ref ? editor.selectedPart?.path : nil)
    }
    private func asks(of ref: SiteBlockRef) -> Set<Int>? { active?.form.flatMap { $0.slug == ref.form ? $0.asks : nil } }

    /// What a tap on a part of a form picks. A plain card with one box on it is that box.
    func part(tapped part: SitePart, in ref: SiteBlockRef) -> SitePart {
        guard let block = editor.document.block(ref), case .index(let index)? = part.path.last, part.path.dropLast().last == "sections" else { return part }
        let all = SiteForm.parts(of: block, asks: asks(of: ref)), spot = SiteFormPart.Spot(list: Array(part.path.dropLast()), index: index)
        return all.contains { $0.path == part.path } ? part : all.first { $0.spot == spot }?.part ?? part
    }

    /// The parts that one is in, from the form down.
    func holders(of part: SitePart, in ref: SiteBlockRef, _ block: [String: CmsJSON]) -> [SiteFormPart] {
        let all = parts(of: ref, block)
        // A choice is in its box, and a line in its sum.
        let own = all.firstIndex { $0.path == part.path }
        guard let at = own ?? all.firstIndex(where: { $0.path == part.marked?.path }) else { return Array(all.prefix(1)) }
        var out: [SiteFormPart] = own == nil ? [all[at]] : [], depth = all[at].depth
        // The card it is alone on has no line in the outline, and settings all the same: a heading could stand over it.
        if own != nil, all[at].kind != .section, let spot = all[at].spot, spot.list.last == "sections" {
            let path = spot.list + [.index(spot.index)]
            out.append(contentsOf: SiteForm.parts(of: block, asks: asks(of: ref), showing: path).filter { $0.path == path })
        }
        for one in all[..<at].reversed() where one.depth < depth {
            depth = one.depth
            if one.canBePicked { out.insert(one, at: 0) }
        }
        return out
    }

    /// It isn't on the form now, for what somebody has answered there. That is known of no form but the one that is open.
    func isAway(_ part: SiteFormPart, in ref: SiteBlockRef) -> Bool {
        guard let open = active?.form, open.slug == ref.form else { return false }
        if part.kind == .link, let block = editor.document.block(ref), let rule = SiteAnswer(CmsJSON.object(block)[part.path + ["link", "when"]]) {
            let now = active?.places.drawn(at: CmsBlockPlaces.key(ofForm: open.slug)).first?.row ?? [:]
            return !rule.holds(now[rule.box])
        }
        return !part.boxes.isEmpty && part.boxes.isDisjoint(with: open.shows)
    }

    /// The other pages it opens from, by name.
    func otherPages(opening ref: SiteBlockRef) -> [String] {
        guard let slug = ref.form else { return [] }
        let pages = editor.document.json["pages"]
        if openings.slug != slug || openings.pages != pages { openings = (slug, pages, editor.document.pages(opening: slug)) }
        return openings.from.filter { $0 != ref.pageId }.compactMap { page($0)?.title }
    }

    // MARK: Moving things about on it

    func canMove(_ part: SiteFormPart, by step: Int, in ref: SiteBlockRef) -> Bool {
        guard let block = editor.document.block(ref), let to = SiteForm.step(part, by: step, in: block) else { return false }
        return SiteForm.moving(part, to: to, in: block) != nil
    }

    func move(_ part: SiteFormPart, by step: Int, in ref: SiteBlockRef) {
        guard let block = editor.document.block(ref), let to = SiteForm.step(part, by: step, in: block) else { return }
        move(part, to: to, in: ref)
    }

    /// Somewhere else on its form. What was picked stays picked.
    func move(_ part: SiteFormPart, to spot: SiteFormPart.Spot, in ref: SiteBlockRef) {
        guard let slug = ref.form, let block = editor.document.block(ref), let moved = SiteForm.moving(part, to: spot, in: block) else { return }
        let isPicked = editor.selection == ref && editor.selectedPart == part.part, was = CmsJSON.object(block)
        editor.change("Move \(part.title)") { site in
            // Made again on a newer copy of the site it has to be the same thing that moves, to the same place.
            guard let now = site.form(slug), [part.spot?.list, spot.list].compactMap(\.self).allSatisfy({ CmsJSON.object(now)[$0] == was[$0] }), let next = SiteForm.moving(part, to: spot, in: now) else { return false }
            return site.changeForm(slug) { $0 = next.block }
        }
        if isPicked { editor.selectedPart = SitePart(path: moved.path) }
    }
}

extension SiteWorkspace {
    /// Go to one of the things that were put side by side: its page or its form is brought up on the phone in hand, and it is picked.
    func bringUp(_ thing: SiteThing) {
        if !(tool is SiteBlocksTool) { use(tools.first { $0 is SiteBlocksTool }?.id) }
        if let form = thing.home.form { bringUp(form, picking: thing) } else { bringUp(onPageOf: thing) }
    }

    /// A form, as a card would open it, with nothing in it yet.
    private func bringUp(_ form: String, picking thing: SiteThing) {
        guard let phone = active, let runtime = phone.places.runtime else { return }
        if phone.form?.slug != form { runtime.bringUp(form: form) }
        Task {
            for _ in 0..<60 where phone.form?.slug != form { try? await Task.sleep(for: .milliseconds(50)) }
            guard phone.form?.slug == form, tool is SiteBlocksTool else { return }
            // A button at its foot is a part of no box: the form itself has what is said of it.
            let isPart = editor.document.block(thing.home).map { CmsJSON.object($0)[thing.path] != nil } ?? false
            (editor.selection, editor.selectedPart) = (SiteBlockRef(form: form, over: phone.pageId), isPart ? SitePart(path: thing.path) : nil)
        }
    }

    /// A thing on a page. It is drawn while it is picked, whatever it waits for (`CmsBlockPlaces.hold`).
    private func bringUp(onPageOf thing: SiteThing) {
        guard let page = pages.first(where: { $0.id == thing.home.pageId }), let block = editor.document.block(thing.home) else { return }
        show(page)
        guard let phone = active else { return }
        Task {
            for _ in 0..<60 where phone.pageId != page.id || phone.form != nil { try? await Task.sleep(for: .milliseconds(50)) }
            guard phone.pageId == page.id, tool is SiteBlocksTool else { return }
            var part = SitePart(holding: thing.path, in: block)
            if thing.path.count > 3, thing.path[1] == "items" {
                part = SitePart(path: Array(thing.path[..<3]), kind: SiteItem.kind(in: thing.path))
                if let at = thing.path.firstIndex(of: "variants"), thing.path.count > at + 1 { part?.look = CmsJSON.object(block)[Array(thing.path[...(at + 1)]) + ["name"]]?.stringValue }
            }
            (editor.selection, editor.selectedPart) = (thing.home, part)
            guard let words = thing.words else { return }
            // Once it is there its words are looked for on the page, and these are the ones that were meant.
            try? await Task.sleep(for: .milliseconds(350))
            if editor.selection == thing.home { look(at: words) }
        }
    }
}

extension SitePhone {
    /// Where a form, or a part of it, is on the screen. A section or a step is all that is in it, and what is in a box is in the box.
    func frame(of ref: SiteBlockRef, _ part: SitePart?, in block: [String: CmsJSON]) -> CGRect? {
        guard let glass, let slug = ref.form else { return nil }
        func place(_ mark: CmsBlockItem?) -> CGRect? { places.frame(of: CmsBlockPlaces.key(ofForm: slug, item: mark?.index, list: mark?.list), in: glass) }
        guard let part = part?.marked else {
            // The bar over it is a part of it, and a page of its own goes right to the sides.
            return place(nil).map { page in (barFrame.map { $0.maxY <= page.minY + 12 ? page.union($0) : page } ?? page).insetBy(dx: page.width > size.width - 8 ? 5 : 0, dy: 0) }
        }
        let own = part.mark.flatMap(place)
        guard let all = form.map({ SiteForm.parts(of: block, asks: $0.asks, showing: part.path) }), let here = all.first(where: { $0.path == part.path }) else { return own }
        guard [.section, .step].contains(here.kind) else {
            // One that is asked by itself, on a page or a sheet of its own, is behind the line that leads there.
            if own == nil, let at = all.firstIndex(of: here), let holder = all[..<at].last(where: { $0.depth < here.depth }), holder.kind != .step, CmsJSON.object(block)[holder.path + ["choicePage"]]?.objectValue != nil || [.sum, .box].contains(holder.kind) {
                return frame(of: ref, holder.part, in: block)
            }
            return own
        }
        let round = (own.map { [$0] } ?? []) + here.boxes.compactMap { place(CmsBlockItem(index: $0, list: "inputs")) }
        return round.isEmpty ? nil : round.reduce(CGRect.null) { $0.union($1) }
    }
}

// MARK: - What there is in it, in its settings

extension SiteSettingsRows {
    /// A line for each thing on a form, or in a part of it: to go to, and to be dragged into another place.
    mutating func add(parts: [SiteFormPart]) {
        let workspace = context.workspace, ref = context.ref, block = context.block
        for part in parts {
            let isAway = workspace.isAway(part, in: ref), rule = rule(ofPart: part.path), own = context.value(part.path)?.objectValue ?? [:]
            let what = part.kind == .box ? SiteForm.asks(own, list: workspace.title(ofQuery:)) : part.kind == .section || part.kind == .step ? "\(part.kindName), \(part.boxes.count == 1 ? "1 box" : "\(part.boxes.count) boxes")" : part.kindName
            put("part/\(part.id)", "item", part.title, [
                "hasMore": Self.yes(false), "turn": .number(0), "canUp": Self.yes(false), "canDown": Self.yes(false), "canGo": Self.yes(false),
                "note": .string(isAway ? rule == nil ? "Not on it now" : "Not on it now: only" : what), "rule": .string(isAway ? rule ?? "" : ""), "nameInk": .string(isAway ? "mutedText" : "text"),
                "home": .string("parts"), "carried": .string(part.spot == nil ? "" : "part:\(part.id)"), "testId": .string("Sites.part"),
            ]) { what, to in
                switch what {
                case "press": workspace.editor.selectedPart = part.part
                case "move":
                    let said = to.split(separator: "|"), all = SiteForm.parts(of: block, asks: workspace.active?.form?.asks)
                    guard said.count == 2, let moving = all.first(where: { "part:\($0.id)" == said[0] }), let spot = part.spot else { return }
                    workspace.move(moving, to: .init(list: spot.list, index: spot.index + (said[1] == "after" ? 1 : 0)), in: ref)
                default: break
                }
            }
        }
    }

    /// What a box is saved as, which isn't changed here.
    mutating func addSaved(_ item: SiteItem) {
        guard case .key(let list)? = item.path.dropLast().last, ["inputs", "fields"].contains(list), let name = item.json[["name"]]?.stringValue else { return }
        put("saved", "nothing", "Saved as “\(name)”. That stays as it is, so nothing you change here can stop the form saving.")
    }

    /// Nobody but the person changing it sees it on the form.
    mutating func addAway(_ item: SiteItem?) {
        guard let item, let part = context.workspace.parts(of: context.ref, context.block).first(where: { $0.path == item.part.marked?.path }), context.workspace.isAway(part, in: context.ref) else { return }
        let rule = rule(ofPart: part.path)
        put("guest", "scope", "Not on the form now", ["shown": .string((rule.map { "It shows only \($0)." } ?? "What has been answered on it keeps it away.") + (part.kind == .box ? " You’re seeing it so you can change it." : "")), "testId": .string("Sites.guest"), "sf": .string("eye")])
    }
}
#endif
