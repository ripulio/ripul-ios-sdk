import XCTest
@testable import RipulAgentCore

/// A project's picture (Peter, 26 November 2026: "the image of the lead artefact for the project, or the user can set an
/// icon from sf symbols for the project image"): what the list says it is drawn from, and the symbols offered.
final class ProjectPictureTests: XCTestCase {
    func testTheListSaysWhatAProjectIsDrawnFrom() throws {
        let data = Data("""
        [{"id":"p1","name":"Pictured","createdAt":1,"decisions":0,"chats":1,"role":"owner",
          "picture":{"artefactId":"art_new","title":"New page","revision":2,"runtime":"declarative/v1","chosen":false}},
         {"id":"p2","name":"Symbol","createdAt":1,"decisions":0,"chats":0,"role":"owner","icon":"hammer.fill"},
         {"id":"p3","name":"Older server","createdAt":1,"decisions":0,"chats":0}]
        """.utf8)
        let projects = try JSONDecoder().decode([ProjectSummary].self, from: data)
        XCTAssertEqual(projects[0].picture?.artefactId, "art_new")
        XCTAssertEqual(projects[0].picture?.revision, 2)
        XCTAssertEqual(projects[0].picture?.drawable, true)
        XCTAssertNil(projects[0].icon)
        XCTAssertEqual(projects[1].icon, "hammer.fill")
        XCTAssertNil(projects[2].picture)
        XCTAssertNil(projects[2].icon)
        XCTAssertFalse(ProjectPicture(artefactId: "x", title: "x", revision: 1, runtime: "browser-extension/v1", chosen: true).drawable)
    }

    func testAPictureChangeSendsOnlyThePicture() throws {
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ProjectPatch(icon: "", leadArtefactId: ""))) as? [String: Any]
        XCTAssertEqual(sent?["icon"] as? String, "")
        XCTAssertEqual(sent?["leadArtefactId"] as? String, "")
        XCTAssertNil(sent?["name"])
        XCTAssertNil(sent?["teamId"])
    }

    func testSymbolsAreFoundByTheirWordsAndAnyByItsName() {
        let names = ["hammer", "hammer.fill", "cloud", "cloud.fill", "folder"]
        XCTAssertEqual(ProjectSymbols.matching("", in: names) { _ in false }, names)
        XCTAssertEqual(ProjectSymbols.matching("cloud fill", in: names) { _ in false }, ["cloud.fill"])
        XCTAssertEqual(ProjectSymbols.matching("HAMMER", in: names) { _ in false }, ["hammer", "hammer.fill"])
        // A symbol named that is not offered comes first, when the system draws it.
        XCTAssertEqual(ProjectSymbols.matching("tram.fill", in: names) { $0 == "tram.fill" }, ["tram.fill"])
        XCTAssertEqual(ProjectSymbols.matching("nonsense", in: names) { _ in false }, [])
        XCTAssertFalse(ProjectSymbols.isName("Not A Symbol!"))
        XCTAssertFalse(ProjectSymbols.isName("cloud..fill"))
        XCTAssertTrue(ProjectSymbols.isName("chart.line.uptrend.xyaxis"))
    }

    func testTheOfferedSymbolsAreNamesTheServerTakes() {
        XCTAssertEqual(Set(ProjectSymbols.all).count, ProjectSymbols.all.count, "No symbol is offered twice")
        XCTAssertTrue(ProjectSymbols.all.allSatisfy(ProjectSymbols.isName))
        XCTAssertTrue(ProjectSymbols.all.contains(ProjectSymbols.fallback))
    }
}
