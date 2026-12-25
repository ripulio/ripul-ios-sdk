import Combine
import XCTest
import RipulTestSupport
@testable import RipulAgent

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
}
