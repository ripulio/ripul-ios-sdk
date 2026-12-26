import Foundation
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsEngine

// library-check <site.json> <origin> [<origin> …]: whether the app would open this operations library, for each origin.
// The app keeps the library it had, without a word, when a new one is refused; this says which plan is at fault.
let arguments = CommandLine.arguments
guard arguments.count > 2 else {
    print("usage: library-check <site.json, as /v1/site-key/validate answers it> <origin> [<origin> …]")
    exit(2)
}
let origins = Array(arguments.dropFirst(2))
struct Site: Decodable {
    struct Definition: Decodable {
        let functions: [CmsFunctionDef]
        let apiOperations, recordEditSessions: [CmsJSON]?
    }
    let cms: Definition
}
struct Reply: Decodable { let config: Site }
let data = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
let site: Site
if let reply = try? JSONDecoder().decode(Reply.self, from: data) { site = reply.config }
else { site = try JSONDecoder().decode(Site.self, from: data) }
print("functions", site.cms.functions.count)
var bad = false
for origin in origins {
    do {
        _ = try CmsApiOperationRunner(siteFunctions: site.cms.functions, apiOperations: site.cms.apiOperations,
                                      recordEditSessions: site.cms.recordEditSessions, origin: origin)
        print(origin, "opens")
    } catch { bad = true; print(origin, "REFUSED:", error) }
}
// Which plan: build every one by itself, the way the library does.
if bad {
    let origin = origins[0]
    let bare = try CmsApiOperationRunner(functions: site.cms.functions, origin: origin) { _ in [:] }
    let registry = Dictionary(uniqueKeysWithValues: site.cms.functions.map { ($0.slug, $0) })
    var plans = [String: CmsOperationPlan]()
    func load(_ slug: String) throws {
        let index = try bare.evaluate(slug, inputs: ["origin": .string(origin), "key": .string("index")])
        for name in try CmsOperationValues.strings(index.objectValue?["apiOperations"]) {
            do {
                let spec = try bare.evaluate(slug, inputs: ["origin": .string(origin), "key": .string(name)])
                plans[name] = try CmsOperationPlan(spec, functions: registry)
            } catch {
                print("  plan", slug, name, error)
                switch CmsFunctionRunner.evaluateRawSync(registry[slug]!, namedInputs: ["origin": .string(origin), "key": .string(name)]) {
                case .success(let value): print("    the function answers", value.stringValue?.utf8.count ?? -1, "bytes")
                case .failure(let why): print("    the function fails:", why.message)
                }
            }
        }
        for (name, spec) in index.objectValue?.object("projections") ?? [:] {
            do { _ = try CmsOperationProjection(spec, registry[name]!) } catch { print("  projection", name, error) }
        }
        for name in try CmsOperationValues.strings(index.objectValue?["recordEditSessions"]) {
            do {
                let spec = try bare.evaluate(slug, inputs: ["origin": .string(origin), "key": .string(name)])
                if spec.objectValue?["privateReceipt"] == nil { _ = try CmsEditDefinition(spec, plans: plans, functions: registry) }
            } catch { print("  session", slug, name, error) }
        }
        for name in try CmsOperationValues.strings(index.objectValue?["imports"]) { try load(name) }
    }
    do { try load("api_operations_v2") } catch { print("  load", error) }
    print("  plans read", plans.count)
    func depth(_ plan: CmsOperationPlan, _ stack: [String]) {
        if stack.count > 3 || stack.contains(plan.slug) { print("  too deep:", (stack + [plan.slug]).joined(separator: " > ")); return }
        for step in plan.steps where step.string("kind") == "operation" {
            let name = step.string("operationSlug") ?? "?"
            guard let child = plans[name] else { print("  no child", plan.slug, name); continue }
            if !plan.writing && child.writing { print("  a read calls a write", plan.slug, name) }
            let given = Set((step.object("inputs") ?? [:]).keys)
            if !given.isSubset(of: child.inputs.keys) { print("  extra inputs", plan.slug, name, given.subtracting(child.inputs.keys)) }
            depth(child, stack + [plan.slug])
        }
    }
    for plan in plans.values { depth(plan, []) }
}
exit(bad ? 1 : 0)
