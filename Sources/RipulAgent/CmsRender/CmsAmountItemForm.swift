import Foundation

extension CmsAmountList {
    /// The rate is in minor units per unit of quantity. Keep both inputs and
    /// round the product once, including on receipt validation after reopening.
    struct UnitPrice: Equatable {
        let quantity: Double
        let rate: Double
        let minorUnits: Int

        init?(_ row: Row) {
            guard let count = row.double("quantity"), let price = row.double("unitRateMinor"),
                  count.isFinite, price.isFinite, count > 0, price > 0,
                  var q = Decimal(string: String(count), locale: Locale(identifier: "en_US_POSIX")),
                  var r = Decimal(string: String(price), locale: Locale(identifier: "en_US_POSIX")) else { return nil }
            var product = Decimal(), rounded = Decimal()
            guard NSDecimalMultiply(&product, &q, &r, .plain) == .noError else { return nil }
            NSDecimalRound(&rounded, &product, 0, .plain)
            guard let units = Int32(exactly: NSDecimalNumber(decimal: rounded).doubleValue), units > 0 else { return nil }
            quantity = count
            rate = price
            minorUnits = Int(units)
        }
    }

    /// Resolve through the same whitelist as Add. Hiding a menu item must
    /// never prevent editing a line that was already on the receipt.
    func editOption(_ kind: String, menu raw: CmsJSON?, calculation: Calculation?) -> Option? {
        for item in menu(raw, calculation: calculation) ?? [] {
            switch item {
            case .option(let option) where option.id == kind: return option
            case .group(_, _, let options):
                if let option = options.first(where: { $0.id == kind }) { return option }
            default: break
            }
        }
        return options.first { $0.id == kind }
    }

    /// Read the definition only. This sheet cannot run its source mutation
    /// or replace the parent receipt with arbitrary fields from a form.
    func localForm(_ option: Option, definitions: [String: CmsMutationDef], editing old: Item?) -> ItemForm? {
        let definition = option.itemForm.flatMap { definitions[$0]?.action }
        let inputs: [CmsActionInputDef]
        var form: CmsFormDef
        if let definition, let layout = definition.form, let fields = definition.inputs,
           Self.supports(fields, measured: old?.pricing != nil, manual: old != nil && old?.pricing == nil),
           layout.steps.isEmpty, definition.enabled != false {
            form = layout
            inputs = fields
        } else if old?.pricing != nil {
            // A removed/renamed form must not silently discard the operands.
            inputs = [.init(name: "quantity", label: "Quantity", type: "float", required: true),
                      .init(name: "unitRateMinor", label: "Rate (minor units)", type: "float", required: true),
                      .init(name: "name", label: "Description", type: "string")]
            form = .init(title: option.title, sections: [.init(items: inputs.map { .input($0.name) })], style: "cards")
            form.stepButtonPlacement = "pinned"
        } else { return nil }

        form.title = form.title ?? option.title
        form.submitLabel = old == nil ? (form.submitLabel ?? "Add") : "Save"
        var initial: Row = [:]
        if let old {
            if old.name != option.defaultName { initial["name"] = .string(old.name) }
            if let pricing = old.pricing {
                initial["quantity"] = .number(pricing.quantity)
                initial["unitRateMinor"] = .number(pricing.rate)
                initial["manual"] = .bool(false)
            } else {
                initial["amount"] = .number(Double(old.minorUnits) / 100)
                initial["manual"] = .bool(true)
            }
        }
        let id = old?.id ?? UUID().uuidString
        let supportsAmount = inputs.contains { $0.name == "amount" }
        let supportsQuantity = inputs.contains { $0.name == "quantity" }
        let defaultName = inputs.contains { $0.name == "name" } ? option.defaultName : (old?.name ?? option.defaultName)
        func makeLine(_ values: Row) -> Item? {
            let text = values.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = text.isEmpty ? defaultName : text
            if let amount = values.double("amount") {
                guard supportsAmount, values.bool("manual") != false, values.double("quantity") == nil,
                      values.double("unitRateMinor") == nil,
                      let units = Self.minorUnits(CmsActionForm.numberString(amount),
                                                  locale: Locale(identifier: "en_US_POSIX")) else { return nil }
                return Item(id: id, kind: option.id, name: name, minorUnits: units)
            }
            guard supportsQuantity, values.bool("manual") != true, let pricing = UnitPrice(values) else { return nil }
            return Item(id: id, kind: option.id, name: name, minorUnits: pricing.minorUnits, pricing: pricing)
        }
        return ItemForm(form: form, inputs: inputs, values: initial, feedback: { values in
            guard let line = makeLine(values) else {
                return .init(canSave: false, message: values["amount"] != nil
                    ? "Enter a positive amount with up to two decimal places."
                    : "Use a positive quantity and rate for a payable amount.")
            }
            let total = CmsFormText.show(number: Double(line.minorUnits) / 100, format: "#,##0.00")
            return .init(canSave: true, message: symbol + total)
        }, save: { values in
            guard let line = makeLine(values) else { throw Problem.invalid }
            return line.row
        })
    }

    /// A form can collect an amount, a quantity and rate, or switch between
    /// those two with a manual toggle and the usual showWhen rules.
    private static func supports(_ inputs: [CmsActionInputDef], measured: Bool, manual: Bool) -> Bool {
        let allowed = ["name": "string", "quantity": "float", "unitRateMinor": "float",
                       "manual": "boolean", "amount": "float"]
        let keys = Set(inputs.map(\.name))
        guard keys.count == inputs.count, inputs.allSatisfy({
            allowed[$0.name] == $0.type && $0.fromComputed == nil && $0.optionsQuery == nil
                && $0.suggestionsQuery == nil && $0.attachments == nil
        }) else { return false }
        let pair = keys.contains("quantity"), amount = keys.contains("amount")
        return (pair || amount) && pair == keys.contains("unitRateMinor")
            && keys.contains("manual") == (pair && amount)
            && (!measured || pair) && (!manual || amount)
    }
}
