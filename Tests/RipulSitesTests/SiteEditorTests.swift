import XCTest
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulLiveStream
@testable import RipulSites

/// Working on a site: undo, drafts, saving beside someone else, and publishing (Sites/Model/SiteEditor.swift).
@MainActor
final class SiteEditorTests: XCTestCase {
    private var server: FakeServer!
    private var editor: SiteEditor!
    private let title = SiteBlockRef(pageId: "p", blockId: "a"), body = SiteBlockRef(pageId: "p", blockId: "b")

    override func setUp() async throws {
        server = FakeServer(live: try SiteDocument(data: Data("""
        {"id":"live","name":"Demo","updatedAt":"t0","secret":"kept","theme":{"palette":{"primary":"#111"}},"pages":[
          {"id":"p","slug":"home","title":"Home","blocks":{"layout":"list","items":[
            {"id":"a","slug":"title","type":"text","props":{"text":"Hello"}},
            {"id":"b","slug":"body","type":"text","props":{"text":"World"}}]}}]}
        """.utf8)))
        editor = SiteEditor(site: try await server.site("live"), server: server, saveDelay: .milliseconds(1))
    }

    private func text(_ ref: SiteBlockRef, on site: SiteDocument? = nil) -> String? { (site ?? editor.document).block(ref)?.object("props")?.string("text") }
    private func ids(_ site: SiteDocument) -> [String] {
        var out: [String] = []
        site.walk("p") { _, blocks in out += blocks.compactMap { $0.objectValue?.string("id") }; return true }
        return out
    }
    private func write(_ words: String, in ref: SiteBlockRef) { editor.set(ref, ["props", "text"], to: .string(words), name: "Change Text") }

    func testLookingChangesNothing() async {
        let done = await editor.save()
        XCTAssertTrue(done)
        XCTAssertNil(editor.draft)
        XCTAssertEqual(server.saves.count, 0)
        XCTAssertFalse(editor.canUndo)
    }

    func testTheFirstChangeMakesADraftAndTheLiveSiteIsLeftAlone() async {
        write("Hi", in: title)
        let done = await editor.save()
        XCTAssertTrue(done)
        XCTAssertEqual(editor.draft?.siteId, "live")
        XCTAssertEqual(text(title, on: server.store["live"]), "Hello")
        XCTAssertEqual(text(title, on: server.store[editor.draft!.id]), "Hi")
        XCTAssertEqual(server.saves.last?.parts, ["pages"], "only what changed is sent")
        XCTAssertEqual(editor.readsFrom, "live", "the phones keep reading as they were")
        XCTAssertEqual(editor.saveState, .saved)
        write("Hey", in: title)
        _ = await editor.save()
        XCTAssertEqual(server.drafts.count, 1, "one draft, not one a save")
    }

