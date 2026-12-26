import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI
@testable import RipulCmsCore
import RipulTestSupport

/// What a site runs by itself in its app (`portalConfig.autoRuns`), on the website's cases.
final class CmsAutoRunTests: XCTestCase {
    private func table() throws -> [String: CmsJSON] {
        try JSONDecoder().decode([String: CmsJSON].self, from: Data(contentsOf: RepositoryFixtures.sharedTypes("cmsAutoRuns.cases.json", from: #filePath)))
    }
    private func cases(_ key: String) throws -> [[String: CmsJSON]] {
        let cases = try XCTUnwrap(table()[key]?.arrayValue?.compactMap(\.objectValue))
        XCTAssertFalse(cases.isEmpty)
        return cases
    }

    func testWhatASiteListsIsRead() throws {
        for item in try cases("lists") {
            let runs = CmsAutoRun.list(item["autoRuns"]), wanted = item["gives"]?.arrayValue?.compactMap(\.objectValue) ?? [], name = item.string("name") ?? "?"
            XCTAssertEqual(runs.map(\.run), wanted.map { $0.string("run") ?? "" }, name)
            XCTAssertEqual(runs.map(\.every), wanted.map { $0.double("seconds") ?? 0 }, name)
            XCTAssertEqual(runs.map(\.inputs), wanted.map { $0.object("inputs") ?? [:] }, name)
            XCTAssertEqual(runs.map(\.query), wanted.map { $0.string("query") }, name)
        }
    }

    /// Until 0.10.2 the copy of a site a phone keeps, which is what its app opens from, left this setting out, so nothing ran.
    func testThePhonesCopyOfASiteHasEverySettingAnAppReads() throws {
        let settings: [String: Any] = Dictionary(uniqueKeysWithValues: CmsPortalConfig.read.map { ($0, ["designs", "apps", "links", "autoRuns"].contains($0) ? [["id": "x"]] as Any : ["page": "home"] as Any) })
        let site: [String: Any] = ["cmsDefinitionId": "library", "cms": ["pages": [["id": "home", "slug": "home"]]], "portalConfig": settings.merging(["notes": ["for": "authors"]]) { a, _ in a }]
        let kept = try JSONSerialization.jsonObject(with: CmsSiteCache.project(site, expected: "library")) as? [String: Any]
        XCTAssertEqual((kept?["portalConfig"] as? [String: Any])?.keys.sorted(), CmsPortalConfig.read.sorted())
        XCTAssertTrue(CmsPortalConfig.read.isSuperset(of: ["autoRuns", "notifications", "placeReminders", "subscriptions"]))
    }

    /// And everything it reads of an action: the words of its question were the next to be left out.
    func testThePhonesCopyOfASiteHasEverythingAnAppReadsOfAnAction() throws {
        let words = CmsMutationDef.read.subtracting(["action", "paramSources", "invalidateQueries", "destructive"])
        let action: [String: Any] = Dictionary(uniqueKeysWithValues: words.map { ($0, "x" as Any) }).merging(["sql": "SELECT 1", "destructive": true, "action": ["operation": "custom"]]) { _, new in new }
        let site: [String: Any] = ["cmsDefinitionId": "library", "cms": ["pages": [["id": "home", "slug": "home"]], "mutations": [action]]]
        let kept = try JSONSerialization.jsonObject(with: CmsSiteCache.project(site, expected: "library")) as? [String: Any]
        let first = ((kept?["cms"] as? [String: Any])?["mutations"] as? [[String: Any]])?.first
        XCTAssertEqual(first?.keys.sorted(), words.union(["destructive", "action"]).sorted())
        XCTAssertTrue(words.isSuperset(of: ["confirmTitle", "confirmLabel", "cancelLabel", "confirmMessage", "successMessage"]))
    }

    func testNeverSoonerThanItSays() throws {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        for item in try cases("due") {
            let run = try XCTUnwrap(CmsAutoRun.list(.array([.object(["run": .string("a"), "every": item["every"] ?? .null])])).first)
            XCTAssertEqual(run.due(after: item.double("since").map { now.addingTimeInterval(-$0) }, now: now), item.bool("due"), item.string("name") ?? "?")
        }
    }

    func testWhatAnAnswerSays() throws {
        for item in try cases("answers") {
            let answer = CmsAutoRun.Answer(item["result"] == .null ? nil : item["result"])
            XCTAssertEqual([answer.changed, answer.more], [item.bool("changed"), item.bool("more")], item.string("name") ?? "?")
        }
    }

    // MARK: Running them

    @MainActor
    private final class Site {
        let runtime = CmsRuntime(cmsId: "shop", client: CmsClient(config: CmsClientConfig(getToken: { nil })),
                                 outboxDirectory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let runner = CmsAutoRunner()
        var asked = [String](), reread = [String](), clock = Date(timeIntervalSince1970: 1_790_000_000)
        var answers = [CmsJSON]()
        private var watching: Any?

        init(_ runs: String) throws {
            func mutation(_ slug: String) throws -> CmsMutationDef {
                try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{"id":"\#(slug)","name":"\#(slug)","slug":"\#(slug)","connectionId":"c","sql":"","invalidateQueries":["orders"]}"#.utf8))
            }
            runtime.mutationDefs = try ["bring_in": mutation("bring_in"), "mine": mutation("mine")]
            runtime.mutationExecutor = { [weak self] slug, _ in
                self?.asked.append(slug)
                await Task.yield()
                guard slug == "bring_in" else { return .init(affectedRows: 1) }
                guard let self, !self.answers.isEmpty else { throw URLError(.badServerResponse) }
                return .init(affectedRows: 1, result: self.answers.removeFirst())
            }
            watching = runtime.queryInvalidated.sink { [weak self] in self?.reread.append($0) }
            runner.follow(try JSONDecoder().decode(CmsJSON.self, from: Data(runs.utf8)))
        }

        func look() async {
            runner.look(runtime, settling: 0, now: { self.clock })
            await runner.going?.value
        }
    }

    @MainActor
    func testItGoesOnWhileThereIsMoreAndPagesReadAgainOnce() async throws {
        let site = try Site(#"[{"run":"bring_in","every":5}]"#)
        site.answers = try [#"{"changed":4,"more":true}"#, #"{"changed":4,"more":true}"#, #"{"changed":1}"#].map { try JSONDecoder().decode(CmsJSON.self, from: Data($0.utf8)) }
        await site.look()
        XCTAssertEqual(site.asked, ["bring_in", "bring_in", "bring_in"])
        XCTAssertEqual(site.reread, ["orders"])
        await site.look()
        XCTAssertEqual(site.asked.count, 3, "not again within its five minutes")
        site.clock.addTimeInterval(300)
        site.answers = [.object(["changed": .number(0)])]
        await site.look()
        XCTAssertEqual(site.asked.count, 4)
        XCTAssertEqual(site.reread, ["orders"], "nothing changed, so nothing is read again")
    }

    @MainActor
    func testAnAnswerThatNeverEndsAndOneThatFails() async throws {
        let site = try Site(#"[{"run":"bring_in"},{"run":"gone"}]"#)
        site.answers = Array(repeating: .object(["more": .bool(true)]), count: 100)
        await site.look()
        XCTAssertEqual(site.asked.count, CmsAutoRun.rounds)
        site.runner.forget()
        site.answers = []
        await site.look()
        XCTAssertEqual(site.asked.count, CmsAutoRun.rounds + 1, "for the next person at once, and a failure waits for the next time")
        await site.look()
        XCTAssertEqual(site.asked.count, CmsAutoRun.rounds + 1)
    }

    /// Some servers refuse one of two saves made at the same moment.
    @MainActor
    func testAPersonsOwnSaveHasItsTurnBetweenTwoRounds() async throws {
        let site = try Site(#"[{"run":"bring_in"}]"#)
        site.answers = Array(repeating: .object(["more": .bool(true)]), count: 3) + [.object([:])]
        site.runner.look(site.runtime, settling: 0, now: { site.clock })
        while site.asked.isEmpty { await Task.yield() }
        _ = await site.runtime.runMutation("mine", params: nil)
        await site.runner.going?.value
        XCTAssertEqual(site.asked.filter { $0 == "bring_in" }.count, 4)
        let turn = try XCTUnwrap(site.asked.firstIndex(of: "mine"))
        XCTAssertLessThan(turn, site.asked.count - 1, "not after all of them")
    }

    /// Nobody pressed it: with no rows read yet, or none, it doesn't run.
    @MainActor
    func testItsConditionHasToBeSeenToHold() async throws {
        let site = try Site(#"[{"run":"bring_in","when":{"rows":"my_shops"}}]"#)
        site.answers = [.object([:])]
        site.runtime.setHostQuery("my_shops", rows: [])
        await site.look()
        XCTAssertEqual(site.asked, [])
        site.runtime.setHostQuery("my_shops", rows: [["id": .number(1)]])
        await site.look()
        XCTAssertEqual(site.asked, ["bring_in"], "at once when it comes true, not at its next time")
    }

    /// A second shop has its orders at once too, though the first one's have just been brought in.
    @MainActor
    func testANewRowInItsConditionIsNotKeptWaiting() async throws {
        let site = try Site(#"[{"run":"bring_in","every":15,"when":{"rows":"my_shops"}}]"#)
        site.answers = Array(repeating: .object(["changed": .number(0)]), count: 20)
        func shops(_ ids: Int...) { site.runtime.setHostQuery("my_shops", rows: ids.map { ["id": .number(Double($0)), "name": .string("Shop \($0) of \(ids.count)")] }) }
        shops(1)
        await site.look()
        await site.look()
        XCTAssertEqual(site.asked.count, 1)
        shops(1, 2)
        await site.look()
        XCTAssertEqual(site.asked.count, 2, "one it hasn't seen")
        shops(2)
        await site.look()
        shops(2, 1)
        await site.look()
        XCTAssertEqual(site.asked.count, 2, "one gone and back, renamed or in another order, waits its turn")
        // One that adds a row to its own condition each time it runs stops until its next ordinary turn.
        for n in 3...12 { shops(1, 2, n); await site.look() }
        XCTAssertEqual(site.asked.count, 4)
        site.clock.addTimeInterval(900)
        await site.look()
        XCTAssertEqual(site.asked.count, 5)
        shops(1, 2, 13)
        await site.look()
        XCTAssertEqual(site.asked.count, 6)
    }

    /// What changes while the runs are under way is looked at as they end.
    @MainActor
    func testAShopAddedMeanwhileIsSeenAsTheyEnd() async throws {
        let site = try Site(#"[{"run":"bring_in","when":{"rows":"my_shops"}}]"#)
        site.answers = Array(repeating: .object([:]), count: 5)
        site.runtime.setHostQuery("my_shops", rows: [["id": .number(1)]])
        site.runner.look(site.runtime, settling: 0, now: { site.clock })
        while site.asked.isEmpty { await Task.yield() }
        site.runtime.setHostQuery("my_shops", rows: [["id": .number(1)], ["id": .number(2)]])
        site.runner.look(site.runtime, settling: 0, now: { site.clock })
        while let going = site.runner.going { await going.value; await Task.yield() }
        XCTAssertEqual(site.asked.count, 2)
    }
}
