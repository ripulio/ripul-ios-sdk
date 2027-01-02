import SwiftUI

/// List editors receive just the current field. A binding write commits one
/// whole list to the form draft, or to its optional independent save action.
public typealias CmsListItems = [[String: CmsJSON]]

/// `keys` names the hidden record identifiers. A versioned write also sends
/// `revisionKey` and requires its new value in the mutation's result.
public struct CmsListSaveSpec: Codable, Equatable {
    public var mutationSlug: String
    public var keys: [String]
    public var revisionKey: String?

    public init(mutationSlug: String, keys: [String], revisionKey: String? = nil) {
        self.mutationSlug = mutationSlug
        self.keys = keys
        self.revisionKey = revisionKey
    }
}

/// An explicit list action must never send sibling drafts or fall back to the
/// outer save when the mutation is missing, incompatible or needs confirmation.
struct CmsListSave {
    typealias Row = [String: CmsJSON]
    typealias Draft = [String: CmsActionForm.Draft]
    let spec: CmsListSaveSpec
    let field: String
    let inputs: [CmsActionInputDef]
    let identifiers: Row

    init?(_ input: CmsActionInputDef, inputs parent: [CmsActionInputDef], record: Row,
          mutations: [String: CmsMutationDef]) {
        guard let spec = input.listSave, !spec.keys.isEmpty, !spec.mutationSlug.isEmpty,
              input.type == "list", input.listEditor != nil, input.removedItems == nil,
              let save = mutations[spec.mutationSlug], save.action?.enabled == true,
              save.confirmMessage?.isEmpty != false, let fields = save.action?.inputs else { return nil }
        let keys = spec.keys + [spec.revisionKey].compactMap { $0 }
        let names = Set(keys + [input.name])
        guard names.count == keys.count + 1, fields.count == names.count,
              Set(fields.map(\.name)) == names,
              fields.allSatisfy({ $0.showWhen == nil && $0.fromComputed == nil && $0.removedItems == nil }),
              fields.contains(where: { $0.name == input.name && $0.type == "list" && !$0.isRequired }),
              keys.allSatisfy({ name in
                  guard let key = parent.first(where: { $0.name == name }), key.hidden == true,
                        ["integer", "string"].contains(key.type), let value = record[name], value != .null,
                        !value.displayString.isEmpty else { return false }
                  return fields.contains { $0.name == name && $0.type == key.type && $0.isRequired }
              }) else { return nil }
        self.spec = spec
        field = input.name
        inputs = fields
        identifiers = record.filter { keys.contains($0.key) }
    }

    static func parentParams(_ inputs: [CmsActionInputDef], values: Row,
                             updates: CmsRecordSource.Updates? = nil) -> Row {
        // An edit session compares the same JSON values it saw on live changes.
        // Only the mutation client expects {type, value} envelopes.
        var params = updates?.save == nil ? CmsActionForm.typedParams(inputs, values: values) : values
        for input in inputs where input.type == "list" && input.listEditor != nil
            && input.removedItems == nil && input.listSave != nil {
            params.removeValue(forKey: input.name)
        }
        return params
    }

    func params(_ items: CmsListItems) -> Row? {
        var draft = CmsActionForm.draft(inputs, values: identifiers)
        draft[field] = .list(items, removed: [])
        let check = CmsActionForm.validate(inputs, draft: draft)
        guard check.ready, check.values.count == inputs.count else { return nil }
        return CmsActionForm.typedParams(inputs, values: check.values)
    }

    /// Commit only the acknowledged fields. A missing revision or a late
    /// response for a different record must leave all three snapshots alone.
    func apply(_ items: CmsListItems, result: CmsJSON?, draft: inout Draft,
               baseline: inout Draft, record: inout Row) -> Bool {
        guard identifiers.allSatisfy({ record[$0.key] == $0.value }) else { return false }
        var changes: Row = [field: .array(items.map(CmsJSON.object))]
        if let key = spec.revisionKey {
            guard let value = result?.objectValue?[key], value != .null,
                  !value.displayString.isEmpty, value.displayString != identifiers[key]?.displayString,
                  let revision = inputs.first(where: { $0.name == key }),
                  CmsActionForm.validate([revision], draft: CmsActionForm.draft([revision], values: [key: value])).ready
            else { return false }
            changes[key] = value
        }
        let saved = CmsActionForm.draft(inputs.filter { changes[$0.name] != nil }, values: changes)
        draft.merge(saved) { _, new in new }
        baseline.merge(saved) { _, new in new }
        record.merge(changes) { _, new in new }
        return true
    }
}

