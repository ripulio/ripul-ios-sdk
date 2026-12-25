import Foundation
import RipulCmsCore

extension CmsApiOperationRunner {
    /// Only confirmed outcomes release a dispatched write. Local failures before
    /// dispatch and definite refusals are safe to retry.
    package func perform(_ plan: CmsOperationPlan, _ base: Row, local: Row, initial: Row, offset: Int,
                 owner: UUID, draft: Row, verify: Verify?, reading: CmsOperationState.Reading) async throws -> CmsOperationResult {
        var results = initial
        var raw = [String: Row]()
        var acknowledged = false, uncertain = false, dispatched = offset > 0
        var keepLock = false
        let requiresConfirmation = plan.steps.contains { $0.string("kind") == "confirm" }
        var confirmed = false
        var queries = Set<String>()
        var currentStepId: String?
        var currentStepKind: String?
        var currentTarget: String?
        // The connection ended it; and something may have changed that no invalidate step was reached for.
        var disconnected = false, changed = false
        do {
            for (i, step) in plan.steps.enumerated().dropFirst(offset) {
                try Task.checkCancellation()
                guard let id = step.string("id") else { throw Failure.invalidOperation }
                let stepKind = step.string("kind")
                currentStepId = id
                currentStepKind = stepKind
                currentTarget = step.string("functionSlug") ?? step.string("operationSlug")
                let scope = withSteps(base, results)
                guard try V.applies(step.object("when"), scope) else {
                    results[id] = Self.skipped
                    continue
                }
                switch stepKind {
                case "function": results[id] = try call(step, scope)
                case "http", "site":
                    let ask = try CmsOperationAsk(step, scope, local, host: host, sites: sites)
                    currentTarget = ask.target
                    let mutates = ask.mutates
                    if mutates && uncertain { throw Failure.uncertain }
                    try await state.checkOpen()
                    let previous = dispatched
                    dispatched = dispatched || mutates
                    if mutates {
                        confirmed = false
                        await state.forgetReads()
                    }
                    do {
                        let reply = try await ask.answer(from: host, state, reading)
                        if mutates { await state.forgetReads() }
                        try Task.checkCancellation()
                        try await state.checkOpen()
                        results[id] = try CmsOperationHTTP.project(ask.step, scope, raw: reply)
                        // The host reads its own backend's replies; another site's are the plan's alone.
                        if stepKind == "http" { raw[id] = reply }
                        if step.bool("marksAcknowledged") == true { acknowledged = true }
                    } catch where Self.refused(error) {
                        if mutates { await state.forgetReads() }
                        host.traces.record(.init(
                            operationSlug: plan.slug,
                            stepId: id,
                            stepKind: stepKind,
                            target: currentTarget,
                            failureCode: step.string("onRefused") == "checkpoint" ? "checkpoint" : "refused",
                            safeDetail: "Server declined \(ask.target)"
                        ))
                        if step.string("onRefused") == "checkpoint" {
                            let point = try CmsOperationCheckpoint(index: i, steps: results, fingerprint: CmsOperationCheckpoint.fingerprint(draft))
                            await state.checkpoint(owner, point)
                            dispatched = false
                            throw Failure.checkpoint
                        }
                        dispatched = previous
                        throw error
                    } catch {
                        if mutates { await state.forgetReads() }
                        if CmsOfflineError.isConnectionError(error) { disconnected = true }
                        let detail = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                        // A strictly pre-send network failure (e.g. DNS not ready yet right
                        // after Wi-Fi reconnect) means zero bytes reached the server: safe
                        // to release the write lock and let offline replay retry cleanly.
                        if mutates && CmsOfflineError.isPreSendNetworkError(error) {
                            host.traces.record(.init(
                                operationSlug: plan.slug,
                                stepId: id,
                                stepKind: stepKind,
                                target: currentTarget,
                                failureCode: "offline (\(String(describing: error)))",
                                safeDetail: String(detail.prefix(240))
                            ))
                            dispatched = previous
                            throw error
                        }
                        host.traces.record(.init(
                            operationSlug: plan.slug,
                            stepId: id,
                            stepKind: stepKind,
                            target: currentTarget,
                            failureCode: mutates ? "uncertain (\(String(describing: error)))" : String(describing: error),
                            safeDetail: String(detail.prefix(240))
                        ))
                        if !mutates { throw error }
                        if step.string("onUncertain") != "lock_and_continue" { throw Failure.uncertain }
                        results[id] = .object(["uncertain": .bool(true)])
                        uncertain = true
                    }
                case "invalidate":
                    var keys = Set<CmsOperationKey>()
                    for item in try V.objects(step["scopes"]) {
                        guard let name = item.string("cache"), let expr = item["key"] else { throw Failure.invalidOperation }
                        let key = try V.resolve(expr, scope, missing: item.bool("optional") == true)
                        if item.bool("optional") == true && (key == .null || key == .string("")) { continue }
                        keys.insert(try CmsOperationKey(name, key))
                    }
                    await state.invalidate(keys)
                    if !keys.isEmpty { host.resources.invalidateChoices() }
                    queries.formUnion(try V.strings(step["queries"]))
                    results[id] = .object(["invalidated": .bool(true)])
                case "operation":
                    guard let name = step.string("operationSlug"), let child = operations[name],
                          let params = step.object("inputs"), !child.writing || !uncertain else { throw Failure.invalidOperation }
                    // A save beside this one, such as telling somebody else of it: this one is judged without it.
                    let aside = step.bool("aside") == true
                    if aside && !(child.writing && child.fresh) { throw Failure.invalidOperation }
                    let args = try params.mapValues { try V.resolve($0, scope) }
                    do {
                        let sub = try await execute(child, inputs: args, session: base.object("session") ?? [:],
                                                    writing: child.writing, bypass: step.string("cachePolicy") == "bypass")
                        results[id] = sub.data
                        // One that starts afresh each time leaves nothing in doubt once it is done.
                        if child.writing && !aside && !child.fresh { dispatched = true; confirmed = false }
                        raw.merge(sub.raw) { _, fresh in fresh }
                    } catch {
                        try Task.checkCancellation()
                        if aside { results[id] = .object(["ok": .bool(false)]); continue }
                        // A save that starts afresh each time holds nothing once it was turned away, so the plan may go on
                        // without it. After a lost reply there is no saying what it did.
                        guard step.bool("softFail") == true, !child.writing || (child.fresh && Self.refused(error)) else {
                            let ended = host.traces.get(name)
                            changed = changed || ended?.sent == true
                            disconnected = CmsOfflineError.isConnectionError(error) || ended?.connection == true
                            throw error
                        }
                        results[id] = .object(["ok": .bool(false)])
                    }
                case "confirm":
                    let items = try V.resolve(step["collection"] ?? .null, scope, missing: true)
                    let predicate = try V.objects(step["match"])
                    let matches = try V.objects(items == .null ? nil : items).filter { try V.matches($0, predicate, scope) }
                    guard let row = matches.first, (matches.count == 1 || step.bool("unique") != true),
                          try host.confirm?(plan.slug, row, raw) != false else {
                        throw acknowledged ? Failure.unconfirmed : Failure.uncertain
                    }
                    uncertain = false
                    confirmed = true
                    keepLock = step.bool("releaseLockOnSuccess") == false
                    results[id] = .object(["confirmed": .bool(true), "matched": .object(row)])
                default: throw Failure.invalidOperation
                }
            }
            // A skipped conditional branch cannot confirm the last write.
            guard !uncertain, !dispatched || !requiresConfirmation || confirmed else {
                throw acknowledged ? Failure.unconfirmed : Failure.uncertain
            }
            let result = CmsOperationResult(data: try V.resolve(plan.output, withSteps(base, results)), raw: raw)
            try verify?(result)
            if plan.writing { await state.finish(owner, keepLock: keepLock) }
            queries.formUnion(plan.queries)
            if !queries.isEmpty {
                host.resources.invalidateChoices()
                await invalidate(queries.sorted())
            }
            return result
        } catch {
            let fnDetail = currentTarget.flatMap { host.traces.consumeFunctionError(for: $0) }
            // A refusal's words are for the person, so a trace says only that there was one. `stopped`: they are the plan's own.
            let worded = error is Refusal, stopped = worded && currentStepKind == "function"
            let fallbackDetail = worded ? "Declined, in words for the person" : fnDetail ?? (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            host.traces.record(.init(
                operationSlug: plan.slug,
                stepId: currentStepId,
                stepKind: currentStepKind,
                target: currentTarget,
                failureCode: worded ? "refused" : String(describing: error),
                safeDetail: String(fallbackDetail.prefix(240)),
                connection: !worded && disconnected,
                sent: plan.writing && (dispatched || changed)
            ))
            // What it sent may have got through, so what it was about to clear is as out of date as if it had been answered.
            if plan.writing && (dispatched || changed) { queries.formUnion(await forgetRest(of: plan, base, results)) }
            if !queries.isEmpty {
                host.resources.invalidateChoices()
                await invalidate(queries.sorted())
            }
            if !plan.writing { throw error }
            await state.finish(owner, keepLock: dispatched && !plan.fresh)
            if !dispatched || (stopped && plan.fresh) { throw error }
            // Turned away part of the way: what went before that is saved, and there is nothing in doubt.
            if plan.fresh && Self.refused(error) { throw Failure.checkpoint }
            throw acknowledged ? Failure.unconfirmed : Failure.uncertain
        }
    }

    /// Clears what the invalidate steps this run never reached would have, as far as it is known what they name. The pages to read again.
    private func forgetRest(of plan: CmsOperationPlan, _ base: Row, _ results: Row) async -> Set<String> {
        let scope = withSteps(base, results)
        var keys = Set<CmsOperationKey>(), queries = Set(plan.queries)
        for step in plan.steps where step.string("kind") == "invalidate" && results[step.string("id") ?? ""] == nil {
            for item in (try? V.objects(step["scopes"])) ?? [] {
                guard let name = item.string("cache"), let expr = item["key"], let key = try? V.resolve(expr, scope, missing: true),
                      let known = try? CmsOperationKey(name, key) else { continue }
                keys.insert(known)
            }
            queries.formUnion((try? V.strings(step["queries"])) ?? [])
        }
        await state.invalidate(keys)
        return queries
    }
}

/// What a step asks, and of whom: the site's own backend, or another site.
package enum CmsOperationAsk {
    case backend(CmsApiOperationRunner.Request, step: CmsApiRow)
    case site(CmsSiteAsk, step: CmsApiRow)

    package init(_ step: CmsApiRow, _ scope: CmsApiRow, _ local: CmsApiRow, host: CmsApiOperationRunner.Host,
                 sites: [String: CmsSiteAsk.Site]) throws {
        if step.string("kind") == "site" {
            self = .site(try CmsSiteAsk(step, scope, sites: sites), step: CmsSiteAsk.reply(step))
        } else {
            self = .backend(try CmsOperationHTTP.request(step, scope, local, origin: host.origin), step: step)
        }
    }

    /// The step as its answer is read.
    package var step: CmsApiRow {
        switch self { case .backend(_, let step), .site(_, let step): return step }
    }

    package var mutates: Bool {
        switch self {
        case .backend(let request, _): return request.method != "GET"
        case .site(let ask, _): return ask.writes
        }
    }

    /// What a trace may say of it: whom and what for, never a value.
    package var target: String {
        switch self {
        case .backend(let request, _): return "\(request.method) \(request.path)"
        case .site(let ask, let step): return "\(step.string("site") ?? "site") \(ask.slug)"
        }
    }

    /// Reads alike, at once or nearly, are one read, where the plan may share them.
    package func answer(from host: CmsApiOperationRunner.Host, _ state: CmsOperationState,
                        _ reading: CmsOperationState.Reading) async throws -> CmsApiRow {
        switch self {
        case .backend(let request, _):
            guard reading != .own, !mutates, request.body == nil else { return try await host.send(request) }
            return try await state.readRequest(request, fresh: reading == .fresh, clock: host.clock, send: host.send)
        case .site(let ask, _):
            guard reading != .own, !mutates else { return try await host.askSite(ask) }
            return try await state.readSite(ask, fresh: reading == .fresh, clock: host.clock, send: host.askSite)
        }
    }
}
