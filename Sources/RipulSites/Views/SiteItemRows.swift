#if os(iOS)
import SwiftUI
import RipulAgent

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
    var canAdd: Bool { items.count < field.maxItems ?? .max }
    var canRemove: Bool { items.count > field.minItems ?? 0 }

    private func part(_ index: Int) -> SiteItem? { arePicked ? SiteItem(SitePart(path: place(index)), in: context.block) : nil }

    func title(_ index: Int) -> String {
        part(index).map { context.workspace.title(of: $0, in: context.ref) } ?? SiteBlockCatalogue.Field.itemTitle(items[index], at: index, name: field.itemName)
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

struct SiteItemLine: View {
    let list: SiteItemList
    let index: Int

    var body: some View {
        let title = list.title(index), isOpen = list.isOpen(index), press = { list.press(index) }
        HStack(spacing: 6) {
            SiteOpener(isOpen: isOpen, hasArrow: false, toggle: press) {
                SiteSettingName(title).lineLimit(1)
                Spacer(minLength: 0)
            }
            RipulMenu { menu } label: {
                Image(systemName: "ellipsis").font(.ripul(SiteText.label, weight: .semibold)).foregroundStyle(.ripul(.textSecondary)).frame(width: 34, height: SiteRow.arrow).contentShape(Rectangle())
            }
            .modifier(SitePlainMenu())
            .accessibilityLabel(Text(verbatim: "More for \(title)"))
            SiteArrow(isOpen: isOpen).contentShape(Rectangle()).onTapGesture(perform: press)
        }
    }

    @ViewBuilder
    private var menu: some View {
        if index > 0 { Button("Move Up", systemImage: "arrow.up") { list.move([index], to: index - 1) } }
        if index < list.items.count - 1 { Button("Move Down", systemImage: "arrow.down") { list.move([index], to: index + 2) } }
        Button("Duplicate", systemImage: "plus.square.on.square") { list.duplicate(index) }
        if list.canRemove { Button("Delete", systemImage: "trash", role: .destructive) { list.remove(index) } }
    }
}

/// The last line of a list, which makes it longer.
struct SiteAddButton: View {
    let title: String
    let add: () -> Void

    var body: some View {
        Button(action: add) {
            Label { Text(verbatim: title) } icon: { Image(systemName: "plus.circle.fill") }
                .font(.ripul(SiteText.setting, weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(SitePressed())
        .foregroundStyle(.ripul(.accent))
    }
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

/// Names and values, both the person's own.
@MainActor
struct SitePairList {
    let label: String
    let pairs: [String: CmsJSON]
    let path: [SiteKey]
    let value: CmsJSON?
    let context: SiteFieldContext

    private func set(_ next: [String: CmsJSON]) { context.set(path, to: .object(next), name: "Change \(label)") }

    func type(_ typed: String, at key: String) {
        guard context.differ(typed, at: path + [.key(key)], usual: value?[[.key(key)]]) else { return }
        var next = pairs
        next[key] = .string(typed)
        set(next)
    }
    func add(_ name: String) { var next = pairs; next[name] = .string(""); set(next) }
    func remove(_ key: String) { var next = pairs; next.removeValue(forKey: key); set(next) }
}

/// The name of another, and the button that puts it with the rest.
struct SiteNewPair: View {
    let list: SitePairList
    @State private var name = ""

    var body: some View {
        let isOff = name.isEmpty || list.pairs[name] != nil
        HStack(spacing: 8) {
            SiteTextField(placeholder: "New name", text: $name, isCode: true)
            Button("Add") {
                list.add(name)
                name = ""
            }
            .buttonStyle(SitePressed())
            .font(.ripul(SiteText.setting, weight: .medium))
            .foregroundStyle(isOff ? .ripul(.textQuaternary) : .ripul(.accent))
            .disabled(isOff)
        }
    }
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

struct SiteRemoveButton: View {
    let action: () -> Void

    var body: some View {
        Button("Remove", systemImage: "minus.circle.fill", action: action)
            .labelStyle(.iconOnly)
            .font(.ripul(SiteText.setting))
            .foregroundStyle(.ripul(.danger))
            .frame(width: 34, height: SiteRow.arrow)
            .contentShape(Rectangle())
            .buttonStyle(.plain)
    }
}
#endif
