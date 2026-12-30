#if os(iOS)
import SwiftUI
import RipulCmsUI

/// A list of items, a line each, with settings of their own: opened, dragged into another place, copied and
/// swiped away.
@MainActor
struct SiteItemList {
    let field: SiteBlockCatalogue.Field
    /// The settings one of them has.
    let fields: (CmsJSON) -> [SiteBlockCatalogue.Field]
    let new: [String: CmsJSON]
    let path: [SiteKey]
    let items: [CmsJSON]
    let context: SiteFieldContext

    var name: String { field.itemName ?? SitePhrase.one(of: field.label) }
    private var editor: SiteEditor { context.workspace.editor }

    private func use(_ next: [CmsJSON], _ what: String) { context.set(path, to: .array(next), name: "\(what) \(name)") }
    func place(_ index: Int) -> [SiteKey] { path + [.index(index)] }

    /// A tap on the page picks one of these, and so does one here.
    var arePicked: Bool { path == ["props", "items"] && CmsBlockPlaces.itemised.contains(context.block.string("type") ?? "") }
    /// What is in it is there for what it is saved as: its words and its order are all there is to change.
    var isFixed: Bool { field.asking.isFixed }
    var canAdd: Bool { !isFixed && items.count < field.maxItems ?? .max }
    var canRemove: Bool { !isFixed && items.count > field.minItems ?? 0 }

    func part(_ index: Int) -> SiteItem? { arePicked ? SiteItem(context.workspace.part(at: place(index), in: context.block), in: context.block) : nil }

    func title(_ index: Int) -> String {
        guard let part = part(index) else {
            // One that only does something goes by what that is.
            let own = items[index].objectValue ?? [:], isDoing = !Set(own.keys).isDisjoint(with: ["run", "open", "mutationSlug"]) && ["label", "title", "name", "text"].allSatisfy { own[$0] == nil }
            return (isDoing ? context.summary.of(items[index]) : nil) ?? SiteBlockCatalogue.Field.itemTitle(items[index], at: index, name: field.itemName)
        }
        // A list goes by the cards it draws, as they are called on the phone, and by its own name while there are none.
        return part.query.map { query in
            let name = context.workspace.title(ofQuery: query)
            return context.onPage.names(of: part) ?? name.prefix(1).uppercased() + name.dropFirst()
        } ?? context.workspace.title(of: part, in: context.ref)
    }

    func isOpen(_ index: Int) -> Bool { !arePicked && context.isOpen(place(index)) }
    func press(_ index: Int) { if let part = part(index) { editor.selectedPart = part.part } else { context.toggle(place(index)) } }

    func add() {
        use(items + [SiteDocument.newItem(new)], "Add")
        if arePicked { editor.selectedPart = SitePart(path: place(items.count)) } else { context.open.wrappedValue.insert(place(items.count)) }
    }

    func duplicate(_ index: Int) {
        var next = items
        next.insert(SiteDocument.freshItem(items[index]), at: index + 1)
        close()
        use(next, "Duplicate")
    }

    func remove(_ index: Int) {
        guard items.indices.contains(index) else { return }
        var next = items
        next.remove(at: index)
        close()
        use(next, "Delete")
    }

    /// To before the one that is at `place` now, as a list says it.
    func move(_ from: IndexSet, to place: Int) {
        var next = items
        next.move(fromOffsets: from, toOffset: place)
        guard next != items else { return }
        close()
        use(next, "Move")
    }

    /// They are known by their places, so none is left open when those change.
    private func close() { context.open.wrappedValue = context.open.wrappedValue.filter { !($0.starts(with: path) && $0.count > path.count) } }
}

/// Some plain words.
@MainActor
struct SiteWordList {
    let label: String
    let words: [String]
    let path: [SiteKey]
    let value: CmsJSON?
    let context: SiteFieldContext

    private func set(_ next: [String]) { context.set(path, to: .array(next.map(CmsJSON.string)), name: "Change \(label)") }

    func type(_ typed: String, at index: Int) {
        guard context.differ(typed, at: path + [.index(index)], usual: value?[[.index(index)]]) else { return }
        var next = words
        next[index] = typed
        set(next)
    }
    func add() { set(words + [""]) }
    func remove(_ index: Int) { var next = words; next.remove(at: index); set(next) }
}

/// Names and values, both the person's own; or what an action is given, by the names its form has for them.
@MainActor
struct SitePairList {
    let label: String
    let pairs: [String: CmsJSON]
    let path: [SiteKey]
    let value: CmsJSON?
    let context: SiteFieldContext

    private func set(_ next: [String: CmsJSON]) { context.set(path, to: .object(next), name: "Change \(label)") }

    /// What the action beside it asks for. Empty where there is none, or none that says.
    var asks: [(name: String, label: String)] { context.asks(beside: path) }
    func name(of key: String) -> String { asks.first { $0.name == key }?.label ?? SiteValue.label(key, among: []) }

    func type(_ typed: String, at key: String) {
        guard context.differ(typed, at: path + [.key(key)], usual: value?[[.key(key)]]) else { return }
        var next = pairs
        next[key] = .string(typed)
        set(next)
    }
    func add(_ name: String) { var next = pairs; next[name] = .string(""); set(next) }
    func remove(_ key: String) { var next = pairs; next.removeValue(forKey: key); set(next) }
}

/// Any of several.
@MainActor
struct SiteTickList {
    let label: String
    let chosen: [String]
    let path: [SiteKey]
    let context: SiteFieldContext

    func toggle(_ value: String) {
        let next = chosen.contains(value) ? chosen.filter { $0 != value } : chosen + [value]
        context.set(path, to: .array(next.map(CmsJSON.string)), name: "Change \(label)")
    }
}
#endif
