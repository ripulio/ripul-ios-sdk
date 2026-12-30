import RipulCmsCore
import SwiftUI

extension CmsActionForm {
    /// The inputs that need what this person's plan doesn't have (`needs`).
    static func locked(_ inputs: [CmsActionInputDef], answer: (CmsNeed) -> CmsSubscriptions.Answer) -> Set<String> {
        Set(inputs.filter { input in CmsNeed(input.needs).map { answer($0) == .no } == true }.map(\.name))
    }

    /// Whether a record has anything in a field: not blank, not off (as text too, for a yes or no), not an empty list.
    static func holds(_ input: CmsActionInputDef, _ value: CmsJSON?) -> Bool {
        if input.type == "boolean" { return CmsSubscriptions.isOn(value) }
        switch value {
        case nil, .null?, .bool(false)?: return false
        case .string(let s)?: return !s.isEmpty
        case .array(let list)?: return !list.isEmpty
        default: return true
        }
    }
}

extension CmsRuntime {
    /// What a choice needs that this person's plan doesn't have (`optionsQuery.needs`), by its own row.
    func lacking(_ query: CmsActionOptionsQuery, _ row: [String: CmsJSON]) -> CmsNeed? {
        guard let need = CmsNeed(query.needs), let selling,
              selling.answer(need, granted: need.grantedBy.flatMap { CmsPrimitives.rowValue(row, $0) }) == .no else { return nil }
        return need
    }

    /// A list's choices, with the input's own mark on each that their plan doesn't have.
    func marked(_ options: [CmsFormChoice], of input: CmsActionInputDef) -> [CmsFormChoice] {
        guard let query = input.optionsQuery, query.needs != nil else { return options }
        return options.map { option in
            guard !option.row.isEmpty, lacking(query, option.row) != nil else { return option }
            var option = option
            option.mark = input.unavailable?.objectValue ?? [:]
            return option
        }
    }
}

/// The mark beside something a plan has to open: its symbol, or its words when it has none.
struct CmsLockMark: View {
    let label: String?
    let symbol: String?
    let theme: CmsPortalTheme
    /// Read out, where nothing else beside it says so.
    var speaks = false

    var body: some View {
        if let symbol = CmsButtonMenu.symbolName(symbol) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(theme.warning, in: Circle())
                .accessibilityHidden(!speaks)
                .accessibilityLabel(label ?? "")
        } else if let label {
            Text(label).font(theme.font(.caption, weight: .medium)).foregroundStyle(theme.textSecondary)
        }
    }
}

/// A choice's name, with the mark beside it on one that this person's plan doesn't have.
struct CmsChoiceName<Name: View>: View {
    let mark: [String: CmsJSON]?
    let theme: CmsPortalTheme
    @ViewBuilder let name: Name

    var body: some View {
        if let mark {
            HStack(spacing: 6) {
                name
                CmsLockMark(label: mark.string("label"), symbol: mark.string("symbol"), theme: theme, speaks: true)
            }
        } else {
            name
        }
    }
}

/// A form's field that this person's plan doesn't have: its name, the mark that says so, and a tap that opens the paywall.
/// Under a field that shows what it holds, the mark alone.
struct CmsLockedField: View {
    let name: String
    var showsName = true
    let mark: [String: CmsJSON]?
    let theme: CmsPortalTheme
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                if showsName { Text(name).font(theme.lettered(.formLabel, theme.font(.body))).foregroundStyle(theme.formLabel(theme.textSecondary)) }
                CmsLockMark(label: mark?.string("label"), symbol: mark?.string("symbol"), theme: theme)
                if !showsName, mark?.string("symbol") != nil, let words = mark?.string("label") {
                    Text(words).font(theme.font(.footnote)).foregroundStyle(theme.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel([name, mark?.string("label")].compactMap { $0 }.joined(separator: ", "))
    }
}
