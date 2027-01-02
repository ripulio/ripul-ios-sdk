import SwiftUI

/// Site-defined list inputs use the same draft, validation and save path as
/// host-supplied inputs. The site can describe child forms and transformations
/// but never receives a binding, URLSession or callback to a mutation.
package struct CmsListEditorLibrary {
    package typealias Row = [String: CmsJSON]
    typealias V = CmsOperationValues

    package struct Problem: LocalizedError {
        let message: String
        package var errorDescription: String? { message }
        package init(_ message: String = "Check the item and try again.") { self.message = message }
    }

    package struct Program {
        let definition: CmsFunctionDef

        init(definition: CmsFunctionDef) throws {
            guard CmsFunctionRunner.validateDefinition(definition) == nil, definition.resultType == "string",
                  definition.inputs.count == 2,
                  definition.inputs.contains(where: { $0.name == "action" && $0.type == "string" }),
                  definition.inputs.contains(where: { $0.name == "data" && $0.type == "json" })
            else { throw Problem() }
            self.definition = definition
        }

        package func call(_ action: String, _ payload: Row) throws -> Row {
            let args: Row = ["action": .string(action), "data": .object(payload)]
            guard case .success(.string(let json)) = CmsFunctionRunner.evaluateRawSync(definition, namedInputs: args),
                  let result = try? JSONDecoder().decode(Row.self, from: Data(json.utf8)) else { throw Problem() } // main-thread-ok: one small answer, for a tap
            if let error = result.string("error") { throw Problem(error) }
            return result
        }
    }

    package struct Child: Decodable {
        package let form: CmsFormDef
        package let inputs: [CmsActionInputDef]
        package let values: Row
        let bounds: [String: [CmsJSON]]?

        func limits() throws -> [String: ClosedRange<Date>] {
            try (bounds ?? [:]).mapValues { pair in
                guard pair.count == 2, let a = V.instant(pair[0]), let b = V.instant(pair[1]), a <= b
                else { throw Problem() }
                return a...b
            }
        }
    }

    package struct Session {
        let program: Program
        let payload: Row
        package let child: Child
        package let bounds: [String: ClosedRange<Date>]

        package init(program: Program, context: Row, items: CmsListItems, item: Row?, selection: Row) throws {
            try Self.checkIDs(items)
            if let item, !items.contains(item) { throw Problem() }
            self.program = program
            payload = ["context": .object(context), "items": .array(items.map(CmsJSON.object)),
                       "item": item.map(CmsJSON.object) ?? .null, "selection": .object(selection)]
            let spec = try program.call("open", payload)
            child = try JSONDecoder().decode(Child.self, from: JSONEncoder().encode(spec)) // main-thread-ok: one small form, when a person opens it
            let names = Set(child.inputs.map(\.name))
            guard !names.isEmpty, names.count == child.inputs.count, !names.contains(""),
                  Set(child.bounds?.keys.map { $0 } ?? []).isSubset(of: names),
                  child.form.editSessionSlug == nil, child.form.presets == nil,
                  child.inputs.allSatisfy({ $0.listEditor == nil && $0.optionsQuery == nil && $0.listSave == nil
                      && $0.suggestionsQuery == nil && $0.attachments == nil && $0.fields == nil })
            else { throw Problem() }
            bounds = try child.limits()
        }

        func commit(_ values: Row) throws -> (rows: CmsListItems, message: String?) {
            var input = payload
            input["values"] = .object(values)
            let reply = try program.call("commit", input)
            let rows = try V.objects(reply["rows"])
            guard !rows.isEmpty else { throw Problem() }
            if let original = payload.object("item") {
                guard rows.count == 1, let id = original["id"], id != .null, rows[0]["id"] == id
                else { throw Problem("This item changed. Reopen it and try again.") }
            } else {
                guard rows.allSatisfy({ $0["id"] == nil }) else { throw Problem() }
            }
            return (rows, reply.string("message"))
        }

        package func feedback(_ values: Row) -> CmsActionForm.LocalFeedback {
            do { return .init(canSave: true, message: try commit(values).message) }
            catch { return .init(canSave: false, message: error.localizedDescription) }
        }

        /// Assign identities locally only after the whole edit is valid.
        package func applying(_ values: Row, to current: CmsListItems, context: Row) throws -> CmsListItems {
            guard payload["context"] == .object(context),
                  payload["items"] == .array(current.map(CmsJSON.object)) else { throw Problem("Reopen the changed list.") }
            var result = current
            let changes = try commit(values).rows
            if let original = payload.object("item") {
                guard let i = current.firstIndex(of: original) else { throw Problem() }
                result[i] = changes[0]
            } else {
                result += changes.map { row in
                    var inserted = row
                    inserted["id"] = .string(UUID().uuidString)
                    return inserted
                }
            }
            try Self.checkIDs(result)
            return result
        }

        package static func checkIDs(_ items: CmsListItems) throws {
            var ids = Set<String>()
            for row in items {
                guard let id = row.string("id"), !id.isEmpty, ids.insert(id).inserted else { throw Problem() }
            }
        }
    }

    /// What may be done with a whole list, and why not, as its function's `state` says. Without one, everything.
    package struct Access {
        package var notice: String?
        /// What a plan has to open before anything is added or changed here: Add is there with the editor's mark, and it and the rows lead to
        /// the offer. Said beside a `notice`, which is for an app that can't show an offer.
        package var needs: CmsNeed?
        package var add = true, edit = true, delete = true

        package init(_ said: Row?, offers: Bool) {
            guard let said else { return }
            notice = said.string("notice")
            needs = offers ? CmsNeed(said["needs"]) : nil
            add = said.bool("canAdd") ?? true
            edit = said.bool("canEdit") ?? true
            delete = said.bool("canDelete") ?? true
        }

        /// Nothing at all: the app lacks what the editor requires.
        package static let none: Access = { var access = Access(nil, offers: false); (access.add, access.edit, access.delete) = (false, false, false); return access }()
    }

    package struct Definition {
        package let name: String
        package let reading: Set<String>
        package let program: Program
        package let style: Style
        package let capability: String?
        /// The mark on Add while the site's `state` names a plan that has to open the list (`needs`): `{ label, symbol, image }`.
        package let unavailable: Row?
        /// The parent's input that holds the currency sign, when each record has its own.
        private var symbolFrom: String?
        /// The parent's values that hold lines of its own to show among the list's.
        private var linesFrom: [String] = []
        package var listsLines: Bool { !linesFrom.isEmpty }

        package enum Style {
            case amounts(CmsAmountList, CmsAmountList.Option)
            case collection(add: String, page: String?, action: String?)
        }

        init(_ row: Row, functions: [String: CmsFunctionDef]) throws {
            guard let name = row.string("name"), !name.isEmpty,
                  let slug = row.string("function"), let function = functions[slug] else { throw Problem() }
            self.name = name
            capability = row.string("requires")
            unavailable = row.object("unavailable")
            symbolFrom = row.string("symbolFrom")
            linesFrom = row["linesFrom"] == nil ? [] : try V.strings(row["linesFrom"])
            reading = Set(try V.strings(row["reading"])).union(linesFrom)
            program = try Program(definition: function)
            switch row.string("kind") {
            case "amounts":
                func option(_ o: Row) throws -> CmsAmountList.Option {
                    guard let id = o.string("id"), !id.isEmpty, let title = o.string("title"), !title.isEmpty
                    else { throw Problem() }
                    let presentation: CmsAmountList.Option.Presentation
                    switch o.string("presentation") {
                    case "named": presentation = .named
                    case "sheet": presentation = .sheet
                    case nil, "amount": presentation = .amount
                    default: throw Problem()
                    }
                    return .init(id, title: title, symbol: o.string("symbol") ?? "", presentation: presentation,
                                 defaultName: o.string("defaultName"), detail: o.string("detail"))
                }
                let options = try V.objects(row["options"]).map(option)
                let menu = try V.objects(row["menuOptions"]).map(option)
                let calculated = try option(row.object("calculated") ?? [:])
                let ids = (options + menu + [calculated]).map(\.id)
                guard !options.isEmpty, Set(ids).count == ids.count, let currency = row.string("symbol"),
                      let title = row.string("editTitle") else { throw Problem() }
                var list = CmsAmountList(options: options, editTitle: title, symbol: currency, menuOptions: menu)
                list.addition = CmsAmountAddition(row["addition"])
                style = .amounts(list, calculated)
            case "collection":
                let page = row.string("page"), action = row.string("action")
                guard let label = row.string("add"), !label.isEmpty, (page == nil) == (action == nil)
                else { throw Problem() }
                style = .collection(add: label, page: page, action: action)
            default: throw Problem()
            }
        }

        /// The list as it stands in this parent form, its amounts in that record's currency.
        package func amounts(_ spec: CmsAmountList, context: Row) -> CmsAmountList {
            guard let symbolFrom, let symbol = context.string(symbolFrom), !symbol.isEmpty else { return spec }
            var list = CmsAmountList(options: spec.flatOptions, editTitle: spec.editTitle, symbol: symbol,
                                     menuOptions: Array(spec.options.dropFirst(spec.flatOptions.count)))
            list.addition = spec.addition
            return list
        }

        /// The parent's own lines, and what is left for the editor's function. The lines can change while an item is
        /// open, as a sum the form works out comes in, and that is no change to what the item is made from.
        package func lines(_ context: Row) -> (lines: [CmsAmountList.Line]?, context: Row) {
            guard !linesFrom.isEmpty else { return (nil, context) }
            let lines = linesFrom.flatMap { CmsActionForm.listValue(context[$0] ?? .null) }.compactMap(CmsAmountList.Line.init)
            return (lines, context.filter { !linesFrom.contains($0.key) })
        }

        package func calculator(_ option: CmsAmountList.Option, context: Row) -> CmsAmountList.Calculation {
            .init(option: option, context: context, price: { rows in
                let reply = try program.call("price", ["context": .object(context), "items": .array(rows.map(CmsJSON.object))])
                return try V.objects(reply["rows"])
            }, accented: { item in
                let reply = try? program.call("detail", ["item": .object(item), "context": .object(context)])
                return (reply?.string("detail") ?? "", reply?.string("accent"))
            }, editor: { item, rows in
                guard let session = try? Session(program: program, context: context, items: rows, item: item, selection: [:])
                else { return nil }
                let id = UUID().uuidString
                return .init(form: session.child.form, inputs: session.child.inputs, values: session.child.values,
                             timestampBounds: session.bounds, feedback: session.feedback) { draft in
                    let rows = try session.commit(draft).rows
                    guard rows.count == 1 else { throw Problem() }
                    var row = rows[0]
                    if item == nil { row["id"] = .string(id) }
                    return row
                }
            })
        }
    }

    package let editors: [Definition]
    /// The site itself, when an editor picks from one of its pages, so that page opens with nothing to wait for.
    package private(set) var site: CmsReadySite?

    init(functions: [CmsFunctionDef]) throws {
        var map = [String: CmsFunctionDef]()
        for f in functions {
            guard map.updateValue(f, forKey: f.slug) == nil else { throw Problem() }
        }
        guard let index = map["list_editors"] else { throw Problem() }
        let config = try Program(definition: index).call("index", [:])
        guard config.double("schemaVersion") == 1 else { throw Problem() }
        editors = try V.objects(config["editors"]).map { try Definition($0, functions: map) }
        guard !editors.isEmpty, Set(editors.map(\.name)).count == editors.count else { throw Problem() }
    }

    package init(config: Data, siteID: String, visitorSiteKey: String = "") throws {
        struct Site: Decodable {
            struct Library: Decodable { let functions: [CmsFunctionDef] }
            let cmsDefinitionId: String
            let cms: Library
        }
        let site = try JSONDecoder().decode(Site.self, from: config) // main-thread-ok: CmsConfiguredListEditors reads it in a detached task
        guard site.cmsDefinitionId == siteID else { throw Problem() }
        try self.init(functions: site.cms.functions)
        let picks = editors.contains { if case .collection(_, .some, _) = $0.style { return true } else { return false } }
        if picks { self.site = try? CmsReadySite(config: config, id: siteID, key: visitorSiteKey) }
    }
}