    func testChangesSaveByThemselves() async throws {
        write("Hi", in: title)
        XCTAssertEqual(editor.saveState, .waiting)
        for _ in 0..<200 where editor.saveState != .saved { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(text(title, on: server.store[try XCTUnwrap(editor.draft?.id)]), "Hi")
    }

    func testTypingIsOneStepAndMovingOnStartsAnother() {
        for words in ["H", "Hi", "Hi t", "Hi there"] { write(words, in: title) }
        editor.selection = body
        write("Everyone", in: body)
        XCTAssertEqual(editor.undoName, "Change Text")
        editor.undo()
        XCTAssertEqual(text(body), "World")
        XCTAssertEqual(text(title), "Hi there")
        editor.undo()
        XCTAssertEqual(text(title), "Hello")
        XCTAssertFalse(editor.canUndo)
        editor.redo()
        XCTAssertEqual(text(title), "Hi there")
        editor.redo()
        XCTAssertEqual(text(body), "Everyone")
        XCTAssertFalse(editor.canRedo)
        editor.undo()
        write("New", in: body)
        XCTAssertFalse(editor.canRedo, "a new change ends what could be redone")
    }

    func testUndoAfterASaveIsSavedToo() async {
        write("Hi", in: title)
        _ = await editor.save()
        editor.undo()
        XCTAssertNotNil(editor.draft, "undo changes the pages, not which draft this is")
        XCTAssertEqual(editor.document.id, editor.draft?.id)
        _ = await editor.save()
        XCTAssertEqual(text(title, on: server.store[editor.draft!.id]), "Hello")
        editor.redo()
        _ = await editor.save()
        XCTAssertEqual(text(title, on: server.store[editor.draft!.id]), "Hi")
    }

    /// An agent saves the same draft while a person is typing: both changes are there after.
    func testASaveNeverWritesOverSomeoneElses() async throws {
        write("Hi", in: title)
        _ = await editor.save()
        let draft = try XCTUnwrap(editor.draft?.id)
        server.change(draft) { $0.set(self.body, ["props", "text"], to: .string("Agent")) }
        write("Hi again", in: title)
        let added = try XCTUnwrap(editor.add(try blockType("divider"), to: "p"))
        _ = await editor.save()
        let stored = try XCTUnwrap(server.store[draft])
        XCTAssertEqual(text(title, on: stored), "Hi again")
        XCTAssertEqual(text(body, on: stored), "Agent")
        XCTAssertEqual(ids(stored), ["a", "b", added.blockId], "a block made again is the same block, once")
        XCTAssertEqual(editor.document, stored)
        XCTAssertNil(editor.notice)
        editor.undo()
        _ = await editor.save()
        XCTAssertEqual(text(body, on: server.store[draft]), "Agent", "undo takes back mine, not theirs")
    }

    func testAChangeToSomethingDeletedElsewhereIsSaid() async throws {
        write("Hi", in: title)
        _ = await editor.save()
        let draft = try XCTUnwrap(editor.draft?.id)
        server.change(draft) { $0.remove(self.body) != nil }
        editor.selection = body
        write("Still here?", in: body)
        write("Hi you", in: title)
        _ = await editor.save()
        XCTAssertEqual(editor.notice, "“Change Text” no longer fits: that part was changed somewhere else.")
        XCTAssertNil(editor.selection)
        XCTAssertEqual(text(title, on: server.store[draft]), "Hi you")
    }

    /// The live site moved on between opening it and the first change.
    func testADraftStartsFromTheLiveSiteAsItIsNow() async throws {
        server.change("live") { $0.set(self.body, ["props", "text"], to: .string("Newer")) }
        write("Hi", in: title)
        _ = await editor.save()
        let stored = try XCTUnwrap(server.store[try XCTUnwrap(editor.draft?.id)])
        XCTAssertEqual(text(body, on: stored), "Newer")
        XCTAssertEqual(text(title, on: stored), "Hi")
    }

    func testWorkDoneDuringASaveIsSavedNext() async throws {
        write("Hi", in: title)
        _ = await editor.save()
        server.duringSave = { [self] in write("Later", in: body) }
        write("Hi you", in: title)
        _ = await editor.save()
        let stored = try XCTUnwrap(server.store[try XCTUnwrap(editor.draft?.id)])
        XCTAssertEqual(text(title, on: stored), "Hi you")
        XCTAssertEqual(text(body, on: stored), "Later")
        XCTAssertEqual(editor.saveState, .saved)
    }

    func testAFailedSaveKeepsTheWorkAndCanBeTriedAgain() async throws {
        server.fails = .unreachable
        write("Hi", in: title)
        let first = await editor.save()
        XCTAssertFalse(first)
        XCTAssertEqual(editor.saveState, .failed("Ripul can't be reached. Check your connection."))
        XCTAssertEqual(text(title), "Hi")
        server.fails = nil
        let second = await editor.save()
        XCTAssertTrue(second)
        XCTAssertEqual(text(title, on: server.store[try XCTUnwrap(editor.draft?.id)]), "Hi")
    }

    /// The draft was made but couldn't be read: the next try carries on with it.
    func testADraftThatCouldNotBeReadIsNotMadeAgain() async throws {
        server.failsToRead = true
        write("Hi", in: title)
        let first = await editor.save()
        XCTAssertFalse(first)
        server.failsToRead = false
        let second = await editor.save()
        XCTAssertTrue(second)
        XCTAssertEqual(server.drafts.map(\.id), ["draft1"])
        XCTAssertEqual(text(title, on: server.store["draft1"]), "Hi")
    }

    func testAChangeTakenBackLeavesNothingToSave() async {
        server.fails = .unreachable
        write("Hi", in: title)
        _ = await editor.save()
        editor.undo()
        XCTAssertEqual(editor.saveState, .saved)
    }

    /// Back from somewhere else, where an agent was at work on the same site.
    func testComingBackReadsWhatSomeoneElseChanged() async throws {
        await editor.refresh()
        XCTAssertEqual(text(body), "World")
        server.change("live") { $0.set(self.body, ["props", "text"], to: .string("Agent")) }
        await editor.refresh()
        XCTAssertEqual(text(body), "Agent")
        XCTAssertNil(editor.draft, "looking makes no draft")
        write("Hi", in: title)
        _ = await editor.save()
        let draft = try XCTUnwrap(editor.draft?.id)
        server.change(draft) { $0.set(self.body, ["props", "text"], to: .string("Agent again")) }
        write("Hi you", in: title)
        await editor.refresh()
        XCTAssertEqual(text(body), "Agent again")
        XCTAssertEqual(text(title), "Hi you", "what wasn't saved yet stays")
        _ = await editor.save()
        XCTAssertEqual(text(title, on: server.store[draft]), "Hi you")
        XCTAssertEqual(text(body, on: server.store[draft]), "Agent again")
    }

    func testComingBackTriesAFailedSaveAgain() async throws {
        server.fails = .unreachable
        write("Hi", in: title)
        _ = await editor.save()
        server.fails = nil
        await editor.refresh()
        XCTAssertEqual(editor.saveState, .saved)
        XCTAssertEqual(text(title, on: server.store[try XCTUnwrap(editor.draft?.id)]), "Hi")
    }

    /// Colours and pages are one draft with one undo (the Theme tool works through the same editor).
    func testTheThemeIsPartOfTheDraft() async throws {
        func plum(_ hex: String) {
            editor.change("Change Plum", field: "theme/primitives/plum") { $0.set(["theme", "primitives", "plum"], to: .string(hex)); return true }
        }
        plum("#111111")
        plum("#5b2a86")
        _ = await editor.save()
        XCTAssertEqual(server.saves.last?.parts, ["theme"], "a colour is saved without sending every page")
        let draft = try XCTUnwrap(editor.draft?.id)
        server.change(draft) { $0.set(["theme", "primitives", "sand"], to: .string("#eeddcc")); return true }
        write("Hi", in: title)
        plum("#000000")
        _ = await editor.save()
        let theme = try XCTUnwrap(server.store[draft]?.json["theme"])
        XCTAssertEqual(theme[["primitives", "plum"]], .string("#000000"))
        XCTAssertEqual(theme[["primitives", "sand"]], .string("#eeddcc"), "someone else's colour stays")
        XCTAssertEqual(theme[["palette", "primary"]], .string("#111"))
        editor.undo()
        XCTAssertEqual(editor.document.json["theme"]?[["primitives", "plum"]], .string("#5b2a86"))
        XCTAssertEqual(text(title), "Hi")
        editor.undo()
        XCTAssertEqual(text(title), "Hello")
    }

    func testTheLiveSiteCanBeReadBesideTheDraft() async throws {
        write("Hi", in: title)
        let before = try await editor.live()
        XCTAssertEqual(text(title, on: before), "Hello")
        _ = await editor.save()
        let after = try await editor.live()
        XCTAssertEqual(text(title, on: after), "Hello")
        XCTAssertEqual(text(title), "Hi")
    }

    /// What a draft changes is told from what it was made from: the live site may have moved on.
    func testADraftKnowsWhatItWasMadeFrom() async throws {
        let same = try await editor.beforeDraft()
        XCTAssertEqual(text(title, on: same), "Hello", "no draft yet: the live site")
        write("Hi", in: title)
        _ = await editor.save()
        server.change("live") { $0.set(self.body, ["props", "text"], to: .string("Newer")) }
        let before = try await editor.beforeDraft()
        XCTAssertEqual(text(title, on: before), "Hello")
        XCTAssertEqual(text(body, on: before), "World")
    }

    func testPublishingAndGoingBack() async throws {
        write("Hi", in: title)
        let review = try await editor.review()
        XCTAssertEqual(review.changes.map(\.label), ["Pages"])
        let before = try await editor.publish()
        XCTAssertNil(editor.draft)
        XCTAssertEqual(text(title, on: server.store["live"]), "Hi")
        XCTAssertEqual(text(title), "Hi")
        XCTAssertEqual(server.store["live"]?.json["secret"], .string("kept"))
        XCTAssertFalse(editor.canUndo, "what is published is put back by its version, not by undo")
        try await editor.restore(try XCTUnwrap(before))
        XCTAssertEqual(text(title), "Hello")
    }

    func testThrowingADraftAway() async throws {
        write("Hi", in: title)
        _ = await editor.save()
        try await editor.discard()
        XCTAssertNil(editor.draft)
        XCTAssertEqual(text(title), "Hello")
        XCTAssertEqual(server.drafts.count, 0)
        try await SiteEditor(site: server.site("live"), server: server).discard()
    }

    func testThrowingADraftAwayDuringASaveLeavesNoDraft() async throws {
        var discarding: Task<Void, Error>?
        server.duringSave = { [self] in discarding = Task { try await editor.discard() } }
        write("Hi", in: title)
        _ = await editor.save()
        try await XCTUnwrap(discarding).value
        XCTAssertNil(editor.draft)
        XCTAssertEqual(editor.saveState, .saved)
        XCTAssertEqual(text(title), "Hello")
        XCTAssertEqual(server.store.keys.sorted(), ["live"])
        XCTAssertEqual(server.drafts.count, 0)
    }

    func testGoingBackPutsTheOpenDraftAsideWhole() async throws {
        write("Hi", in: title)
        let before = try await editor.publish()
        write("Later", in: body)
        try await editor.restore(try XCTUnwrap(before))
        XCTAssertEqual(text(title), "Hello")
        XCTAssertNil(editor.draft)
        XCTAssertEqual(text(body, on: server.store[try XCTUnwrap(server.drafts.first?.id)]), "Later")
    }

    func testTheEverydayChanges() async throws {
        let divider = try blockType("divider"), section = try blockType("section")
        editor.selection = title
        let line = try XCTUnwrap(editor.add(divider, to: "p"))
        XCTAssertEqual(ids(editor.document), ["a", line.blockId, "b"], "after what is selected")
        XCTAssertEqual(editor.selection, line)
        editor.selection = nil
        let box = try XCTUnwrap(editor.add(section, to: "p"))
        XCTAssertEqual(ids(editor.document).last, box.blockId, "or at the end")
        let inside = try XCTUnwrap(editor.add(divider, to: "p", in: SitePlace(pageId: "p", blockId: box.blockId)))
        XCTAssertEqual(editor.document.ancestors(of: inside), [box])

        XCTAssertFalse(editor.canNudge(title, by: -1))
        editor.nudge(title, by: 1, called: "Hello")
        XCTAssertEqual(ids(editor.document).prefix(3), [line.blockId, "a", "b"])
        editor.nudge(title, by: -1, called: "Hello")
        XCTAssertEqual(ids(editor.document).prefix(3), ["a", line.blockId, "b"])

        editor.remove(line, called: "Divider")
        XCTAssertEqual(editor.selection, body, "the next one is selected")
        editor.remove(inside, called: "Divider")
        XCTAssertEqual(editor.selection, box, "or what held it")
        XCTAssertNotNil(editor.duplicate(title, called: "Hello"))

        let page = try XCTUnwrap(editor.addPage(called: "Rota", after: "p"))
        let copy = try XCTUnwrap(editor.duplicatePage("p"))
        XCTAssertEqual(editor.document.pageIds, ["p", copy, page])
        editor.removePage(copy)
        XCTAssertEqual(editor.undoName, "Delete Home copy")
        while editor.canUndo { editor.undo() }
        XCTAssertEqual(ids(editor.document), ["a", "b"])
        XCTAssertEqual(editor.document.pageIds, ["p"])
    }

    func testDraftNames() {
        let day = Date(timeIntervalSince1970: 1_798_000_000)  // 22 December 2026
        XCTAssertEqual(SiteEditor.draftName(taken: [], on: day), "edits-23-dec")
        XCTAssertEqual(SiteEditor.draftName(taken: ["edits-23-dec"], on: day), "edits-23-dec-2")
    }

    private func blockType(_ type: String) throws -> SiteBlockCatalogue.BlockType {
        let container = type == "section" ? ",\"container\":true" : ""
        return try XCTUnwrap(.init(json: try SiteJSON.decode(Data("{\"type\":\"\(type)\",\"label\":\"\(type.capitalized)\"\(container)}".utf8))))
    }
}

/// A server that keeps sites in memory. It refuses a save made from an older copy, as the real one
/// does, and a request made by a cancelled task, as `URLSession` does.
@MainActor
final class FakeServer: SiteServer {
    var store: [String: SiteDocument]
    var drafts: [SiteDraft] = []
    var saves: [(id: String, parts: [String])] = []
    var fails: SiteServerError?
    var failsToRead = false
    var duringSave: (() -> Void)?
    private var versions: [String: SiteDocument] = [:]
    private var clock = 0

