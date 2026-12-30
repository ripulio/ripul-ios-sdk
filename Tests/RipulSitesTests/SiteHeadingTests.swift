import XCTest
import RipulCmsCore
@testable import RipulSites

/// Whatever is picked, its settings come under the same few headings.
final class SiteHeadingTests: XCTestCase {
    /// Where each setting of each kind of block goes. Nil is the block's own heading for it. Those for whoever builds the site
    /// are all under Advanced.
    private func places() async -> [(block: String, group: SiteBlockCatalogue.Group?, field: SiteBlockCatalogue.Field, heading: SiteHeading?)] {
        // Another catalogue's too, to see what a change to the names of settings has moved (`HEADINGS_FROM`, `HEADINGS_OUT`).
        let other = ProcessInfo.processInfo.environment["HEADINGS_FROM"].flatMap { try? SiteJSON.decode(Data(contentsOf: URL(fileURLWithPath: $0))) }.map(SiteBlockCatalogue.init(json:))
        let catalogue = if let other { other } else { await SiteBlockCatalogue.bundled() }
        return catalogue.types.flatMap { type in
            type.fields.filter { !$0.asking.isAdvanced }.map { field in
                let group = type.groups.first { $0.id == field.group }
                return (type.type, group, field, SiteHeading(field.settled(for: type.defaults[field.key]), in: group))
            }
        }
    }

    func testABlockAsksWhatEveryOtherAsks() async {
        let all = await places(), own = all.filter { $0.heading == nil }
        if let path = ProcessInfo.processInfo.environment["HEADINGS_OUT"] {
            let lines = all.map { "\($0.block)\t\($0.field.key)\t\($0.heading?.title ?? "* \($0.group?.label ?? "")")\t\($0.field.label)\t\($0.group?.label ?? "")\t\($0.field.kind)".prefix(220) }
            try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
        XCTAssertGreaterThan(Set(all.compactMap(\.group?.label)).count, 90, "the web's designer has a heading of its own nearly everywhere")
        XCTAssertGreaterThan(Double(all.count - own.count) / Double(all.count), 0.7, "most of them come under the six")
        for heading in SiteHeading.allCases { XCTAssertTrue(all.contains { $0.heading == heading }, heading.title) }
        // One that says something of the block's own is worth more than any of the six.
        XCTAssertTrue(own.contains { $0.group?.label == "Payment" || $0.group?.label == "What is on a day" })
    }

    func testASettingGoesWhereAPersonLooksForIt() async {
        let all = await places()
        func heading(_ block: String, _ label: String) -> String? {
            guard let one = all.first(where: { $0.block == block && $0.field.label == label }) else { return "no \(label)" }
            return one.heading?.title
        }
        XCTAssertEqual(heading("cards", "Cards"), "What’s in it")
        XCTAssertEqual(heading("cards", "Shown as"), "How it looks")
        XCTAssertEqual(heading("cards", "Shown"), "When it shows")
        XCTAssertEqual(heading("text", "Words"), "What it says")
        XCTAssertEqual(heading("text", "Its words look"), "How it looks")
        XCTAssertEqual(heading("richList", "List"), "Where it comes from")
        XCTAssertEqual(heading("richList", "With nothing in it, says"), "What it says", "its words, though they are listed with its colours")
        XCTAssertEqual(heading("actionButton", "What it does"), "What it does")
        XCTAssertEqual(heading("trailMap", "Hidden with no route"), "When it shows")
        XCTAssertEqual(heading("elapsedTimer", "Weight"), "How it looks")
        XCTAssertEqual(heading("elapsedTimer", "Started"), "Where it comes from", "a value of its list")
        XCTAssertEqual(heading("section", "Under it"), "What it says", "as the block says itself")
        // Beside the lists it reads, in a group called Data.
        XCTAssertEqual(all.first { $0.group?.label == "Data" && $0.field.label == "Save a shift" }?.heading?.title, "What it does")
    }

    func testTheHeadingsOfACardAreTheSame() async {
        let form = await SiteBlockCatalogue.bundled()["cards"]!
        let block = ["type": CmsJSON.string("cards"), "props": .object(["items": .array([.object(["card": .object(["id": .string("a"), "title": .string("Hello")])])])])]
        let titles = form.fields(at: ["props", "items", 0, "card"], in: block).compactMap(\.asking.section)
        XCTAssertFalse(titles.isEmpty)
        for title in Set(titles) { XCTAssertNotNil(SiteHeading(title: title), "“\(title)” is no heading of a block's") }
    }

    /// Peter, 28 December 2026, of a header that says "Tesco" while its settings said "Job settings". A site keeps a list and what
    /// is said from it as one thing. Which list is asked where a person looks for that, and the words are with the other words.
    func testAHeadersListIsAskedForByItself() async throws {
        let header = await SiteBlockCatalogue.bundled()["masthead"]!, record = try XCTUnwrap(header.fields.first { $0.key == "record" })
        XCTAssertTrue(record.asking.isApart)
        XCTAssertFalse(record.asking.isAdvanced, "it is where the title comes from")
        let list = CmsJSON.object(["querySlug": .string("my_roles")]), parts = record.parts(of: list)
        let asked = SiteAsked.sorted(parts.map { SiteAsked(field: $0, path: [.key($0.key)]) }) { list[$0] != nil }
        XCTAssertEqual(asked.listed.map(\.field.label), ["List"])
        XCTAssertEqual(asked.waiting.map(\.field.label), ["Until that has loaded"])
        XCTAssertTrue(asked.waiting[0].field.asking.isAdvanced)
        XCTAssertEqual((asked.listed + asked.waiting).map { $0.field.asking.section.flatMap(SiteHeading.init(title:)) }, [.from, .from])
        XCTAssertTrue(asked.listed[0].field.asking.isVital, "without it there is no such thing")
    }

    /// What a person came for is open. The rest says in a word what is in it.
    func testWhatIsOpenAtFirst() {
        XCTAssertEqual(SiteHeading.allCases.filter { !$0.startsClosed }, [.says, .holds])
        XCTAssertEqual(SiteHeading.allCases.map(\.title), ["What it says", "What’s in it", "Where it comes from", "What it does", "How it looks", "When it shows"], "in this order")
    }
}
