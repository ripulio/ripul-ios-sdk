import Foundation
import CoreGraphics

/// Pure layout helpers for `CmsAgGridBlockView` — separated so fixed-height
/// containment, fallback scroll height, and auto table-view toggle rules are
/// directly unit-testable.
enum CmsAgGridLayout {
    /// Explicit vertical height authored on the block's frame (`frame.size == "fixed"`).
    /// When non-nil, `CmsBlockFrameModifier` already wraps the block in a fixed
    /// height; the grid must fill that container rather than imposing a larger
    /// hardcoded inner scroll height (which previously caused upward/downward overflow).
    static func fixedFrameHeight(of frame: CmsBlockFrame?) -> CGFloat? {
        guard frame?.size == "fixed" else { return nil }
        return CmsCss.points(frame?.fixedValue)
    }

    /// Inner scroll height when the block does NOT have a fixed outer frame.
    /// Returns `nil` when bounded by a fixed outer frame so the inner scroll view
    /// flexes cleanly to `fixedFrameHeight - toolbar - grandTotal`.
    static func effectiveScrollHeight(frame: CmsBlockFrame?, props: [String: CmsJSON]) -> CGFloat? {
        if fixedFrameHeight(of: frame) != nil { return nil }
        return CmsCss.points(props.string("height")) ?? 400
    }

    /// Whether the toolbar should offer the `List | Table` segmented toggle.
    /// Respects an explicit `nativeViewToggle: true`, and also auto-enables for
    /// `nativePresentation: "auto"` tables with more than 3 visible columns
    /// (unless the author explicitly curated `nativeColumns` or locked the
    /// presentation to `"list"`, `"cards"`, or `"grid"`).
    static func showsViewToggle(props: [String: CmsJSON], visibleColumnCount: Int) -> Bool {
        if props.bool("nativeViewToggle") == true { return true }
        let authored = props.string("nativePresentation") ?? "auto"
        let hasCuratedColumns = !(props.string("nativeColumns") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return authored == "auto" && !hasCuratedColumns && visibleColumnCount > 3
    }
}

/// Pure editing helpers for `CmsAgGridBlockView` — derives native form inputs,
/// starting values, titles, role gates, and SQL/action mutation payloads from
/// `CmsMutationDef` + `CmsTableDef` + grid column definitions.
enum CmsAgGridEditing {
    struct ColumnSpec: Equatable {
        var key: String
        var valueFrom: String
        var label: String
        var visible: Bool
        var format: String?
    }

    /// Whether the current viewer may run a grid edit/insert/delete mutation.
    static func canEdit(
        table: CmsTableDef?,
        mutation: CmsMutationDef?,
        membership: CmsPortalMembership?,
        isSiteScoped: Bool,
        readOnlyReason: String?
    ) -> Bool {
        guard readOnlyReason == nil, let mutation else { return false }
        guard isSiteScoped else { return true }
        if let required = mutation.requiredRoles, !required.isEmpty {
            guard membership?.isMember == true, let role = membership?.role else { return false }
            if role != "owner" && role != "admin" && !required.contains(role) { return false }
        }
        if let editRoles = table?.editRoles, !editRoles.isEmpty {
            guard membership?.isMember == true, let role = membership?.role else { return false }
            if role != "owner" && role != "admin" && !editRoles.contains(role) { return false }
        }
        return true
    }

    /// Resolves the row-delete mutation slug when row deletion is enabled.
    /// Mirrors web `AgGridBlock.tsx`: explicit `deleteMutationSlug` first, else
    /// `<tableSlug>_delete` when `enableRowDelete` is true.
    static func resolveDeleteMutationSlug(
        props: [String: CmsJSON],
        mutations: [String: CmsMutationDef]
    ) -> String? {
        guard props.bool("enableRowDelete") == true else { return nil }
        let explicit = props.string("deleteMutationSlug")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !explicit.isEmpty, mutations[explicit] != nil { return explicit }
        let tableSlug = props.string("tableSlug")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !tableSlug.isEmpty {
            let inferred = "\(tableSlug)_delete"
            if mutations[inferred] != nil { return inferred }
        }
        return nil
    }

    /// Extracts resolved (non-token) `insertDefaults` rules from grid props.
    static func resolvedInsertDefaults(from raw: CmsJSON?) -> [(column: String, value: String, locked: Bool)] {
        guard case .array(let list)? = raw else { return [] }
        var out: [(String, String, Bool)] = []
        for entry in list {
            guard let obj = entry.objectValue,
                  let col = obj.string("column"), !col.isEmpty,
                  let val = obj.string("value"), !val.isEmpty else { continue }
            // Skip unresolved `@query.column` binding tokens.
            if val.contains("@") && val.range(of: #"@[a-zA-Z_]\w*\.[a-zA-Z_]\w*"#, options: .regularExpression) != nil {
                continue
            }
            out.append((col, val, obj.bool("lock") ?? false))
        }
        return out
    }

