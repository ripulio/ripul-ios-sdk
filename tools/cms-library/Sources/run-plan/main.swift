import Foundation
@testable import RipulAgentCore
@testable import RipulCmsUI
import RipulCmsCore
@testable import RipulCmsEngine

// run-plan <site.json> <case.json>: run one operation of a library with the app's own runner, on made-up replies. Nothing is sent anywhere.
// case: {origin, slug, now, session, inputs, replies:[{method, path (prefix), reply}]}. Prints each request, then the answer or the failure's trace.
let args = CommandLine.arguments
guard args.count == 3 else {
    print("usage: run-plan <site.json> <case.json>")
    exit(2)
}
struct Reply: Decodable { struct Site: Decodable { struct Cms: Decodable { let functions: [CmsFunctionDef]; let apiOperations, recordEditSessions: [CmsJSON]? }; let cms: Cms }; let config: Site }
let cms = try JSONDecoder().decode(Reply.self, from: Data(contentsOf: URL(fileURLWithPath: args[1]))).config.cms
let run = try JSONDecoder().decode(CmsJSON.self, from: Data(contentsOf: URL(fileURLWithPath: args[2]))).objectValue!
guard let origin = run.string("origin") else { fatalError("The case names no origin.") }
let clock = ISO8601DateFormatter().date(from: run.string("now") ?? "") ?? Date()
var replies = (run["replies"]?.arrayValue ?? []).compactMap(\.objectValue)
func text(_ value: CmsJSON) -> String {
    let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "?"
}
let host = CmsApiOperationRunner.Host(origin: origin, session: run.object("session") ?? [:], clock: { clock }) { request in
    print(request.method, request.path, request.query.isEmpty ? "" : "\(request.query)", request.body.map { text(.object($0)) } ?? "")
    guard let i = replies.firstIndex(where: { $0.string("method") ?? "GET" == request.method && request.path.hasPrefix($0.string("path") ?? "?") }) else {
        print("  no reply for it"); throw CmsApiOperationRunner.Failure.refused
    }
    let reply = replies.remove(at: i)
    if reply.string("refuse") != nil { throw CmsApiOperationRunner.Failure.refused }
    return reply.object("reply") ?? [:]
}
let library = try CmsApiOperationRunner(siteFunctions: cms.functions, apiOperations: cms.apiOperations, recordEditSessions: cms.recordEditSessions, host: host)
let slug = run.string("slug")!
let writing = library.operations[slug]?.writing ?? false
do { print("ANSWER", text(try await library.run(slug, inputs: run.object("inputs") ?? [:], writing: writing))) }
catch { print("FAILED", error, library.lastFailureTrace(for: slug).map { "\($0)" } ?? "") }
