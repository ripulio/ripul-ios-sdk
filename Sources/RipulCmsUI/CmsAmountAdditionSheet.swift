import SwiftUI

/// An amount list whose items are added and changed on one page: what kind it is with a sentence about it,
/// a description and the amount. The editor's `addition`; without it each kind keeps its own small prompt.
struct CmsAmountAddition: Equatable {
    /// An entry of the type menu: a kind, or a group of kinds with a question of its own ("What is it?").
    enum Entry: Equatable, Identifiable {
        case kind(String)
        case group(title: String, sentence: String?, question: String, kinds: [String])

        var id: String {
            switch self {
            case .kind(let id): "kind." + id
            case .group(let title, _, _, _): "group." + title
            }
        }

        func holds(_ kind: String) -> Bool {
            switch self {
            case .kind(let id): id == kind
            case .group(_, _, _, let kinds): kinds.contains(kind)
            }
        }
    }

    /// Yes or no about an item of one kind, kept on its row. `needs`: another switch that has to be on with it.
    struct Switch: Equatable, Identifiable {
        let name: String
        let label: String
        let on: Bool
        let needs: String?
        var id: String { name }
    }

    let title: String
    let editTitle: String
    let type: String
    let name: String
    let amount: String
    let remove: String
    /// What is wrong while the amount or the description can't be taken.
    let invalid: String?
    let entries: [Entry]
    let sentences: [String: String]
    let switchesTitle: String?
    /// A line under the switches.
    let switchesNote: String?
    let switches: [String: [Switch]]
    /// The line under an item of such a kind, by its answers.
    let details: [Detail]

    struct Detail: Equatable {
        let when: [String: Bool]
        let text: String
    }

    func detail(_ item: CmsAmountList.Item) -> String? {
        guard switches[item.kind] != nil else { return nil }
        let answers = flags(item.kind, saved: item.flags)
        return details.first { $0.when.allSatisfy { answers[$0.key] == $0.value } }?.text
    }

    init?(_ json: CmsJSON?) {
        guard let raw = json?.objectValue, let title = raw.string("title"), !title.isEmpty else { return nil }
        self.title = title
        editTitle = raw.string("editTitle") ?? title
        type = raw.string("type") ?? "Type"
        name = raw.string("name") ?? "Description"
        amount = raw.string("amount") ?? "Amount"
        remove = raw.string("remove") ?? "Delete"
        invalid = raw.string("invalid")
        entries = (raw["types"]?.arrayValue ?? []).compactMap { value in
            if let kind = value.stringValue { return .kind(kind) }
            guard let group = value.objectValue, let title = group.string("title"), let question = group.string("question") else { return nil }
            let kinds = (group["options"]?.arrayValue ?? []).compactMap(\.stringValue)
            return kinds.isEmpty ? nil : .group(title: title, sentence: group.string("sentence"), question: question, kinds: kinds)
        }
        sentences = (raw.object("sentences") ?? [:]).compactMapValues(\.stringValue)
        let flags = raw.object("switches")
        switchesTitle = flags?.string("title")
        switchesNote = flags?.string("note")
        details = (flags?["details"]?.arrayValue ?? []).compactMap { value in
            guard let one = value.objectValue, let text = one.string("text"), !text.isEmpty else { return nil }
            return Detail(when: (one.object("when") ?? [:]).compactMapValues { if case .bool(let on) = $0 { on } else { nil } }, text: text)
        }
        switches = (flags?.object("kinds") ?? [:]).mapValues { list in
            (list.arrayValue ?? []).compactMap { value in
                guard let one = value.objectValue, let name = one.string("name"), let label = one.string("label") else { return nil }
                return Switch(name: name, label: label, on: one.bool("on") != false, needs: one.string("needs"))
            }
        }
        guard !entries.isEmpty else { return nil }
    }

    /// The switches of a kind after one of them is turned: one on brings what it needs, one off takes what needed it.
    func turning(_ name: String, _ on: Bool, of kind: String, from flags: [String: Bool]) -> [String: Bool] {
        var next = flags
        next[name] = on
        let list = switches[kind] ?? []
        if on {
            var need = list.first { $0.name == name }?.needs
            while let other = need, next[other] != true {
                next[other] = true
                need = list.first { $0.name == other }?.needs
            }
        } else {
            for other in list where other.needs == name && next[other.name] == true { next = turning(other.name, false, of: kind, from: next) }
        }
        return next
    }

