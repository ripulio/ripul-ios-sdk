import Combine
import OSLog
import SwiftUI

/// Runs what a site runs by itself (`portalConfig.autoRuns`): as its app opens or comes back, as another tab is opened, as
/// somebody signs in and as its condition comes true, and never sooner than the site says. Nothing here asks on a clock.
@MainActor
final class CmsAutoRunner {
    private(set) var runs = [CmsAutoRun]()
    private var last = [String: Date]()
    private(set) var going: Task<Void, Never>?
    private static let log = Logger(subsystem: "io.ripul.sdk", category: "autoRuns")

    func follow(_ raw: CmsJSON?) { runs = CmsAutoRun.list(raw) }

    /// Somebody else, or nobody: what ran for the last person says nothing of this one.
    func forget() {
        going?.cancel()
        going = nil
        last = [:]
    }

    func look(_ runtime: CmsRuntime, settling: UInt64 = 500_000_000, now: @escaping () -> Date = Date.init) {
        guard going == nil, !runtime.client.keepsNothing, runs.contains(where: { $0.due(after: last[$0.run], now: now()) }) else { return }
        going = Task { @MainActor [weak self, weak runtime] in
            // Several of the things this waits on often happen together.
            try? await Task.sleep(nanoseconds: settling)
            await runtime?.client.launchSession?.opened()
            for run in self?.runs ?? [] {
                guard !Task.isCancelled, let self, let runtime else { return }
                guard run.due(after: last[run.run], now: now()), await Self.stands(run, runtime), !Task.isCancelled else { continue }
                last[run.run] = now()
                await Self.go(run, runtime)
            }
            if !Task.isCancelled { self?.going = nil }
        }
    }

    /// Nobody pressed it, so it runs only on rows that say so: not on none yet, nor on ones that couldn't be read.
    private static func stands(_ run: CmsAutoRun, _ runtime: CmsRuntime) async -> Bool {
        guard let query = run.query else { return true }
        if runtime.rowsShown(query) == nil {
            runtime.ensureLoaded(query)
            await runtime.rows(query, differFrom: nil, limit: 20, orFails: true)
        }
        guard let rows = runtime.rowsShown(query) else { return false }
        return CmsPrimitives.holds(run.when, row: nil, rows: { _ in .ready(rows) }) == true
    }

    /// A round at a time, so a save of the person's own has its turn between two.
    private static func go(_ run: CmsAutoRun, _ runtime: CmsRuntime) async {
        var changed = false, rounds = 0
        for _ in 0..<CmsAutoRun.rounds {
            guard !Task.isCancelled, let answer = await runtime.runUnasked(run.run, params: run.inputs) else { break }
            changed = changed || answer.changed
            rounds += 1
            if !answer.more { break }
        }
        log.notice("[CMS] \(run.run, privacy: .public) ran by itself, \(rounds) time(s), and changed \(changed ? "something" : "nothing", privacy: .public)")
        if changed { for query in runtime.mutationDefs[run.run]?.invalidateQueries ?? [] { runtime.invalidate(query) } }
    }
}

#if os(iOS)
/// On `CmsAppView`. `tab`: the one on show.
struct CmsAutoRunSync: ViewModifier {
    let runtime: CmsRuntime
    let tab: String?
    @Environment(\.scenePhase) private var scenePhase
    @State private var runner = CmsAutoRunner()

    func body(content: Content) -> some View {
        content
            .onReceive(runtime.autoRuns) { raw in
                runner.follow(raw)
                look()
            }
            .onReceive(runtime.queriesDidChange) { slug in if runner.runs.contains(where: { $0.query == slug }) { look() } }
            .onChange(of: runtime.signInGeneration) { _ in
                runner.forget()
                look()
            }
            .onChange(of: scenePhase) { _ in look() }
            .onChange(of: tab) { _ in look() }
            .onDisappear { runner.forget() }
    }

    private func look() { if scenePhase == .active { runner.look(runtime) } }
}
#endif
