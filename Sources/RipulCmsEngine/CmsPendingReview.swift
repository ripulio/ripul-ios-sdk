import Foundation
import RipulCmsCore

/// A pending record uses the existing editor, but closing it can move the
/// record out of the collection. A successful close is a keyed acknowledgement,
/// never a fabricated copy of the now-inaccessible record.
package struct CmsPendingReview {
    package typealias V = CmsOperationValues
    package typealias Row = CmsApiRow

    package struct Action {
        package let operation: String
        package let inputs: Row
        package let label: String
        package let confirmation: String
    }
    package let formSlug: String
    package let save: Action
    package let undo: Action?
    package let delete: Action?

    package var operations: [String] { [save, undo, delete].compactMap { $0?.operation } }

    package init(_ json: CmsJSON, keys: [String], local: Set<String>, update: Row, restore: Row,
         plans: [String: CmsOperationPlan]) throws {
        guard let spec = json.objectValue, let form = spec.string("formSlug"), V.name(form),
              let final = spec["save"], let updateName = update.string("operationSlug"),
              let modify = plans[updateName], let lock = modify.lock,
              let restoreName = restore.string("operationSlug"), plans[restoreName]?.lock == lock
        else { throw CmsApiFailure.invalidOperation }
        func action(_ raw: CmsJSON) throws -> Action {
            // Use the same lock and record key for every transition. An
            // uncertain reply must also block an alternative action on reopen.
            guard let map = raw.objectValue, let name = map.string("operationSlug"),
                  name != updateName, name != restoreName, let plan = plans[name],
                  plan.writing, plan.lock == lock, let inputs = map.object("inputs"),
                  Set(inputs.keys) == Set(plan.inputs.keys),
                  !plan.inputs.values.contains(where: { $0.bool("private") == true }),
                  let label = map.string("label"), (1...80).contains(label.count),
                  let message = map.string("confirmation"), (1...512).contains(message.count)
            else { throw CmsApiFailure.invalidOperation }
            let writes = plan.steps.filter { $0.string("kind") == "http" && $0.string("method") != "GET" }
            guard writes.count == 1, let write = writes.first, write["when"] == nil,
                  write["successPath"] != nil, write["onRefused"] == nil,
                  !plan.steps.contains(where: { $0.string("kind") == "operation" &&
                      plans[$0.string("operationSlug") ?? ""]?.writing == true })
            else { throw CmsApiFailure.invalidOperation }
            try V.refs(.object(lock)) { path in
                if path.first == "input" {
                    guard path.count >= 2, let value = inputs[path[1]],
                          value == update.object("inputs")?[path[1]],
                          value == restore.object("inputs")?[path[1]] else { throw CmsApiFailure.invalidOperation }
                }
            }
            var bound = Set<String>()
            try V.refs(.object(inputs)) { path in
                guard path.count >= 2, ["key", "current", "session"].contains(path[0]),
                      !local.contains(path[1]) else { throw CmsApiFailure.invalidOperation }
                if path[0] == "key" { bound.insert(path[1]) }
            }
            try V.check(bound == Set(keys))
            return Action(operation: name, inputs: inputs, label: label, confirmation: message)
        }
        formSlug = form
        save = try action(final)
        undo = try spec["undo"].map(action)
        delete = try spec["delete"].map(action)
        try V.check(Set(operations).count == operations.count)
    }
}