    func flags(_ kind: String, saved: [String: Bool] = [:]) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: (switches[kind] ?? []).map { ($0.name, saved[$0.name] ?? $0.on) })
    }

    /// What the page is filling in: the kind (none while a group's question waits), and the words and amount typed.
    struct Draft: Identifiable {
        let id = UUID()
        let editing: CmsAmountList.Item?
        var entry: Entry
        var kind: String?
        var name: String
        var amount: String
        var flags: [String: Bool]
    }

    func draft(_ option: CmsAmountList.Option, editing item: CmsAmountList.Item?) -> Draft {
        let saved = item.map { String(format: "%d.%02d", $0.minorUnits / 100, $0.minorUnits % 100) }
        return Draft(editing: item, entry: entries.first { $0.holds(option.id) } ?? .kind(option.id), kind: option.id,
                     name: item?.name ?? "", amount: saved ?? "", flags: flags(option.id, saved: item?.flags ?? [:]))
    }

    /// Another type keeps the amount and any words of the person's own, not the name the last type gave.
    func choosing(_ entry: Entry, in draft: Draft, names: (String) -> String?) -> Draft {
        guard entry != draft.entry else { return draft }
        var next = draft
        if draft.name == draft.kind.flatMap(names) { next.name = "" }
        next.entry = entry
        if case .kind(let kind) = entry { next.kind = kind } else { next.kind = nil }
        next.flags = next.kind.map { flags($0) } ?? [:]
        return next
    }

    func answering(_ kind: String, in draft: Draft, names: (String) -> String?) -> Draft {
        guard kind != draft.kind, draft.entry.holds(kind) else { return draft }
        var next = draft
        if draft.name == draft.kind.flatMap(names) { next.name = "" }
        next.kind = kind
        next.flags = flags(kind)
        return next
    }
}

/// The page itself, as a sheet over the entry it adds to.
struct CmsAmountAdditionSheet: View {
    let addition: CmsAmountAddition
    let spec: CmsAmountList
    /// As on a form's cards of their own, which its own are (`CmsPortalTheme.onRaisedCards`).
    let theme: CmsPortalTheme
    let save: (CmsAmountList.Item) -> Void
    let remove: (() -> Void)?
    @State var draft: CmsAmountAddition.Draft
    @Environment(\.dismiss) private var dismiss

    private func title(_ kind: String) -> String? { spec.options.first { $0.id == kind }?.title }
    private func defaultName(_ kind: String) -> String? { spec.options.first { $0.id == kind }?.defaultName }

    private var typeName: String {
        switch draft.entry {
        case .kind(let kind): title(kind) ?? kind
        case .group(let title, _, _, _): title
        }
    }

    private var sentence: String? {
        switch draft.entry {
        case .kind(let kind): addition.sentences[kind]
        case .group(_, let sentence, _, _): sentence
        }
    }

    private var words: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var item: CmsAmountList.Item? {
        guard let kind = draft.kind, words.count <= 80, let units = CmsAmountList.minorUnits(draft.amount) else { return nil }
        let name = words.isEmpty ? defaultName(kind) ?? typeName : words
        return .init(id: draft.editing?.id ?? UUID().uuidString, kind: kind, name: name, minorUnits: units, flags: draft.flags)
    }

    private var wrong: Bool {
        !draft.amount.isEmpty && (words.count > 80 || CmsAmountList.minorUnits(draft.amount) == nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(draft.editing == nil ? addition.title : addition.editTitle)
                .font(theme.font(size: 17, weight: .semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    typeCard
                    if case .group(_, _, let question, let kinds) = draft.entry { questionCard(question, kinds) }
                    card(addition.name) {
                        TextField(draft.kind.flatMap(defaultName) ?? typeName, text: $draft.name)
                            .font(theme.lettered(.formValue, valueFont)).foregroundStyle(theme.formValue(theme.accent)).frame(minHeight: 44)
                            .cmsInspectorID("Cms.amountAddition.name")
                        line
                    }
                    amountCard
                    if let kind = draft.kind, let list = addition.switches[kind], !list.isEmpty { switchCard(kind, list) }
                    if let remove {
                        Button(role: .destructive) { dismiss(); remove() } label: {
                            Text(addition.remove).font(theme.font(size: 15, weight: .regular)).foregroundStyle(theme.part(.formDelete) ?? theme.error)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .cmsInspectorID("Cms.amountAddition.remove")
                    }
                    actions
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(theme.textPrimary)
        .background(theme.paper.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .cmsInspectorID("Cms.amountAddition")
    }

    private var valueFont: Font { theme.font(size: 18, weight: .regular) }
    private var line: some View { Rectangle().fill(theme.formLine(theme.divider)).frame(height: 1.5).accessibilityHidden(true) }

    private func card<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(label).font(theme.lettered(.formLabel, theme.font(size: 13, weight: .regular))).foregroundStyle(theme.formLabel(theme.textPrimary))
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper)
                .shadow(color: .black.opacity(0.08), radius: 10, y: 2)
        }
    }

    /// A label over the value a menu changes, the whole card opening it.
    private func chooser<Menu: View>(_ label: String, value: String?, @ViewBuilder menu: @escaping () -> Menu) -> some View {
        RipulMenu { menu() } label: {
            VStack(alignment: .leading, spacing: 12) {
                Text(label).font(theme.lettered(.formLabel, theme.font(size: 13, weight: .regular))).foregroundStyle(theme.formLabel(theme.textPrimary))
                HStack(spacing: 8) {
                    Text(value ?? "Choose").font(value == nil ? valueFont : theme.lettered(.formValue, valueFont))
                        .foregroundStyle(value == nil ? theme.formHint(theme.textSecondary) : theme.formValue(theme.accent))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)) // theme-exempt: an SF Symbol's size, not text
                        .foregroundStyle(theme.textSecondary).accessibilityHidden(true)
                }
                line
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
    }

    private var surface: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.paper).shadow(color: .black.opacity(0.08), radius: 10, y: 2)
    }

