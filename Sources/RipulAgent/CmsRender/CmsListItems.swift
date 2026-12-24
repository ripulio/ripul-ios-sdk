import Foundation

/// How an item of a form's list reads: the web's `itemTemplate`, `itemPreviewTemplate` and `itemComputed`.
extension CmsFormValues {
    /// An item's row: the list's sentence, else its `itemLabel`, else its visible fields joined.
    public static func itemWords(_ list: CmsActionInputDef, item: [String: CmsJSON]) -> String {
        let fields = list.fields ?? []
        if let template = list.itemTemplate, !template.isEmpty {
            let sentence = itemSentence(template, item: item, fields: fields)
            if !sentence.isEmpty { return sentence }
        }
        return itemText(list.itemLabel, item: item, fields: fields)
    }

    /// The web's `listItemSentence`: `{field}` is a choice's label or the value, a `[[…]]` part is left out while a
    /// slot in it is blank, and a field its `showWhen` keeps out says nothing. Blank with nothing filled in.
    public static func itemSentence(_ template: String, item: [String: CmsJSON], fields: [CmsActionInputDef]) -> String {
        let hidden = CmsFormSteps.hidden(fields, values: item)
        func slot(_ name: String) -> String {
            guard !hidden.contains(name), let raw = item[name], raw != .null else { return "" }
            let text = CmsCards.text(raw)
            if let choice = fields.first(where: { $0.name == name })?.options?.choices.first(where: { $0.value == text }) {
                return (choice.label ?? choice.value).trimmingCharacters(in: .whitespaces)
            }
            let plain = text.trimmingCharacters(in: .whitespaces)
            guard plain.range(of: #"^-?\d+(\.\d+)?$"#, options: .regularExpression) != nil, let n = Double(plain) else { return text }
            return CmsActionForm.numberString((n * 100).rounded() / 100)
        }
        var anyFilled = false
        func fill(_ part: String) -> (text: String, blank: Bool) {
            var blank = false
            let text = CmsFormText.fill(part) { name, _ in
                let t = slot(name)
                if t.isEmpty { blank = true } else { anyFilled = true }
                return t
            }
            return (text, blank)
        }
        var whole = "", rest = Substring(template)
        while let open = rest.range(of: "[["), let close = rest.range(of: "]]", range: open.upperBound..<rest.endIndex) {
            let part = fill(String(rest[open.upperBound..<close.lowerBound]))
            whole += rest[..<open.lowerBound] + (part.blank ? "" : part.text)
            rest = rest[close.upperBound...]
        }
        let out = fill(whole + rest).text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+([,.])"#, with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return anyFilled ? out : ""
    }

    /// What stands at an item's end (`itemPreviewTemplate`), over the form's values, the item's own and its
    /// `itemComputed`.
    public static func itemEnd(_ list: CmsActionInputDef, item: [String: CmsJSON], inputs: [CmsActionInputDef],
                               draft: [String: CmsActionForm.Draft]) -> String? {
        guard let template = list.itemPreviewTemplate, !template.isEmpty else { return nil }
        let fields = list.fields ?? [], own = Set(fields.map(\.name))
        let values = CmsFormValues(inputs: inputs.filter { !own.contains($0.name) } + fields,
                                   computed: (list.itemComputed ?? [:]).sorted { $0.key < $1.key }.map { CmsComputedDef(name: $0.key, expr: $0.value) },
                                   draft: draft.merging(CmsActionForm.draft(fields, values: item)) { $1 })
        let text = values.fill(template).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// An item after its form: a field left blank goes, and what the form doesn't draw stays as it came.
    static func item(_ item: [String: CmsJSON], saved values: [String: CmsJSON], fields: [CmsActionInputDef]) -> [String: CmsJSON] {
        var out = item
        for field in fields where field.hidden != true { out[field.name] = values[field.name] }
        return out
    }
}
