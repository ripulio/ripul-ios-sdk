import XCTest
import RipulCmsCore
@testable import RipulCmsUI
@testable import RipulSites

/// A form looked at and changed as if it were a block. Peter, 29 December 2026: "When I enter this screen I cannot tap on the form to
/// bring up a property inspector", and "we need a component tree view for a form that lets us navigate the screen by hierarchy".
final class SiteFormTests: XCTestCase {
    private func json(_ text: String) throws -> CmsJSON { try SiteJSON.decode(Data(text.utf8)) }

    /// Change a job: three cards with a box on each, a section with a heading and two boxes side by side, and a link.
    private static let action = #"""
    {"operation":"update","enabled":true,
     "form":{"title":"{name}","style":"cards","sections":[
       {"items":["name"]},
       {"items":["industry"]},
       {"heading":"Pay","items":["rate",{"row":["starts","ends"]},"day",{"summary":[{"label":"Pay","amount":"{pay|£0.00}"}],"total":{"label":"Total","amount":"{total|£0.00}"}}]},
       {"items":[{"link":{"title":"Overtime rules","open":{"page":"rules"}}}]}]},
     "inputs":[
       {"name":"id","type":"integer","hidden":true},
       {"name":"name","type":"string","label":"Job","required":true},
       {"name":"industry","type":"integer","label":"Industry","optionsQuery":{"querySlug":"industries","valueColumn":"id","labelColumn":"name"}},
       {"name":"rate","type":"float","label":"Rate","prefix":"£"},
       {"name":"starts","type":"time","label":"Starts"},
       {"name":"ends","type":"time","label":"Ends"},
       {"name":"day","type":"string","label":"Payday","options":{"strict":true,"choices":[{"value":"Monday"},{"value":"last","label":"The last day"}]},"showWhen":{"input":"industry","filled":true}},
       {"name":"breaks","type":"list","label":"Breaks","fields":[{"name":"from","type":"time","label":"From"},{"name":"paid","type":"boolean"}]}]}
    """#
    private func site(_ action: String = SiteFormTests.action, pages: String = "[]") throws -> SiteDocument {
        SiteDocument(json: try json(#"{"pages":\#(pages),"mutations":[{"id":"m0","slug":"other","name":"Other"},{"id":"m","slug":"edit_job","name":"Change a job","sql":"UPDATE …","action":\#(action)}]}"#).objectValue ?? [:])
    }
    private let form = SiteBlockRef(form: "edit_job", over: "p")
    private func block(_ site: SiteDocument) throws -> [String: CmsJSON] { try XCTUnwrap(site.block(form)) }
    private func kept(_ site: SiteDocument) -> CmsJSON? { site[["mutations", 1, "action"]] }
    /// "Change a job > Pay > Payday", a line for each part, two spaces for each step in.
    private func tree(_ block: [String: CmsJSON], asks: Set<Int>? = nil) -> String {
        SiteForm.parts(of: block, asks: asks).map { String(repeating: "  ", count: $0.depth) + $0.title }.joined(separator: "\n")
    }

    // MARK: - As a block, and back

    func testAFormIsABlockOfItsOwnKind() throws {
        let block = try block(try site())
        XCTAssertEqual([block.string("type"), block.string("name"), block.string("id")], ["form", "Change a job", "form:edit_job"])
        XCTAssertEqual(CmsJSON.object(block)[["props", "inputs", 1, "label"]], .string("Job"))
        XCTAssertEqual(CmsJSON.object(block)[["props", "title"]], .string("{name}"))
        XCTAssertNil(try site().block(SiteBlockRef(form: "gone", over: "p")))
        XCTAssertNil(try site().block(SiteBlockRef(form: "other", over: "p")), "it asks for nothing")
    }

    /// What is only shown (the word on a button, a choice's saved value as its words) is not written down with something else.
    func testAChangeWritesThatAndNothingElse() throws {
        let whole = try json(Self.action)
        var one = try site()
        XCTAssertTrue(one.set(form, ["props", "inputs", 1, "label"], to: .string("Workplace")))
        XCTAssertEqual(kept(one), whole.setting(["inputs", 1, "label"], to: .string("Workplace")))
        XCTAssertEqual(one[["mutations", 1, "sql"]], .string("UPDATE …"))

        var two = try site()
        two.set(form, ["props", "title"], to: .string("Your job"))
        XCTAssertEqual(kept(two), whole.setting(["form", "title"], to: .string("Your job")))

        var three = try site()
        XCTAssertEqual(CmsJSON.object(try block(three))[["props", "submitLabel"]], .string("Save"), "a tap on Save finds what would change it")
        three.set(form, ["props", "submitLabel"], to: .string("Save"))
        XCTAssertEqual(kept(three), whole)
        three.set(form, ["props", "submitLabel"], to: .string("Done"))
        XCTAssertEqual(kept(three), whole.setting(["form", "submitLabel"], to: .string("Done")))

        var four = try site()
        XCTAssertEqual(CmsJSON.object(try block(four))[["props", "inputs", 6, "options", "choices", 0, "label"]], .string("Monday"))
        four.set(form, ["props", "inputs", 6, "options", "choices", 0, "label"], to: .string("Mondays"))
        XCTAssertEqual(kept(four), whole.setting(["inputs", 6, "options", "choices", 0, "label"], to: .string("Mondays")))
        XCTAssertEqual(kept(four)?[["inputs", 6, "options", "choices", 0, "value"]], .string("Monday"), "what it is saved as stays")

        var five = try site()
        five.set(form, ["name"], to: .string("Edit a job"))
        XCTAssertEqual(five[["mutations", 1, "name"]], .string("Edit a job"))
        XCTAssertEqual(kept(five), whole)
    }

    func testAFormWithNoLayoutAndOneWithNoHeader() throws {
        var bare = try site(#"{"inputs":[{"name":"note","type":"string"}]}"#)
        XCTAssertEqual(tree(try block(bare)), "Change a job\n  Note")
        bare.set(form, ["props", "inputs", 0, "label"], to: .string("A note"))
        XCTAssertEqual(kept(bare), try json(#"{"inputs":[{"name":"note","type":"string","label":"A note"}]}"#), "it is given no layout for that")

        var plain = try site(#"{"form":{"masthead":false},"inputs":[]}"#)
        XCTAssertEqual(CmsJSON.object(try block(plain))[["props", "masthead"]], .string("none"))
        plain.set(form, ["props", "title"], to: .string("Hello"))
        XCTAssertEqual(kept(plain), try json(#"{"form":{"masthead":false,"title":"Hello"},"inputs":[]}"#))
    }

    func testItIsSavedAndUndoneWithThePages() throws {
        let before = try site()
        var after = before
        after.set(form, ["props", "inputs", 1, "label"], to: .string("Workplace"))
        XCTAssertEqual(Array(after.parts(differingFrom: before).keys), ["mutations"])
        XCTAssertEqual(before.keepingIdentity(of: after)[["mutations"]], before[["mutations"]])
    }

    // MARK: - The tree

    func testWhatIsOnAFormInsideWhat() throws {
        XCTAssertEqual(tree(try block(try site())), """
        Change a job
          Job
          Industry
          Pay
            Rate
            Side by side
              Starts
              Ends
            Payday
            Total
          Overtime rules
        """, "a card with one box on it is that box; what is hidden isn't there; nor is one that nothing lays out, till a phone says so")
        // The page gave it its job, and Breaks comes after what is laid out.
        XCTAssertEqual(tree(try block(try site()), asks: [2, 3, 4, 7]), """
        Change a job
          Industry
          Pay
            Rate
            Starts
            Total
          Overtime rules
          Breaks
            From
            Paid
        """)
    }

    func testStepsHoldSections() throws {
        let site = try site(#"{"form":{"steps":[{"title":"Job","sections":[{"items":["a"]}]},{"question":"How much is {a}?","sections":[{"heading":"Pay","items":["b","c"]},{"items":["d"]}]},{"sections":[]}]},"inputs":[{"name":"a"},{"name":"b"},{"name":"c"},{"name":"d"}]}"#)
        XCTAssertEqual(tree(try block(site)), "Change a job\n  Job\n    A\n  How much is\n    Pay\n      B\n      C\n    D\n  Step 3")
        XCTAssertEqual(CmsJSON.object(try block(site))[["props", "steps", 0, "nextLabel"]], .string("Continue"))
        XCTAssertNil(CmsJSON.object(try block(site))[["props", "steps", 2, "nextLabel"]], "the last one saves")
        var next = site
        next.set(form, ["props", "steps", 1, "question"], to: .string("How much?"))
        XCTAssertEqual(kept(next), kept(site)?.setting(["form", "steps", 1, "question"], to: .string("How much?")))
    }

    func testAListDrawnByAnEditorOfItsOwnKeepsItsPartsToItself() throws {
        let site = try site(#"{"inputs":[{"name":"extras","type":"list","listEditor":"extras","fields":[{"name":"minor_units","type":"integer"}]}]}"#)
        XCTAssertEqual(tree(try block(site)), "Change a job\n  Extras")
    }

    // MARK: - Moving

    private func part(_ title: String, _ block: [String: CmsJSON]) throws -> SiteFormPart { try XCTUnwrap(SiteForm.parts(of: block).first { $0.title == title }) }
    private func moved(_ title: String, by step: Int, _ block: [String: CmsJSON]) throws -> [String: CmsJSON] {
        let part = try part(title, block), to = try XCTUnwrap(SiteForm.step(part, by: step, in: block))
        return try XCTUnwrap(SiteForm.moving(part, to: to, in: block)).block
    }
    private func names(_ block: [String: CmsJSON]) -> [String] { SiteForm.parts(of: block).filter { $0.kind != .form }.map(\.title) }

    func testUpAndDownAPlaceAtATime() throws {
        let block = try block(try site())
        XCTAssertEqual(names(try moved("Industry", by: -1, block)).prefix(2), ["Industry", "Job"])
        XCTAssertNil(SiteForm.step(try part("Job", block), by: -1, in: block))
        XCTAssertEqual(names(try moved("Payday", by: -1, block)), ["Job", "Industry", "Pay", "Rate", "Payday", "Side by side", "Starts", "Ends", "Total", "Overtime rules"])
        // Out of the section at its top, on a card of its own; and out of the row.
        let out = try moved("Rate", by: -1, block)
        XCTAssertEqual(tree(out).split(separator: "\n").prefix(5), ["Change a job", "  Job", "  Industry", "  Rate", "  Pay"])
        XCTAssertEqual(names(try moved("Starts", by: -1, block)), ["Job", "Industry", "Pay", "Rate", "Starts", "Ends", "Payday", "Total", "Overtime rules"], "one alone stands beside nothing")
        XCTAssertEqual(names(try moved("Pay", by: 1, block)), ["Job", "Industry", "Overtime rules", "Pay", "Rate", "Side by side", "Starts", "Ends", "Payday", "Total"])
    }

    func testABoxGoesWhereItIsLetGoOf() throws {
        let block = try block(try site()), parts = SiteForm.parts(of: block)
        func drop(_ title: String, before other: String) throws -> [String] {
            let gap = try XCTUnwrap(parts.firstIndex { $0.title == other }), part = try part(title, block)
            guard let to = SiteForm.target(parts, moving: part, to: gap), let next = SiteForm.moving(part, to: to, in: block) else { return [] }
            return tree(next.block).split(separator: "\n").map(String.init)
        }
        XCTAssertEqual(try drop("Job", before: "Payday"), ["Change a job", "  Industry", "  Pay", "    Rate", "    Side by side", "      Starts", "      Ends", "    Job", "    Payday", "    Total", "  Overtime rules"])
        XCTAssertEqual(try drop("Job", before: "Rate")[2...4], ["  Pay", "    Job", "    Rate"], "the first place in a section is under its own line")
        XCTAssertEqual(try drop("Payday", before: "Industry").prefix(4), ["Change a job", "  Job", "  Payday", "  Industry"], "between two cards it has one of its own")
        XCTAssertEqual(try drop("Job", before: "Ends")[4...7], ["    Side by side", "      Starts", "      Job", "      Ends"])
        XCTAssertEqual(try drop("Pay", before: "Industry").prefix(3), ["Change a job", "  Job", "  Pay"])
        XCTAssertEqual(try drop("Job", before: "Industry"), [], "it is there already")
        XCTAssertEqual(try drop("Total", before: "Industry").prefix(4), ["Change a job", "  Job", "  Total", "  Industry"])
    }

    /// However things are moved about, everything that was on the form is on it once, and what was picked is what moved.
    func testNothingIsLostWhereverItGoes() throws {
        let steps = #"{"form":{"steps":[{"title":"One","sections":[{"items":["a"]},{"heading":"Two","items":["b",{"row":["c","d"]}]}]},{"title":"Three","sections":[{"items":[{"link":{"title":"L"}},"e"]}]}]},"inputs":[{"name":"a"},{"name":"b"},{"name":"c"},{"name":"d"},{"name":"e"}]}"#
        let flat = #"{"inputs":[{"name":"a"},{"name":"b"},{"name":"c"}]}"#
        var moves = 0
        for action in [Self.action, steps, flat] {
            let block = try block(try site(action)), parts = SiteForm.parts(of: block)
            func boxes(_ block: [String: CmsJSON]) -> [String] { SiteForm.parts(of: block).filter { [.box, .link, .sum].contains($0.kind) }.map(\.title).sorted() }
            for part in parts {
                for gap in 0...parts.count {
                    guard let to = SiteForm.target(parts, moving: part, to: gap), let next = SiteForm.moving(part, to: to, in: block) else { continue }
                    moves += 1
                    XCTAssertEqual(boxes(next.block), boxes(block), "\(part.title) to \(gap)")
                    XCTAssertEqual(CmsJSON.object(next.block)[next.path]?.objectValue.map { SiteForm.called(at: next.path, in: next.block)?.title ?? "\($0)" }, part.kind == .row ? CmsJSON.object(next.block)[next.path]?.objectValue.map { SiteForm.called(at: next.path, in: next.block)?.title ?? "\($0)" } : part.title.hasPrefix("Section") ? SiteForm.called(at: next.path, in: next.block)?.title : part.title, "\(part.title) to \(gap)")
                    // No card is left with nothing on it.
                    XCTAssertFalse("\(next.block)".contains("\u{0}"))
                    for list in SiteForm.parts(of: next.block) where list.kind == .section && list.title.hasPrefix("Section") { XCTAssertGreaterThan(list.boxes.count + list.count, 0) }
                }
            }
        }
        XCTAssertGreaterThan(moves, 150)
    }

    // MARK: - Its settings

    private func labels(_ box: Int, _ catalogue: SiteBlockCatalogue) throws -> [String] {
        let block = try block(try site()), item = try XCTUnwrap(SiteItem(SitePart(path: ["props", "inputs", .index(box)]), in: block))
        return try XCTUnwrap(catalogue["form"]).fields(at: item.path, in: block).map(\.label)
    }

    func testABoxIsAskedForWhatThatSortOfBoxHas() async throws {
        let catalogue = await SiteBlockCatalogue.bundled()
        XCTAssertNotNil(catalogue["form"])
        XCTAssertFalse(catalogue.types.contains { $0.type == "form" }, "it is offered as no block")
        let typed = try labels(1, catalogue), picked = try labels(2, catalogue), number = try labels(3, catalogue), list = try labels(7, catalogue)
        for every in [typed, picked, number, list] { XCTAssertTrue(["Name", "Line under it", "Has to be filled in", "Shown"].allSatisfy(every.contains), "\(every)") }
        XCTAssertTrue(typed.contains("Takes several lines") && !picked.contains("Takes several lines") && !number.contains("Takes several lines"))
        XCTAssertTrue(picked.contains("Chosen from") && !typed.contains("Chosen from"))
        XCTAssertTrue(list.contains("What each one asks for") && !typed.contains("What each one asks for"))
        // What it is saved as is nobody's to change here.
        for every in [typed, picked, number, list] { XCTAssertTrue(Set(every).isDisjoint(with: ["Type", "Saved as", "Validation", "References"])) }
        let shape = try XCTUnwrap(catalogue["form"]).fields(at: ["props", "inputs", 1], in: try block(try site()))
        XCTAssertTrue(Set(shape.map(\.key)).isDisjoint(with: ["name", "type", "hidden", "references", "fromComputed"]))
    }

    /// Of all the ways a box can be drawn, only those for its sort.
    func testLooksAreThoseOfItsSort() async throws {
        let catalogue = await SiteBlockCatalogue.bundled(), block = try block(try site()), type = try XCTUnwrap(catalogue["form"])
        func looks(_ box: Int) -> [String] {
            guard let field = type.fields(at: ["props", "inputs", .index(box)], in: block).first(where: { $0.key == "look" }), case .choice(let options, _) = field.settled(for: nil).kind else { return [] }
            return options.map(\.value)
        }
        XCTAssertTrue(looks(3).contains("stepper"))
        XCTAssertFalse(looks(1).contains("stepper"))
        XCTAssertFalse(looks(1).contains("checkbox"))
    }

    /// Words further in a box's settings are called by what they say, and a text that is only how the form works by nothing.
    func testWordsFurtherInHaveNamesOfTheirOwn() async throws {
        let catalogue = await SiteBlockCatalogue.bundled(), type = try XCTUnwrap(catalogue["form"])
        let block = try block(try site(#"""
        {"form":{"presets":{"querySlug":"saved","day":"starts","fills":["starts"],"save":{"mutationSlug":"keep","label":"Save this entry to use again"}}},
         "inputs":[{"name":"breaks","type":"list","after":{"input":"starts","message":"It ends before it starts"},
           "durationList":{"seconds":"s","flag":"paid","presets":[900],"onLabel":"Paid","question":{"field":"asked","text":"Was it paid?","onLabel":"Yes"}},
           "conditional":{"on":"kind","cases":[{"in":["6"],"options":{"strict":true,"choices":[{"value":"this","label":"Upcoming payday"}]}},{"in":["4"],"validation":{"min":1,"message":"From 1 to 6"}}]},
           "optionsQuery":{"querySlug":"jobs","valueColumn":"id","labelColumn":"name","fills":{"job_id":"job"},"suggest":{"querySlug":"usual","valueColumn":"id","note":"Your usual"}},
           "phoneCalendar":{"from":"a","to":"b","known":{"querySlug":"known","label":"{words}","hide":"Hide those here"}}}]}
        """#))
        func name(_ path: [SiteKey]) -> String? { type.name(ofText: ["props", "inputs", 0] + path, in: block) }
        XCTAssertEqual(name(["durationList", "onLabel"]), "Switched on, it says")
        XCTAssertEqual(name(["durationList", "question", "text"]), "Asks")
        XCTAssertEqual(name(["after", "message"]), "When it’s too early")
        XCTAssertEqual(name(["conditional", "cases", 1, "validation", "message"]), "When it isn’t right")
        XCTAssertEqual(name(["conditional", "cases", 0, "options", "choices", 0, "label"]), "Choice")
        XCTAssertEqual(name(["optionsQuery", "suggest", "note"]), "Under a suggested one")
        XCTAssertEqual(name(["phoneCalendar", "known", "hide"]), "Switch to leave out those it has")
        XCTAssertEqual(type.name(ofText: ["props", "presets", "save", "label"], in: block), "Button to save one")
        for wiring: [SiteKey] in [["durationList", "flag"], ["after", "input"], ["conditional", "on"], ["conditional", "cases", 0, "in", 0], ["conditional", "cases", 0, "options", "choices", 0, "value"],
                                  ["optionsQuery", "fills", "job_id"], ["optionsQuery", "suggest", "querySlug"], ["phoneCalendar", "known", "label"]] { XCTAssertNil(name(wiring), "\(wiring)") }
    }

    // MARK: - When a box shows

    func testWhenABoxShowsInWords() throws {
        let boxes = SiteForm.boxes(in: try block(try site())).compactMap { SiteFormBox($0) { $0 == "industries" ? [["id": .number(3), "name": .string("Hospitality")]] : nil } }
        func box(_ name: String) -> SiteFormBox? { boxes.first { $0.name == name } }
        let industry = try XCTUnwrap(SiteAnswer(try json(#"{"input":"industry","in":["3"]}"#)))
        XCTAssertEqual(industry.words(box("industry")), "“Industry” is Hospitality")
        XCTAssertEqual(SiteAnswer("day", .isOne(of: ["Monday", "last"])).words(box("day")), "“Payday” is Monday or The last day")
        XCTAssertEqual(SiteAnswer("name", .empty).words(box("name")), "“Job” is empty")
        XCTAssertEqual(SiteAnswer("a_box", .filled).words(nil), "“A box” is filled in")
        for kept in [#"{"input":"a","in":["1","2"]}"#, #"{"input":"a","filled":false}"#, #"{"input":"a","filled":true}"#, #"{"input":"a","future":true}"#] {
            XCTAssertEqual(SiteAnswer(try json(kept))?.json, try json(kept))
        }
        XCTAssertNil(SiteAnswer(try json(#"{"column":"a","equals":1}"#)))
    }

    // MARK: - Where it opens, and what Publish says

    func testThePagesItOpensFrom() throws {
        let site = try site(pages: #"""
        [{"id":"p","slug":"job","blocks":{"items":[{"id":"b","type":"cards","props":{"items":[{"card":{"tap":{"open":{"form":{"mutationSlug":"edit_job"}}}}}]}}]}},
         {"id":"q","slug":"shifts","blocks":{"items":[{"id":"c","type":"actionButton","props":{"mutationSlug":"edit_job"}}]}},
         {"id":"r","slug":"other","blocks":{"items":[{"id":"d","type":"text","props":{"content":"edit_job","deleteMutationSlug":"edit_job"}}]}}]
        """#)
        XCTAssertEqual(site.pages(opening: "edit_job"), ["p", "q"], "naming it in words opens nothing, and nor does deleting with it")
    }

    func testPublishSaysWhatChangedOnAForm() async throws {
        let catalogue = await SiteBlockCatalogue.bundled(), before = try site()
        func said(_ change: (inout SiteDocument) -> Void) -> [String] { var now = before; change(&now); return now.differences(onForm: "edit_job", since: before, catalogue: catalogue) }
        XCTAssertEqual(said { _ in }, [])
        XCTAssertEqual(said { $0.set(self.form, ["props", "inputs", 1, "label"], to: .string("Workplace")) }, ["“Job” is now “Workplace”"])
        XCTAssertEqual(said { $0.set(self.form, ["props", "inputs", 1, "required"], to: .bool(false)) }, ["“Job”: Has to be filled in"])
        XCTAssertEqual(said { $0.set(self.form, ["props", "title"], to: .string("Job")); $0.set(self.form, ["props", "submitLabel"], to: .string("Done")) }, ["Title, Save button"])
        XCTAssertEqual(said { $0.set(self.form, ["props", "sections", 2, "heading"], to: .string("Money")) }, ["“Money”: Heading"])
        XCTAssertEqual(said { site in
            guard let block = site.block(self.form), let part = SiteForm.parts(of: block).first(where: { $0.title == "Industry" }), let next = SiteForm.moving(part, to: .init(list: SiteForm.sections, index: 0), in: block) else { return }
            site.changeForm("edit_job") { $0 = next.block }
        }, ["Its boxes in another order"])
        var now = before
        now.set(form, ["props", "inputs", 1, "label"], to: .string("Workplace"))
        let report = SiteReport(SiteReview(changes: [try XCTUnwrap(SiteChange(json: try json(#"{"path":"mutations.edit_job","label":"edit_job","kind":"modified"}"#)))], conflicts: [], problems: []), now: now, before: before, catalogue: catalogue)
        XCTAssertEqual(report.changes.map(\.title), ["Form “Change a job”"])
        XCTAssertEqual(report.changes.first?.details, ["“Job” is now “Workplace”"])
    }
}