    private var typeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            chooser(addition.type, value: typeName) {
                ForEach(addition.entries) { entry in
                    Button(name(of: entry)) { draft = addition.choosing(entry, in: draft, names: defaultName) }
                }
            }
            .cmsInspectorID("Cms.amountAddition.type")
            if let sentence {
                Text(sentence).font(theme.lettered(.formSmallPrint, theme.font(size: 16, weight: .regular))).foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .cmsInspectorID("Cms.amountAddition.sentence")
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background { surface }
    }

    private func name(of entry: CmsAmountAddition.Entry) -> String {
        switch entry {
        case .kind(let kind): title(kind) ?? kind
        case .group(let title, _, _, _): title
        }
    }

    private func questionCard(_ question: String, _ kinds: [String]) -> some View {
        chooser(question, value: draft.kind.flatMap(title)) {
            ForEach(kinds, id: \.self) { kind in
                Button(title(kind) ?? kind) { draft = addition.answering(kind, in: draft, names: defaultName) }
            }
        }
        .cmsInspectorID("Cms.amountAddition.question")
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background { surface }
    }

    private var amountCard: some View {
        card(addition.amount) {
            HStack(spacing: 4) {
                Text(spec.symbol).font(theme.lettered(.formValue, valueFont)).foregroundStyle(theme.formValue(theme.accent))
                TextField("0.00", text: $draft.amount)
                    .font(theme.lettered(.formValue, valueFont)).foregroundStyle(theme.formValue(theme.accent))
                    #if os(iOS)
                    .numberPad(.decimalPad)
                    #endif
                    .cmsInspectorID("Cms.amountAddition.amount")
            }
            .frame(minHeight: 44)
            line
            if wrong, let invalid = addition.invalid {
                Text(invalid).font(theme.lettered(.formError, theme.font(size: 14, weight: .regular))).foregroundStyle(theme.formError(theme.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func switchCard(_ kind: String, _ list: [CmsAmountAddition.Switch]) -> some View {
        card(addition.switchesTitle ?? "") {
            ForEach(list) { one in
                Toggle(one.label, isOn: Binding(get: { draft.flags[one.name] == true },
                                                set: { draft.flags = addition.turning(one.name, $0, of: kind, from: draft.flags) }))
                    .font(theme.font(size: 16, weight: .regular)).tint(theme.accent).frame(minHeight: 44)
            }
            if let note = addition.switchesNote {
                Text(note).font(theme.lettered(.formSmallPrint, theme.font(size: 16, weight: .regular))).foregroundStyle(theme.formSmallPrint(theme.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 24) {
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
                .font(theme.font(size: 17, weight: .semibold)).foregroundStyle(theme.part(.formCancel) ?? theme.warning).frame(minWidth: 44, minHeight: 44)
                .cmsInspectorID("Cms.amountAddition.cancel")
            Button {
                guard let item else { return }
                dismiss()
                save(item)
            } label: {
                Text(draft.editing == nil ? "Add" : "Save").font(theme.font(size: 17, weight: .semibold)).foregroundStyle(theme.formSaveInk)
                    .frame(minWidth: theme.controls.save?.minWidth ?? 134, minHeight: theme.controls.save?.height ?? 60)
                    .background(theme.fill(.formSave, theme.primary).opacity(item == nil ? 0.5 : 1), in: Capsule())
            }
            // As a form's own Save, which says itself how it looks while it is off.
            .buttonStyle(CmsUndimmedButtonStyle()).disabled(item == nil)
            .cmsInspectorID("Cms.amountAddition.save")
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }
}
