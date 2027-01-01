import Foundation

/// A section that edits an independent part of an existing record. The form
/// still describes each input once, including the normal inline fallback.
public struct CmsChoicePageSpec: Codable, Equatable {
    public var title: String
    public var subtitle: String?
    public var mutationSlug: String
    public var keys: [String]
    public var summaries: [String: String]?
    public var explanations: [String: String]?

    public init(title: String, subtitle: String? = nil, mutationSlug: String, keys: [String],
                summaries: [String: String]? = nil, explanations: [String: String]? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.mutationSlug = mutationSlug
        self.keys = keys
        self.summaries = summaries
        self.explanations = explanations
    }
}

struct CmsChoicePage {
    typealias Draft = [String: CmsActionForm.Draft]
    let spec: CmsChoicePageSpec
    let selector: CmsActionInputDef
    let inputs: [CmsActionInputDef]
    let saveInputs: [CmsActionInputDef]
    let recordKeys: [String: CmsJSON]

    /// Require a self-contained section and a matching save contract. A
    /// partial rollout must never hide fields or send the whole outer draft.
    init?(_ section: CmsFormDef.Section, inputs all: [CmsActionInputDef],
          record: [String: CmsJSON], mutations: [String: CmsMutationDef]) {
        guard let spec = section.choicePage, !section.collapsible,
              !spec.title.isEmpty, !spec.keys.isEmpty,
              let save = mutations[spec.mutationSlug], save.action?.enabled == true,
              save.confirmMessage?.isEmpty != false, let fields = save.action?.inputs else { return nil }
        let inputs = section.items.compactMap { item -> CmsActionInputDef? in
            guard case .input(let name) = item else { return nil }
            return all.first { $0.name == name }
        }
        guard inputs.count == section.items.count, let selector = inputs.first,
              selector.choiceStyle == "list", selector.isRequired, selector.showWhen == nil,
              let options = selector.options?.choices, !options.isEmpty,
              Set(options.map(\.value)).count == options.count else { return nil }

        var names = Set<String>()
        for input in inputs {
            let control = CmsActionForm.control(for: input)
            guard input.hidden != true, input.fromComputed == nil, input.optionsQuery == nil,
                  input.conditional == nil, input.after == nil,
                  control == .choice || (control == .date && input.isRequired),
                  input.name == selector.name || input.showWhen.map({ names.contains($0.input) }) == true,
                  names.insert(input.name).inserted,
                  fields.contains(where: { $0.name == input.name && $0.type == input.type
                      && $0.showWhen == input.showWhen && $0.isRequired == input.isRequired }) else { return nil }
        }
        guard names.isDisjoint(with: spec.keys), Set(spec.keys).count == spec.keys.count,
              Set(fields.map(\.name)) == names.union(spec.keys),
              fields.count == names.count + spec.keys.count,
              spec.keys.allSatisfy({ key in all.contains { $0.name == key } }),
              fields.filter({ spec.keys.contains($0.name) && $0.isRequired }).allSatisfy({
                  !(record[$0.name]?.displayString ?? "").isEmpty
              }) else { return nil }
        self.spec = spec
        self.selector = selector
        self.inputs = inputs
        self.saveInputs = fields
        self.recordKeys = record.filter { spec.keys.contains($0.key) }
    }

    func editing(_ option: CmsColumnChoice, from parent: Draft) -> Draft {
        var copy = parent.filter { key, _ in inputs.contains { $0.name == key } }
        copy[selector.name] = .text(option.value)
        return copy
    }

    func visible(_ draft: Draft) -> [CmsActionInputDef] {
        let values = CmsActionForm.showValues(inputs, draft: draft)
        let hidden = CmsFormSteps.hidden(inputs, values: values)
        return inputs.filter { !hidden.contains($0.name) }
    }

    /// What was chosen, in the summary's words. Where everything asked for is answered and the summary names something that isn't ("{day_of_month}" of a
    /// payday on the month's last day), the last choice made says it.
    func text(_ draft: Draft, explanation: Bool = false) -> String? {
        let fields = visible(draft)
        var labels = CmsActionForm.showValues(fields, draft: draft)
        guard let key = labels[selector.name]?.displayString, !key.isEmpty else { return nil }
        for field in fields {
            if let value = labels[field.name]?.displayString,
               let option = field.options?.choices.first(where: { $0.value == value }) {
                labels[field.name] = .string(option.label ?? value)
            }
        }
        let template = (explanation ? spec.explanations : spec.summaries)?[key]
        if let template {
            let filled = CmsFormSteps.fill(template, values: labels)
            if filled.missing.isEmpty { return filled.value.displayString }
        }
        guard !explanation else { return nil }
        let isAnswered = fields.allSatisfy { labels[$0.name]?.displayString.isEmpty == false }
        let last = template != nil && isAnswered ? fields.last { $0.options?.choices.isEmpty == false } : nil
        return labels[last?.name ?? selector.name]?.displayString
    }

    func validated(_ draft: Draft) -> CmsActionForm.Validation {
        let keys = CmsActionForm.draft(saveInputs.filter { spec.keys.contains($0.name) }, values: recordKeys)
        return CmsActionForm.validate(saveInputs, draft: keys.merging(draft) { saved, _ in saved })
    }

    /// Update only the saved portion of the baseline. Back still prompts for
    /// other edits and a later outer Save cannot restore the previous choice.
    func apply(_ saved: Draft, draft: inout Draft, baseline: inout Draft, record: inout [String: CmsJSON]) {
        let values = validated(saved).values
        for field in inputs {
            draft[field.name] = saved[field.name]
            baseline[field.name] = saved[field.name]
            record[field.name] = values[field.name]
        }
    }
}
