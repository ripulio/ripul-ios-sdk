import Foundation
import OSLog
import RipulCmsCore

/// Reads a widget's rows again with the app closed, by the reads the app left and as the person
/// signed in there. Whatever goes wrong, the widget keeps what it had.
package actor CmsWidgetRefresher {
    package static let shared = CmsWidgetRefresher()

    /// The widget's latest rows, and when to ask again: nil for that where asking is no use.
    package typealias Latest = (snapshot: CmsWidgetSnapshot?, next: Date?)

    /// About hourly, a little spread so that phones don't all ask at once.
    static let every: TimeInterval = 3600
    /// Sooner after one that failed. If that fails too it waits its hour, since iOS allows a
    /// widget only so many refreshes a day.
    static let retry: TimeInterval = 900
    private static let logger = Logger(subsystem: "io.ripul.widgets", category: "timeline")

    /// iOS asks for each copy of a widget, and for one widget after another. The copies wait for
    /// one answer, and the widgets share their reads: a month of shifts is read once.
    private var asking: [String: Task<Latest, Never>] = [:]
    private var library: (reads: CmsWidgetReads, access: CmsReadAccess, runner: CmsApiOperationRunner, at: Date)?
    /// Whom the backend has turned away. Noted at the call itself: a read that carries on past a
    /// call that fails says only that it failed.
    private var turnedAway: CmsReadAccess?

    package init() {}

    package func latest(_ slug: String, placed: Bool, appGroup: String, siteId: String) async -> Latest {
        guard let store = CmsWidgetStore(appGroup: appGroup, siteId: siteId) else { return (nil, nil) }
        return await latest(slug, placed: placed, store: store) { CmsReadAccess.load(appGroup: appGroup, siteId: siteId) }
            refused: { CmsReadAccess.remove(appGroup: appGroup, siteId: siteId) }
    }

    func latest(_ slug: String, placed: Bool, store: CmsWidgetStore, now: Date = Date(), send: CmsApiOperationRunner.Send? = nil,
                access: @escaping () -> CmsReadAccess?, refused: @escaping () -> Void) async -> Latest {
        if placed { store.leave(.placed, slug, at: now) }
        if let task = asking[slug] { return await task.value }
        let had = store.read(slug)
        guard let reads = store.load(CmsWidgetReads.self, CmsWidgetReads.file), reads.version == CmsWidgetReads.currentVersion,
              reads.widgets[slug] != nil, let person = access() else { return (had, nil) }
        if had != nil, let asked = store.notes(.asked)[slug], asked <= now, now < asked.addingTimeInterval(Self.every) {
            return (had, asked.addingTimeInterval(Self.every))
        }
        store.leave(.asked, slug, at: now)
        let task = Task { () -> Latest in
            // The app may leave newer rows while this one asks, or the person may sign out there.
            // Then these are not the ones to keep.
            func overtaken() -> Bool { store.notes(.asked)[slug].map { abs($0.timeIntervalSince(now)) > 0.001 } ?? true }
            let next = now.addingTimeInterval(Self.every + .random(in: 0...600))
            do {
                let fresh = try await reads.snapshot(slug, from: runner(reads, person, now, send ?? person.send))
                if overtaken() { return (store.read(slug), next) }
                guard let fresh else { return (had, nil) }
                store.drop(.failed, slug)
                let changed = try store.write(fresh, slug: slug)
                Self.logger.notice("[CMS widget] \(slug, privacy: .public) read its own rows: \(changed ? "changed" : "the same", privacy: .public)")
                return (fresh, next)
            } catch {
                Self.logger.error("[CMS widget] \(slug, privacy: .public) couldn't read its own rows: \(String(describing: error), privacy: .public)")
                if overtaken() { return (store.read(slug), next) }
                if turnedAway == person {
                    // Signed in somewhere else since. The app says when there is someone here again.
                    if access() == person { refused() }
                    return (had, nil)
                }
                let wait = store.notes(.failed)[slug] == nil ? Self.retry : Self.every
                store.leave(.failed, slug, at: now)
                store.leave(.asked, slug, at: now.addingTimeInterval(wait - Self.every))
                return (had, now.addingTimeInterval(wait))
            }
        }
        asking[slug] = task
        defer { asking[slug] = nil }
        return await task.value
    }

    private func runner(_ reads: CmsWidgetReads, _ access: CmsReadAccess, _ now: Date, _ send: @escaping CmsApiOperationRunner.Send) throws -> CmsApiOperationRunner {
        if let library, library.reads == reads, library.access == access, abs(now.timeIntervalSince(library.at)) < 30 { return library.runner }
        turnedAway = nil
        let runner = try CmsApiOperationRunner(pack: reads.pack) { request in
            do { return try await send(request) } catch {
                if error is CmsReadAccess.Refused { await self.turnAway(access) }
                throw error
            }
        }
        library = (reads, access, runner, now)
        // It is a few MB, of the thirty or so an extension may have.
        Task { try? await Task.sleep(nanoseconds: 30_000_000_000); self.forget(now) }
        return runner
    }

    private func turnAway(_ access: CmsReadAccess) { turnedAway = access }

    private func forget(_ at: Date) { if library?.at == at { library = nil } }
}
