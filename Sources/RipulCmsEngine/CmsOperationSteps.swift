import Foundation
import RipulCmsCore

extension CmsApiOperationRunner {
    /// Only confirmed outcomes release a dispatched write. Local failures before
    /// dispatch and definite refusals are safe to retry.
    package func perform(_ plan: CmsOperationPlan, _ base: Row, local: Row, initial: Row, offset: Int,
                 owner: UUID, draft: Row, verify: Verify?, joinReads: Bool) async throws -> CmsOperationResult {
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
                case "http":
                    let request = try CmsOperationHTTP.request(step, scope, local, origin: host.origin)
                    currentTarget = "\(request.method) \(request.path)"
                    let mutates = request.method != "GET"
                    if mutates && uncertain { throw Failure.uncertain }
                    try await state.checkOpen()
                    let previous = dispatched
                    dispatched = dispatched || mutates
                    if mutates { confirmed = false }
                    do {
                        let reply: Row
                        if joinReads, !mutates, request.body == nil {
                            reply = try await state.readRequest(request, send: host.send)
                        } else {
                            reply = try await host.send(request)
                        }
                        try Task.checkCancellation()
                        try await state.checkOpen()
                        results[id] = try CmsOperationHTTP.project(step, scope, raw: reply)
                        raw[id] = reply
                        if step.bool("marksAcknowledged") == true { acknowledged = true }
                    } catch where Self.refused(error) {
                        host.traces.record(.init(
                            operationSlug: plan.slug,
                            stepId: id,
                            stepKind: "http",
                            target: currentTarget,
                            failureCode: step.string("onRefused") == "checkpoint" ? "checkpoint" : "refused",
                            safeDetail: "Server declined \(request.method) \(request.path)"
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
                        let detail = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                        // A strictly pre-send network failure (e.g. DNS not ready yet right
                        // after Wi-Fi reconnect) means zero bytes reached the server: safe
                        // to release the write lock and let offline replay retry cleanly.
                        if mutates && CmsOfflineError.isPreSendNetworkError(error) {
                            host.traces.record(.init(
                                operationSlug: plan.slug,
                                stepId: id,
                                stepKind: "http",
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
                            stepKind: "http",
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
                    let args = try params.mapValues { try V.resolve($0, scope) }
                    do {
                        let sub = try await execute(child, inputs: args, session: base.object("session") ?? [:],
                                                    writing: child.writing, bypass: step.string("cachePolicy") == "bypass")
                        results[id] = sub.data
                        if child.writing { dispatched = true; confirmed = false }
                        raw.merge(sub.raw) { _, fresh in fresh }
                    } catch {
                        if child.writing || step.bool("softFail") != true { throw error }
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
            let fallbackDetail = fnDetail ?? (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            host.traces.record(.init(
                operationSlug: plan.slug,
                stepId: currentStepId,
                stepKind: currentStepKind,
                target: currentTarget,
                failureCode: String(describing: error),
                safeDetail: String(fallbackDetail.prefix(240))
            ))
            if !queries.isEmpty {
                host.resources.invalidateChoices()
                await invalidate(queries.sorted())
            }
            if !plan.writing { throw error }
            await state.finish(owner, keepLock: dispatched)
            if !dispatched { throw error }
            throw acknowledged ? Failure.unconfirmed : Failure.uncertain
        }
    }
}
