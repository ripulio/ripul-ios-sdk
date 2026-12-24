import Foundation
import Combine

public struct CmsRangeBatchSpec: Codable, Equatable {
    public var parentFields: [String]
    public var availability: String
    public var submit: String
    public var reconcile: String
}

struct CmsRangeRequest: Equatable {
    let spec: CmsRangeBatchSpec
    let parents: CmsApiRow
    let from: String
    let to: String
    let days: Set<String>

    init?(_ spec: CmsRangeBatchSpec, values: CmsApiRow, month: Date, rows: CmsListItems) {
        guard !spec.parentFields.isEmpty, Set(spec.parentFields).count == spec.parentFields.count else { return nil }
        var context = CmsApiRow()
        for key in spec.parentFields {
            guard let value = values[key], let text = try? CmsOperationValues.scalar(value),
                  !text.isEmpty else { return nil }
            context[key] = value
        }
        let calendar = Calendar(identifier: .gregorian)
        guard let interval = calendar.dateInterval(of: .month, for: month) else { return nil }
        self.spec = spec
        parents = context
        from = CmsDatePredicate.iso(interval.start)
        to = CmsDatePredicate.iso(interval.end)
        days = Set(rows.flatMap { CmsDateSets.value(itemField: nil, $0["days"]) })
    }

    var inputs: CmsApiRow {
        ["parents": .object(parents), "from": .string(from), "to": .string(to),
         "days": .array(days.sorted().map(CmsJSON.string))]
    }

    func children(_ rows: CmsListItems) throws -> [Child] {
        guard CmsTimeRanges.firstOverlap(rows) == nil else { throw CmsApiFailure.invalidInput }
        var result = [Child]()
        for (index, row) in rows.enumerated() {
            let dates = CmsDateSets.value(itemField: nil, row["days"])
            guard !dates.isEmpty else { throw CmsApiFailure.invalidInput }
            for day in dates.sorted() {
                guard CmsTimeRanges.interval(day: day, row: row) != nil else { throw CmsApiFailure.invalidInput }
                var item = row
                item["days"] = .array([.string(day)])
                let identity: CmsApiRow = ["operation": .string(spec.submit), "parents": .object(parents),
                                           "item": .object(item)]
                let key = try CmsOperationCheckpoint.fingerprint(identity).map { String(format: "%02x", $0) }.joined()
                result.append(Child(index: index, day: day, key: key,
                                    inputs: ["key": .string(key), "parents": .object(parents), "item": .object(item)]))
            }
        }
        guard (1...366).contains(result.count), Set(result.map(\.day)) == days,
              Set(result.map(\.key)).count == result.count else { throw CmsApiFailure.invalidInput }
        return result
    }

    struct Child {
        let index: Int
        let day: String
        let key: String
        let inputs: CmsApiRow
    }
}

extension CmsApiOperationRunner {
    // Availability and reconciliation must never depend on a cached nested read.
    func freshBatchRead(_ name: String, inputs: Row) async throws -> Row {
        guard let plan = operations[name], !plan.writing,
              plan.steps.allSatisfy({ $0.string("kind") != "operation" || $0.string("cachePolicy") == "bypass" }),
              let row = try await run(name, inputs: inputs, writing: false, bypassCache: true).objectValue
        else { throw Failure.invalidReply }
        return row
    }

    func exclusions(_ request: CmsRangeRequest) async throws -> Set<String> {
        let row = try await freshBatchRead(request.spec.availability, inputs: request.inputs)
        guard row["excluded"] != nil else { throw Failure.invalidReply }
        let dates = try V.strings(row["excluded"])
        for day in dates {
            guard let date = CmsDatePredicate.date(fromIso: day), CmsDatePredicate.iso(date) == day
            else { throw Failure.invalidReply }
        }
        return Set(dates)
    }

    /// `absent`: one in doubt was looked for and isn't there, so it can be sent again.
    enum ChildOutcome { case confirmed, refused, absent, unresolved, unavailable }