    /// Derives the native form inputs for editing an existing row or adding a new row.
    static func formInputs(
        mutation: CmsMutationDef,
        table: CmsTableDef?,
        columns: [ColumnSpec],
        row: [String: CmsJSON],
        isInsert: Bool,
        insertDefaults: CmsJSON? = nil
    ) -> [CmsActionInputDef] {
        if let declared = mutation.action?.inputs, !declared.isEmpty {
            return declared
        }
        let tableCols = Dictionary((table?.columns ?? []).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let pkSet = Set(table?.primaryKey ?? ["id"])
        let boundBySources = Set(mutation.paramSources?.keys.map { $0 } ?? [])
        let lockedDefaults = Set(resolvedInsertDefaults(from: insertDefaults).filter(\.locked).map(\.column))
        let gridColsByName = Dictionary(columns.map { ($0.valueFrom, $0) }, uniquingKeysWith: { first, _ in first })
        let gridColsByKey = Dictionary(columns.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })

        let rawCandidates: [String]
        if let sqlParams = mutation.sqlParams, !sqlParams.isEmpty {
            rawCandidates = sqlParams
        } else if let table {
            rawCandidates = table.columns.map(\.name)
        } else {
            rawCandidates = columns.filter(\.visible).map(\.valueFrom)
        }

        let editableNames = rawCandidates.filter { name in
            if boundBySources.contains(name) { return false }
            if pkSet.contains(name) { return false }
            if let col = tableCols[name] {
                if col.immutable == true || col.managed == true { return false }
                if isInsert && col.generate != nil { return false }
            }
            if isInsert && lockedDefaults.contains(name) { return false }
            // Skip explicitly hidden grid columns when editing an existing row.
            if !isInsert, let gc = gridColsByKey[name] ?? gridColsByName[name], !gc.visible { return false }
            return true
        }

        // Order visible grid columns first (matching table presentation), then any extra editable SQL params.
        var ordered: [String] = []
        var seen = Set<String>()
        for col in columns where col.visible {
            let match = editableNames.contains(col.key) ? col.key : (editableNames.contains(col.valueFrom) ? col.valueFrom : nil)
            if let match, seen.insert(match).inserted {
                ordered.append(match)
            }
        }
        for name in editableNames where seen.insert(name).inserted {
            ordered.append(name)
        }

        // For single-value key/value tables (e.g. reward settings: label / value / help),
        // surface the row's own `help` text as the field description when it isn't editable.
        let singleRowHelp: String? = (!isInsert && ordered.count == 1)
            ? (row.string("help") ?? row.string("description"))?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        return ordered.map { name in
            let tc = tableCols[name]
            let gc = gridColsByKey[name] ?? gridColsByName[name]
            let label = gc?.label ?? tc?.label ?? CmsRecordCardsBlockView.humanize(name)
            let type = inferInputType(name: name, tableColumn: tc, rowValue: row[name])
            let desc = (singleRowHelp?.isEmpty == false ? singleRowHelp : nil) ?? tc?.description
            let isRequired: Bool
            if let tc {
                isRequired = tc.nullable == false && tc.defaultValue == nil
            } else {
                isRequired = false
            }
            return CmsActionInputDef(
                name: name,
                label: label,
                description: desc,
                type: type,
                required: isRequired,
                nullable: tc?.nullable ?? !isRequired,
                options: tc?.options,
                validation: tc?.validation,
                conditional: tc?.conditional
            )
        }
    }