package struct CmsListFieldBuilder {
    package let reading: Set<String>
    /// Whether it draws each item as a card of its own on a raised form.
    package var drawsCards = false
    /// Whether it shows lines of the parent form's own among its items.
    package var listsLines = false
    let make: (Binding<CmsListItems>, CmsPortalTheme, [String: CmsJSON]) -> AnyView

    func callAsFunction(_ items: Binding<CmsListItems>, _ theme: CmsPortalTheme,
                        values: @autoclosure () -> [String: CmsJSON] = [:],
                        draft: [String: CmsActionForm.Draft] = [:], computed: (String) -> String? = { _ in nil }) -> AnyView {
        make(items, theme, reading.isEmpty ? [:] : context(values(), draft: draft, computed: computed))
    }

    /// Only the explicitly named fields are visible. Lists are exposed as
    /// immutable snapshots, never bindings.
    /// A value the form works out is read as the text it comes to.
    func context(_ values: [String: CmsJSON], draft: [String: CmsActionForm.Draft],
                 computed: (String) -> String? = { _ in nil }) -> [String: CmsJSON] {
        var result = values.filter { reading.contains($0.key) }
        for name in reading {
            if case .list(let rows, _)? = draft[name] {
                result[name] = .array(rows.map(CmsJSON.object))
            } else if let text = computed(name) {
                result[name] = .string(text)
            }
        }
        return result
    }

    package init(
        reading: Set<String>,
        drawsCards: Bool = false,
        listsLines: Bool = false,
        make: @escaping (Binding<CmsListItems>, CmsPortalTheme, [String: CmsJSON]) -> AnyView
    ) {
        self.reading = reading
        self.drawsCards = drawsCards
        self.listsLines = listsLines
        self.make = make
    }
}

/// What a form that opens on its list's Add (`form.start`) does when that closes.
package struct CmsListStart {
    package let cancel: () -> Void
    package let commit: () -> Void
}

package struct CmsListStartKey: EnvironmentKey { package static var defaultValue: CmsListStart? { nil } }
package struct CmsRaisedCardsKey: EnvironmentKey { package static let defaultValue = false }
private struct CmsRaisedStepsKey: EnvironmentKey { static let defaultValue = false }
private struct CmsListShutKey: EnvironmentKey { static let defaultValue = false }
private struct CmsListOfferKey: EnvironmentKey { static var defaultValue: ((CmsNeed) -> Void)? { nil } }
private struct CmsSuggestionsApartKey: EnvironmentKey { static let defaultValue = false }
private struct CmsThemedTitleKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    package var cmsListStart: CmsListStart? {
        get { self[CmsListStartKey.self] }
        set { self[CmsListStartKey.self] = newValue }
    }
    /// The form's sections are raised cards on the page.
    package var cmsRaisedCards: Bool {
        get { self[CmsRaisedCardsKey.self] }
        set { self[CmsRaisedCardsKey.self] = newValue }
    }
    /// Those cards are a step's (`CmsPortalTheme.onRaisedSteps`).
    var cmsRaisedSteps: Bool {
        get { self[CmsRaisedStepsKey.self] }
        set { self[CmsRaisedStepsKey.self] = newValue }
    }
    /// What could be typed in this field is listed on a card of its own under the field's, not in it.
    var cmsSuggestionsApart: Bool {
        get { self[CmsSuggestionsApartKey.self] }
        set { self[CmsSuggestionsApartKey.self] = newValue }
    }
    /// Opens the paywall for a list whose own function says a plan has to open it. Nil where nothing is sold.
    var cmsListOffer: ((CmsNeed) -> Void)? {
        get { self[CmsListOfferKey.self] }
        set { self[CmsListOfferKey.self] = newValue }
    }
    /// The list is shown and not changed: a form whose `readOnly.open` leaves it out.
    var cmsListShut: Bool {
        get { self[CmsListShutKey.self] }
        set { self[CmsListShutKey.self] = newValue }
    }
    /// A page in a raised form's sheet writes its title in the site's typeface, as the form's own sheets do.
    package var cmsThemedTitle: Bool {
        get { self[CmsThemedTitleKey.self] }
        set { self[CmsThemedTitleKey.self] = newValue }
    }
}

/// A raised form's card. No `inset` leaves the content on the page.
package struct CmsRaisedCard: ViewModifier {
    static let radius: CGFloat = 10
    package let theme: CmsPortalTheme
    package var inset: CGFloat? = 16

    package func body(content: Content) -> some View {
        content
            .padding(inset ?? 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if inset != nil {
                    RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                        .fill(theme.paper)
                        .shadow(color: .black.opacity(0.09), radius: 10, y: 4)
                }
            }
    }

    package init(theme: CmsPortalTheme, inset: CGFloat? = 16) {
        self.theme = theme
        self.inset = inset
    }
}

private struct CmsListFieldsKey: EnvironmentKey {
    static let defaultValue: [String: CmsListFieldBuilder] = [:]
}

extension EnvironmentValues {
    package var cmsListFields: [String: CmsListFieldBuilder] {
        get { self[CmsListFieldsKey.self] }
        set { self[CmsListFieldsKey.self] = newValue }
    }
}

public extension View {
    /// Register an editor for a `type: list` input's `listEditor` name.
    /// Use this for lists saved as a whole. Standard field lists with
    /// `removedItems` retain the built-in editor's per-item deletion handling.
    func cmsListField<Editor: View>(_ name: String,
                                    @ViewBuilder editor: @escaping (Binding<CmsListItems>, CmsPortalTheme) -> Editor) -> some View {
        cmsListField(name, reading: []) { items, theme, _ in editor(items, theme) }
    }

    /// A host can opt into named, read-only filters such as a date range.
    /// The binding still writes only this list. Independent saves never see sibling drafts.
    func cmsListField<Editor: View>(_ name: String, reading: Set<String>,
                                    @ViewBuilder editor: @escaping (Binding<CmsListItems>, CmsPortalTheme, [String: CmsJSON]) -> Editor) -> some View {
        transformEnvironment(\.cmsListFields) { fields in
            fields[name] = CmsListFieldBuilder(reading: reading) { AnyView(editor($0, $1, $2)) }
        }
    }
}
