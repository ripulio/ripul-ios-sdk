import Combine
import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// `action.after` against the table both renderers share:
/// `chrome-extension/packages/shared-types/src/cmsMutationAfter.cases.json`.
final class CmsMutationAfterTests: XCTestCase {
    private static let table = Result {
        try RepositoryFixtures.sharedTable("cmsMutationAfter.cases.json", from: #filePath)
    }

    private func json(_ any: Any?) -> CmsJSON? {
        guard let any, !(any is NSNull) else { return nil }
        let data = try! JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])
        return try? JSONDecoder().decode(CmsJSON.self, from: data)
    }

    /// The page a countdown slides over stays as it was until it is covered; any other save is seen at once.
    @MainActor
    func testThePageIsReadAgainBehindTheCountdown() async throws {
        let runtime = CmsRuntime(cmsId: "shop", client: CmsClient(config: CmsClientConfig(getToken: { nil })),
                                 outboxDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        func mutation(_ slug: String, _ after: String) throws -> CmsMutationDef {
            try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{"id":"\#(slug)","name":"\#(slug)","slug":"\#(slug)","connectionId":"c","sql":"","invalidateQueries":["queue"],"action":{"after":\#(after)}}"#.utf8))
        }
        runtime.mutationDefs = try ["begin": mutation("begin", #"{"countdown":3}"#), "note": mutation("note", #"{"open":"notes"}"#)]
        runtime.mutationExecutor = { _, _ in .init(affectedRows: 1) }
        var reread = [String]()
        let watching = runtime.queryInvalidated.sink { reread.append($0) }
        defer { watching.cancel() }

        _ = await runtime.runMutation("begin", params: nil)
        XCTAssertEqual(reread, ["queue"], "nothing draws a countdown here")
        runtime.drawsAfter = true
        _ = await runtime.runMutation("note", params: nil)
        XCTAssertEqual(reread, ["queue", "queue"], "no countdown")
        _ = await runtime.runMutation("begin", params: nil)
        XCTAssertEqual(reread.count, 2)
        runtime.pageCovered()
        XCTAssertEqual(reread.count, 3)
        runtime.pageCovered()
        XCTAssertEqual(reread.count, 3)
    }

    func testResolve() throws {
        for c in try Self.table.get()["resolve"] as! [[String: Any]] {
            let name = c["name"] as! String
            let got = CmsMutationAfter(json(c["after"]))
            guard let expect = c["expect"] as? [String: Any] else { XCTAssertNil(got, name); continue }
            XCTAssertEqual(got?.countdown, expect["countdown"] as? Int, name)
            XCTAssertEqual(got?.countdownText, expect["countdownText"] as? String, name)
            XCTAssertEqual(got?.openPage, (expect["open"] as? [String: Any])?["page"] as? String, name)
            XCTAssertEqual(got?.closePages, expect["close"] as? [String] ?? [expect["close"] as? String].compactMap { $0 }, name)
            let record = expect["openRecord"] as? [String: Any]
            XCTAssertEqual(got?.openRecord?.page, record?["page"] as? String, name)
            XCTAssertEqual(got?.openRecord?.query, record?["query"] as? String, name)
            XCTAssertEqual(got?.openRecord?.params, record?["params"] as? [String: String], name)
            let fill = expect["fillRecord"] as? [String: Any]
            XCTAssertEqual(got?.fillRecord?.query, fill?["query"] as? String, name)
            XCTAssertEqual(got?.fillRecord?.params, fill?["params"] as? [String: String], name)
            if let s = expect["summary"] as? [String: Any] {
                XCTAssertEqual(got?.summary?.title, s["title"] as? String, name)
                XCTAssertEqual(got?.summary?.lines.count, (s["lines"] as? [Any])?.count, name)
            } else {
                XCTAssertNil(got?.summary, name)
            }
            if let r = expect["round"] as? [String: Any] {
                XCTAssertEqual(got?.round?.title, r["title"] as? String, name)
                XCTAssertEqual(got?.round?.setting, r["setting"] as? String, name)
                XCTAssertEqual(got?.round?.granularityMinutes, r["granularityMinutes"] as? Int, name)
                XCTAssertEqual(got?.round?.applyRun, (r["apply"] as? [String: Any])?["run"] as? String, name)
                let off = r["off"] as? [String: Any]
                XCTAssertEqual(got?.round?.offLabel, off?["label"] as? String ?? "Turn off", name)
                XCTAssertEqual(got?.round?.offPage, (off?["open"] as? [String: Any])?["page"] as? String, name)
            } else {
                XCTAssertNil(got?.round, name)
            }
        }
    }

    func testWhatCameBackForTheRecordThatIsOpen() throws {
        for c in try Self.table.get()["filled"] as! [[String: Any]] {
            let name = c["name"] as! String
            let after = CmsMutationAfter(json(["fillRecord": c["fillRecord"]!]))
            XCTAssertEqual(after?.fillRecord?.row(json(c["result"])), json(c["row"])?.objectValue ?? [:], name)
        }
    }

    func testTheRecordJustSaved() throws {
        for c in try Self.table.get()["record"] as! [[String: Any]] {
            let name = c["name"] as! String
            let after = CmsMutationAfter(json(["openRecord": c["openRecord"]!]))
            XCTAssertEqual(after?.hasSteps, false, name)
            XCTAssertEqual(after?.openRecord?.row(json(c["result"])).map(CmsJSON.object), json(c["row"]), name)
        }
    }

    func testWhatItSays() throws {
        for c in try Self.table.get()["said"] as! [[String: Any]] {
            XCTAssertEqual(CmsMutationAfter.said(c["words"] as? String, after: json(c["after"]), affected: c["affected"] as! Int),
                           c["expect"] as? String, c["name"] as! String)
        }
    }

    /// A record that opens by itself for review waits for what is shown first, and for nothing else.
    func testOnlyWhatIsShownHoldsTheReviewBack() {
        XCTAssertEqual(CmsMutationAfter(json(["open": ["page": "p"]]))?.hasSteps, false)
        XCTAssertEqual(CmsMutationAfter(json(["countdown": 3]))?.hasSteps, true)
        XCTAssertEqual(CmsMutationAfter(json(["summary": ["title": "Done", "lines": []]]))?.hasSteps, true)
        XCTAssertEqual(CmsMutationAfter(json(["round": ["start": "{result.a}", "end": "{result.b}",
                                                        "apply": ["run": "set_times", "inputs": [:]]]]))?.hasSteps, true)
    }

    func testFill() throws {
        for c in try Self.table.get()["fill"] as! [[String: Any]] {
            let name = c["name"] as! String
            let got = CmsMutationAfter.fill(c["template"] as! String, run: json(c["run"]) ?? .object([:]), offsetMinutes: c["offset"] as! Int)
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(got.text, expect["text"] as? String, name)
            XCTAssertEqual(got.missing, expect["missing"] as? Bool, name)
        }
    }

    func testQuantise() throws {
        let iso = ISO8601DateFormatter()
        func d(_ v: Any?) -> Date? { (v as? String).flatMap(iso.date(from:)) }
        for c in try Self.table.get()["quantise"] as! [[String: Any]] {
            let name = c["name"] as! String
            let got = CmsMutationAfter.quantise(start: d(c["start"])!, end: d(c["end"])!, plannedStart: d(c["plannedStart"]),
                                                plannedEnd: d(c["plannedEnd"]), windowMinutes: c["window"] as! Int)
            let e = c["expect"] as! [String: Any]
            if let v = d(e["start"]) { XCTAssertEqual(got.start, v, name) }
            if let v = d(e["end"]) { XCTAssertEqual(got.end, v, name) }
            if let v = e["startChanged"] as? Bool { XCTAssertEqual(got.startChanged, v, name) }
            if let v = e["endChanged"] as? Bool { XCTAssertEqual(got.endChanged, v, name) }
        }
    }

    // MARK: Kept with the account, and shown in a narrowed list

    @MainActor
    func testARoundingChoiceKeptWithTheAccountStandsOverThePhones() async throws {
        let key = "round-" + UUID().uuidString
        defer { for end in ["on", "window"] { UserDefaults.standard.removeObject(forKey: "io.ripul.after.\(key).\(end)") } }
        let after = try XCTUnwrap(CmsMutationAfter(.object(["round": .object([
            "start": .string("{result.start}"), "end": .string("{result.end}"), "apply": .object(["run": .string("round")]),
            "kept": .object(["query": .string("me"), "on": .string("rounds"), "window": .string("round_window")]),
        ])])))
        let kept = try XCTUnwrap(after.round?.kept), runtime = CmsRuntime(cmsId: "cms_round", client: CmsClient(config: CmsClientConfig(getToken: { "token" })))
        runtime.queryDefs = ["me": CmsQueryDef(slug: "me")]
        var row: [String: CmsJSON] = [:]
        runtime.queryExecutor = { _, _, _ in CmsQueryResult(rows: [row], schema: []) }
        func reads(_ next: [String: CmsJSON]) async -> (on: Bool, windowMinutes: Int) {
            row = next
            _ = runtime.rounding(key, kept: kept)
            runtime.invalidate("me")
            for _ in 0..<200 where runtime.rowsShown("me")?.first.map({ $0 == next }) != true { try? await Task.sleep(nanoseconds: 5_000_000) }
            return runtime.rounding(key, kept: kept)
        }
        CmsMutationAfter.setRoundingWindow(key, minutes: 7)
        var now = await reads(["id": .number(1)])
        XCTAssertEqual([now.windowMinutes, now.on ? 1 : 0], [7, 1], "the account says nothing yet, so the phone's own stands")
        now = await reads(["id": .number(1), "rounds": .bool(false), "round_window": .number(15)])
        XCTAssertEqual([now.windowMinutes, now.on ? 1 : 0], [15, 0])
        now = await reads(["id": .number(1), "rounds": .string("true"), "round_window": .number(0)])
        XCTAssertEqual([now.windowMinutes, now.on ? 1 : 0], [7, 1], "a window of nothing isn't one")
        XCTAssertEqual(runtime.rounding(key, kept: nil).windowMinutes, 7)
    }

    @MainActor
    func testARefusedChoiceIsPutBack() async throws {
        let key = "round-" + UUID().uuidString
        defer { for end in ["on", "window"] { UserDefaults.standard.removeObject(forKey: "io.ripul.after.\(key).\(end)") } }
        let runtime = CmsRuntime(cmsId: "cms_round", client: CmsClient(config: CmsClientConfig(getToken: { "token" })))
        runtime.mutationDefs = ["keep": try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{"slug":"keep","name":"Keep"}"#.utf8))]
        var sent: [String: CmsJSON] = [:], refuses = false
        runtime.mutationExecutor = { _, params in
            sent = params ?? [:]
            if refuses { throw CmsClientError.http(422, "no") }
            return CmsClient.MutationRunResult(affectedRows: 1, result: nil)
        }
        let kept = CmsMutationAfter.Kept(.object(["query": .string("me"), "run": .string("keep")]))
        var saved = await runtime.setRounding(key, on: false, windowMinutes: 12, kept: kept)
        XCTAssertTrue(saved)
        XCTAssertEqual(CmsMutationAfter.roundingSetting(key).windowMinutes, 12)
        XCTAssertEqual(sent["on"]?.objectValue?.string("value"), "false")
        XCTAssertEqual(sent["window"]?.objectValue?.string("value"), "12")
        refuses = true
        saved = await runtime.setRounding(key, on: true, windowMinutes: 3, kept: kept)
        XCTAssertFalse(saved)
        let now = CmsMutationAfter.roundingSetting(key)
        XCTAssertEqual([now.windowMinutes, now.on ? 1 : 0], [12, 0])
    }

    @MainActor
    func testWhatWasSavedIsTickedInANarrowedList() throws {
        let after = try XCTUnwrap(CmsMutationAfter(.object(["pick": .object(["list": .string("shops"), "value": .string("{result.shop}")])])))
        XCTAssertEqual(after.pick, .init(list: "shops", value: "{result.shop}"))
        XCTAssertFalse(after.hasSteps)
        XCTAssertEqual(after.pick?.value(result: .object(["shop": .number(4)]), sent: [:]), "4")
        XCTAssertNil(after.pick?.value(result: nil, sent: ["shop": .number(4)]))
        let sent = CmsMutationAfter.Pick(list: "shops", value: "{input.shop}")
        XCTAssertEqual(sent.value(result: nil, sent: ["shop": .number(12)]), "12", "saved with no signal, there is no answer yet")
        let runtime = CmsRuntime(cmsId: "cms_list", client: CmsClient(config: CmsClientConfig(getToken: { "token" })))
        runtime.tick("3", in: "shops")
        XCTAssertNil(runtime.listChoices["shops"], "nobody has narrowed it, so it has them all")
        runtime.listChoices["shops"] = .init(selection: ["1", "2"], range: nil)
        runtime.tick("2", in: "shops")
        XCTAssertEqual(runtime.listChoices["shops"]?.selection, ["1", "2"])
        runtime.tick("3", in: "shops")
        XCTAssertEqual(runtime.listChoices["shops"]?.selection, ["1", "2", "3"])
        XCTAssertEqual(runtime.selectedRow("shops"), ["value": .string("1,2,3"), "count": .number(3)])
    }
}