    /// Initial values to seed the native edit or add form.
    static func initialValues(
        for inputs: [CmsActionInputDef],
        row: [String: CmsJSON],
        table: CmsTableDef?,
        isInsert: Bool,
        insertDefaults: CmsJSON? = nil
    ) -> [String: CmsJSON] {
        var values: [String: CmsJSON] = [:]
        if isInsert {
            let tableCols = Dictionary((table?.columns ?? []).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            for input in inputs {
                if let rawDefault = tableCols[input.name]?.defaultValue {
                    values[input.name] = cleanSqlDefault(rawDefault, type: input.type)
                }
            }
            for rule in resolvedInsertDefaults(from: insertDefaults) {
                values[rule.column] = .string(rule.value)
            }
        } else {
            for input in inputs {
                if let v = row[input.name], v != .null {
                    if input.type == "date", let s = v.stringValue, s.count >= 10 {
                        values[input.name] = .string(String(s.prefix(10)))
                    } else {
                        values[input.name] = v
                    }
                }
            }
        }
        return values
    }

    /// Human-friendly sheet title for editing or adding a row.
    static func sheetTitle(
        mutation: CmsMutationDef,
        table: CmsTableDef?,
        columns: [ColumnSpec],
        row: [String: CmsJSON],
        isInsert: Bool
    ) -> String {
        if isInsert {
            if let name = mutation.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
            if let tableName = table?.name, !tableName.isEmpty { return "Add \(tableName)" }
            return "Add record"
        }
        if let first = columns.first(where: \.visible),
           let raw = row[first.valueFrom]?.displayString.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, raw.count <= 44 {
            return raw
        }
        if let name = mutation.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return "Edit record"
    }

    /// Builds the final typed parameter map sent to `runtime.runMutation`,
    /// ensuring every `@param` referenced by the SQL mutation is bound (pulling
    /// non-edited keys like `id` from `row`, and binding `null` for absent
    /// optional parameters so D1 never fails with parameter-count mismatches).
    static func buildSaveParams(
        mutation: CmsMutationDef,
        inputs: [CmsActionInputDef],
        submitted: [String: CmsJSON],
        row: [String: CmsJSON],
        isInsert: Bool,
        insertDefaults: CmsJSON? = nil
    ) -> [String: CmsJSON] {
        var out = submitted
        let boundBySources = Set(mutation.paramSources?.keys.map { $0 } ?? [])
        let defaults = resolvedInsertDefaults(from: insertDefaults)
        let defaultByCol = Dictionary(defaults.map { ($0.column, $0) }, uniquingKeysWith: { _, latest in latest })

        // Apply locked insert defaults unconditionally, and unlocked defaults when missing/blank.
        if isInsert {
            for rule in defaults {
                if rule.locked || isMissingOrBlankParam(out[rule.column]) {
                    out[rule.column] = CmsParameterKinds.typedParam(rule.value, type: "string")
                }
            }
        }

        // Bind any remaining SQL @params not in `submitted` and not resolved by `paramSources`.
        for name in mutation.sqlParams ?? [] {
            if boundBySources.contains(name) { continue }
            if out[name] != nil { continue }
            if !isInsert, let existing = row[name], existing != .null {
                out[name] = CmsParameterKinds.typedParam(existing.displayString, type: "string")
            } else if isInsert, let rule = defaultByCol[name] {
                out[name] = CmsParameterKinds.typedParam(rule.value, type: "string")
            } else {
                out[name] = .object(["value": .null, "type": .string("string")])
            }
        }

        return out
    }

    /// Builds typed parameters for deleting a row.
    static func buildDeleteParams(mutation: CmsMutationDef, row: [String: CmsJSON]) -> [String: CmsJSON] {
        var out: [String: CmsJSON] = [:]
        if let sqlParams = mutation.sqlParams, !sqlParams.isEmpty {
            let boundBySources = Set(mutation.paramSources?.keys.map { $0 } ?? [])
            for name in sqlParams where !boundBySources.contains(name) {
                if let v = row[name], v != .null {
                    out[name] = CmsParameterKinds.typedParam(v.displayString, type: "string")
                } else {
                    out[name] = .object(["value": .null, "type": .string("string")])
                }
            }
            return out
        }
        for (key, value) in row {
            switch value {
            case .object, .array, .null: continue
            default:
                let text = value.displayString.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    out[key] = CmsParameterKinds.typedParam(text, type: "string")
                }
            }
        }
        return out
    }

    // MARK: - Private helpers

    private static func inferInputType(name: String, tableColumn: CmsTableColumnDef?, rowValue: CmsJSON?) -> String {
        if let rawType = tableColumn?.type?.lowercased() {
            switch rawType {
            case "integer", "int": return "integer"
            case "float", "real", "double", "number", "numeric", "decimal": return "float"
            case "boolean", "bool": return "boolean"
            case "date": return "date"
            case "timestamp", "datetime": return "timestamp"
            default: return "string"
            }
        }
        let lower = name.lowercased()
        if lower == "date" || lower.hasSuffix("_date") || lower.hasSuffix("_night") || lower.hasSuffix("_on") {
            return "date"
        }
        if case .bool = rowValue { return "boolean" }
        if case .number(let n) = rowValue {
            return floor(n) == n ? "integer" : "float"
        }
        return "string"
    }

    private static func cleanSqlDefault(_ raw: CmsJSON, type: String) -> CmsJSON {
        guard case .string(let s) = raw else { return raw }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2, trimmed.hasPrefix("'"), trimmed.hasSuffix("'") {
            return .string(String(trimmed.dropFirst().dropLast()))
        }
        if type == "boolean" {
            if trimmed == "1" || trimmed.lowercased() == "true" { return .bool(true) }
            if trimmed == "0" || trimmed.lowercased() == "false" { return .bool(false) }
        }
        return .string(trimmed)
    }

    private static func isMissingOrBlankParam(_ param: CmsJSON?) -> Bool {
        guard let param else { return true }
        if let obj = param.objectValue {
            guard let v = obj["value"], v != .null else { return true }
            return v.displayString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return param == .null || param.displayString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