    func deliver(_ child: CmsRangeRequest.Child, spec: CmsRangeBatchSpec, blocked: Bool) async -> ChildOutcome {
        let key = child.key
        if let token = await state.pendingChild(key) {
            do {
                let check = try await freshBatchRead(spec.reconcile, inputs: child.inputs)
                guard check.string("key") == key, let status = check.string("status"),
                      ["confirmed", "refused"].contains(status) else { return .unresolved }
                try await state.resolveChild(key, owner: token)
                // A negative receipt permits a later retry, never a write on this tap.
                return status == "confirmed" ? .confirmed : .absent
            } catch { return .unresolved }
        }
        guard !blocked, let plan = operations[spec.submit], plan.writing,
              plan.lock?.object("exactKey")?.string("ref") == "$input.key",
              plan.steps.contains(where: { $0.string("kind") == "http" && $0.string("method") != "GET" && $0["when"] == nil }),
              !plan.steps.contains(where: { $0.string("onRefused") == "checkpoint" || $0.bool("releaseLockOnSuccess") == false })
        else { return .unavailable }
        let owner = UUID()
        do {
            _ = try await execute(plan, inputs: child.inputs, writing: true, owner: owner) { result in
                guard result.data.objectValue?.string("key") == key,
                      result.data.objectValue?.string("status") == "confirmed" else { throw Failure.invalidReply }
            }
            return .confirmed
        } catch Failure.refused { return .refused }
        catch Failure.unconfirmed {
            await state.rememberChild(key, owner: owner)
            return .unresolved
        } catch Failure.uncertain {
            await state.rememberChild(key, owner: owner)
            return .unresolved
        } catch { return .unavailable }
    }
}

@MainActor final class CmsRangeBatch: ObservableObject {
    @Published var month = Date()
    @Published private(set) var exclusions = Set<String>()
    @Published private(set) var loading = false
    @Published private(set) var unavailable = false
    private var generation = UUID()
    private var active = false

    func load(_ request: CmsRangeRequest?, using provider: () async throws -> CmsApiOperationRunner) async {
        guard !active else { return }
        let id = UUID()
        generation = id
        exclusions.removeAll()
        unavailable = false
        loading = request != nil
        guard let request else { return }
        defer { if generation == id { loading = false } }
        do {
            let days = try await provider().exclusions(request)
            if generation == id && !Task.isCancelled { exclusions = days }
        } catch {
            if generation == id && !Task.isCancelled { unavailable = true }
        }
    }

    struct Result {
        let remaining: CmsListItems
        let confirmed: Int
        let refused: Int
        let absent: Int
        let unresolved: Int
        let unavailable: Int
    }

    func submit(_ request: CmsRangeRequest, rows: CmsListItems, runner: CmsApiOperationRunner) async throws -> Result {
        guard !active else { throw CmsApiFailure.busy }
        active = true
        generation = UUID()
        loading = false
        defer { active = false }
        let children = try request.children(rows)
        let blocked = try await runner.exclusions(request)
        exclusions = blocked
        var accepted = [Int: Set<String>]()
        var confirmed = 0, refused = 0, absent = 0, pending = 0, skipped = 0
        for child in children {
            guard !Task.isCancelled else { skipped += 1; continue }
            switch await runner.deliver(child, spec: request.spec, blocked: blocked.contains(child.day)) {
            case .confirmed:
                accepted[child.index, default: []].insert(child.day)
                confirmed += 1
            case .refused: refused += 1
            case .absent: absent += 1
            case .unresolved: pending += 1
            case .unavailable: skipped += 1
            }
        }
        let remaining: CmsListItems = rows.enumerated().compactMap { index, row in
            guard let done = accepted[index] else { return row }
            let left = Set(CmsDateSets.value(itemField: nil, row["days"])).subtracting(done)
            guard !left.isEmpty else { return nil }
            var reduced = row
            reduced["days"] = .array(left.sorted().map(CmsJSON.string))
            return reduced
        }
        return Result(remaining: remaining, confirmed: confirmed, refused: refused, absent: absent,
                      unresolved: pending, unavailable: skipped)
    }
}