    init(live: SiteDocument) { store = ["live": live] }

    private func tick() -> String { clock += 1; return "t\(clock)" }

    /// Someone else's save.
    func change(_ id: String, _ change: (inout SiteDocument) -> Bool) {
        var site = store[id]!
        XCTAssertTrue(change(&site))
        site.markSaved(at: tick())
        store[id] = site
    }

    func list() async throws -> SiteList { SiteList() }
    /// What every request meets first.
    private func ask() throws {
        if Task.isCancelled { throw SiteServerError.unreachable }
        if let fails { throw fails }
    }

    func site(_ id: String) async throws -> SiteDocument {
        try ask()
        if failsToRead { throw SiteServerError.unreachable }
        guard let site = store[id] else { throw SiteServerError.refused("no \(id)") }
        return site
    }
    func save(_ id: String, _ parts: [String: CmsJSON], base: String?) async throws -> String {
        try ask()
        let during = duringSave
        duringSave = nil
        during?()
        await Task.yield()
        guard var site = store[id] else { throw SiteServerError.refused("no \(id)") }
        guard site.updatedAt == base else { throw SiteServerError.changedElsewhere }
        for (key, value) in parts { site.set([.key(key)], to: value == .null ? nil : value) }
        let time = tick()
        site.markSaved(at: time)
        store[id] = site
        saves.append((id, parts.keys.sorted()))
        return time
    }
    func drafts(of siteId: String) async throws -> [SiteDraft] { try ask(); return drafts }
    func makeDraft(of siteId: String, named name: String) async throws -> SiteDraft {
        try ask()
        var copy = store[siteId]!
        let id = "draft\(drafts.count + 1)"
        copy.set(["id"], to: .string(id))
        copy.markSaved(at: tick())
        store[id] = copy
        versions["from-\(id)"] = store[siteId]
        let draft = SiteDraft(json: .object(["cmsId": .string(id), "parentCmsId": .string(siteId), "name": .string(name), "status": .string("open"), "baseVersionId": .string("from-\(id)")]))!
        drafts.append(draft)
        return draft
    }
    func review(_ draft: SiteDraft) async throws -> SiteReview {
        SiteReview(changes: [SiteChange(json: .object(["path": .string("pages"), "label": .string("Pages")]))!], conflicts: [], problems: [])
    }
    func site(_ siteId: String, asOf version: String) async throws -> SiteDocument { try XCTUnwrap(versions[version]) }
    func publish(_ draft: SiteDraft, keeping: [String: SitePreference]) async throws -> SiteVersion? {
        versions["v1"] = store[draft.siteId]
        var live = store[draft.siteId]!
        live.set(["pages"], to: store[draft.id]!["pages" as SiteKey])
        live.markSaved(at: tick())
        store[draft.siteId] = live
        try await discard(draft)
        return SiteVersion(json: .object(["versionId": .string("v1")]))
    }
    func discard(_ draft: SiteDraft) async throws { drafts.removeAll { $0.id == draft.id }; store[draft.id] = nil }
    func versions(of siteId: String) async throws -> [SiteVersion] { [] }
    func keepVersion(of siteId: String, label: String) async throws -> SiteVersion? { nil }
    func restore(_ version: SiteVersion, of siteId: String) async throws { store[siteId] = versions[version.id] }
    func delete(_ siteId: String) async throws { try ask(); store[siteId] = nil }
    func makeFolder(named name: String, in parent: SiteFolder.ID?, holding sites: [SiteSummary.ID]) async throws -> SiteFolder { SiteFolder(id: name, name: name, parentId: parent) }
    func change(_ folder: SiteFolder) async throws {}
    func delete(_ folder: SiteFolder) async throws {}
    func move(_ sites: [SiteSummary.ID], to folder: SiteFolder.ID?) async throws {}
}

private extension SiteDocument { subscript(_ key: SiteKey) -> CmsJSON? { self[[key]] } }
