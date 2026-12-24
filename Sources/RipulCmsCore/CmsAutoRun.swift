import Foundation

/// A saved action a site runs by itself in its app (`portalConfig.autoRuns`, docs/architecture/cmsAutoRuns.md): to bring in
/// what somebody else has changed, say. The website's twin is cmsAutoRuns.ts, held to the same cases.
package struct CmsAutoRun: Equatable {
    package var run: String
    package var inputs: [String: CmsJSON]
    /// The least time from one run to the next, in seconds.
    package var every: TimeInterval
    /// `{ rows, empty? }` of one of the site's queries. Without one it always runs.
    package var when: CmsJSON?

    package static let minutes = 15.0
    /// It goes again while its answer says there is more to do, and no further than this: a mistake in an answer can't keep a phone at it.
    package static let rounds = 25

    package static func list(_ raw: CmsJSON?) -> [CmsAutoRun] {
        var seen = Set<String>()
        return (raw?.arrayValue ?? []).compactMap { entry in
            guard let o = entry.objectValue, let run = o.string("run"), !run.isEmpty, seen.insert(run).inserted else { return nil }
            return CmsAutoRun(run: run, inputs: o.object("inputs") ?? [:], every: max(1, o.double("every") ?? minutes) * 60, when: o["when"])
        }
    }

    /// The query its condition is about.
    package var query: String? { when?.objectValue?.string("rows") }

    /// A clock put back mustn't hold it for as long as it was put back.
    package func due(after last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        let since = now.timeIntervalSince(last)
        return since >= every || since < 0
    }

    package struct Answer: Equatable, Sendable {
        /// Pages read what it changes again only when it changed something. An answer that doesn't say has.
        package var changed: Bool
        package var more: Bool

        package init(_ result: CmsJSON?) {
            let o = result?.objectValue ?? [:]
            switch o["changed"] {
            case .number(let n)?: changed = n != 0
            case .bool(let b)?: changed = b
            default: changed = true
            }
            more = o["more"] == .bool(true)
        }
    }
}
