import Foundation
import RipulCmsCore

/// The few reads of an operations library that a Home Screen widget needs, and the parts of the
/// person's session they use (their jobs, say): what it asks the site's backend with while the
/// app is closed (docs/plans/cms-ios-widgets.md). It can't write, and holds no credential
/// (`CmsReadAccess`).
public struct CmsReadPack: Codable, Equatable {
    package var origin: String
    package var functions: [CmsFunctionDef]
    package var operations: [CmsJSON]
    package var projections: [String: CmsJSON]
    package var session: [String: CmsJSON]
    /// Other sites the reads ask (nil in a pack from before they could).
    package var sites: [String: CmsJSON]?

    /// The reads it holds.
    package var slugs: Set<String> { Set(operations.compactMap { $0.objectValue?.string("slug") }) }
}

extension CmsApiOperationRunner {
    /// The named reads with all they lean on. One this library hasn't got is left out; nil
    /// when that leaves none.
    public func pack(_ reads: [String]) -> CmsReadPack? {
        var plans = [String: CmsOperationPlan](), code = Set<String>(), used = Set<String>(), asked = Set<String>()
        func take(_ name: String) {
            guard plans[name] == nil, let plan = operations[name], !plan.writing, plan.origins.contains(host.origin) else { return }
            plans[name] = plan
            for step in plan.steps {
                if let slug = step.string("functionSlug") { code.insert(slug) }
                if let slug = step.string("operationSlug") { take(slug) }
                if let site = step.string("site") { asked.insert(site) }
            }
            try? V.refs(plan.source) { path in
                if path.count > 1, path[0] == "session" { used.insert(path[1]) }
            }
        }
        reads.forEach(take)
        guard !plans.isEmpty else { return nil }
        return CmsReadPack(
            origin: host.origin,
            functions: code.sorted().compactMap { functions[$0] }.map {
                CmsFunctionDef(id: $0.slug, slug: $0.slug, name: $0.slug, inputs: $0.inputs, resultType: $0.resultType, code: $0.code)
            },
            operations: plans.keys.sorted().compactMap { plans[$0]?.source },
            projections: projections.filter { code.contains($0.key) }.mapValues(\.source),
            session: host.session.filter { used.contains($0.key) },
            sites: asked.isEmpty ? nil : sites.filter { asked.contains($0.key) }.mapValues(\.json))
    }

    /// Reads with a pack. `send` asks the site's backend as the person the pack was made for.
    public init(pack: CmsReadPack, send: @escaping Send) throws {
        try self.init(functions: pack.functions, apiOperations: pack.operations, recordEditSessions: [], catalog: .expanded,
                      host: Host(origin: pack.origin, session: pack.session, send: send))
        try V.check(!operations.values.contains { $0.writing })
        sites = try (pack.sites ?? [:]).mapValues(CmsSiteAsk.Site.init)
        try checkSites()
        for (name, spec) in pack.projections {
            guard let function = functions[name] else { throw Failure.invalidOperation }
            projections[name] = try CmsOperationProjection(spec, function)
        }
    }

    /// One of a pack's reads, with no parameters: its rows.
    package func rows(_ read: String) async throws -> [Row] {
        let reply = try await run(read, inputs: ["values": .object([:]), "state": .object([:]), "newId": .string("widget")], writing: false)
        guard let row = reply.objectValue, row["error"] == nil, case .array(let rows)? = row["rows"] else { throw Failure.invalidReply }
        return rows.compactMap(\.objectValue)
    }
}
