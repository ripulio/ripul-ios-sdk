import CryptoKit
import XCTest
import RipulTestSupport
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

/// Load the actual external definitions at run time. Both domains execute in
/// one XCTest method and one process, including the same form resolution code.
final class CmsRecordEditSessionTests: XCTestCase {
    typealias Runner = CmsApiOperationRunner
    typealias Row = Runner.Row
    typealias Failure = Runner.Failure

    static func fixture(_ name: String) throws -> Row {
        let file = name + ".example.json"
        guard let url = RepositoryFixtures.find([
            ".cms-operation-fixtures/" + file,
            "packages/shared-types/src/" + file,
            "chrome-extension/packages/shared-types/src/" + file
        ], from: #filePath) else {
            throw XCTSkip("The shared examples (packages/shared-types) aren't part of this checkout.")
        }
        return try JSONDecoder().decode(Row.self, from: Data(contentsOf: url))
    }

    /// The fake service owns totals and version increments. Receipts have to
    /// come through the configured HTTP and QuickJS steps to reach the form.
    final class Service {
        var calls: [Runner.Request] = []
        var extra = 0.0, payAdjustment = 0.0
        var quantity = 2.0, version = 1.0, po = "PO-1"
        var note = "Original private text"
        var failReadback = false, refuse = false, dropReply = false
        var changeNoteAfterWrite = false
        var refusalOnClose = false, loseClose = false, wrongCloseKey = false
        /// The next change never reaches the service.
        var loseRequest = false
        /// A last command that was accepted takes the order out of reach, as a real one does.
        var closes = false, closed = false
        var breaks: [CmsJSON] = []
        var nextID = 500.0
        let shift: Bool
        let definition: CmsRenderDefinition
        let slug: String
        let origin: String
        let row: Row
        let seed: Row

        init(shift: Bool) throws {
            self.shift = shift
            let bundle = try CmsRecordEditSessionTests.fixture("cmsRecordEditSession")
            let slug = shift ? "shift_edit_session" : "order_edit_session"
            self.slug = slug
            var site = try XCTUnwrap(bundle.values.compactMap(\.objectValue).first { site in
                (try? CmsOperationValues.objects(site["recordEditSessions"]).first?.string("slug")) == slug
            })
            site["id"] = .string("offline")
            definition = try JSONDecoder().decode(CmsRenderDefinition.self, from: JSONEncoder().encode(site))
            let plans = try CmsOperationValues.objects(site["apiOperations"])
            let write = try XCTUnwrap(plans.first { $0.string("kind") == "write" })
            origin = try XCTUnwrap(CmsOperationValues.strings(write["allowedOrigins"]).first)
            if shift {
                let input = try XCTUnwrap(definition.functions?.flatMap { $0.tests ?? [] }.first { $0.input["groups"] != nil }?.input)
                seed = try XCTUnwrap(CmsOperationValues.lookup(.object(input), "groups.0.track_hours.0")?.objectValue)
                row = ["id": .number(226), "job_id": .number(21), "report_status": .string("worked"), "day": .string("2024-11-17")]
            } else {
                seed = [:]
                row = ["id": .number(501)]
            }
        }

        var host: Runner.Host {
            .init(origin: origin, session: ["jobIds": .array([.number(21)])], readPrivate: { [self] _, record, raw in
                let path = shift ? "all_workplace_data.0.track_hours.0" : "order"
                guard let reply = raw[shift ? "fetch" : "fetch_order"],
                      let item = CmsOperationValues.lookup(.object(reply), path)?.objectValue,
                      item["id"] == record["id"], let privateValue = item[shift ? "notes" : "internal_note"]
                else { return nil }
                return [shift ? "notes" : "internalNote": privateValue]
            }, send: { [self] in try send($0) })
        }

        var methods: [String] { calls.map(\.method) }

        func send(_ request: Runner.Request) throws -> Row {
            calls.append(request)
            if request.method == "GET" {
                if failReadback { failReadback = false; throw URLError(.timedOut) }
                if !shift {
                    XCTAssertTrue(["/api/v1/orders/501","/api/v1/orders/502"].contains(request.path))
                    let subtotal = quantity * 2000
                    if closed { return ["success": .bool(true)] }
                    return ["success": .bool(true), "order": .object([
                        "id": .number(501), "version": .number(version), "quantity": .number(quantity),
                        "po_number": .string(po), "discount_code": .string("SAVE10"), "internal_note": .string(note),
                        "unit_price_pence": .number(2000), "subtotal_pence": .number(subtotal),
                        "discount_pence": .number(subtotal / 10), "total_pence": .number(subtotal * 0.9)
                    ])]
                }
                XCTAssertEqual(request.path, "/api/v1/calendar_views/get_multiple_workplaces.json")
                XCTAssertEqual(request.query["workplace_ids[]"], "21")
                let seconds = 14400 - breaks.reduce(0.0) { $0 + ($1.objectValue?.double("total_break_time") ?? 0) }
                let pay = (seconds / 3600 * 1250).rounded() / 100 + extra + payAdjustment
                var record = seed
                record["extra_earning"] = .number(extra)
                record["total_payable_time"] = .number(seconds)
                record["total_earning"] = .string(String(format: "%.2f", pay))
                record["notes"] = .string(note)
                record["shift_breaks"] = .array(breaks)
                return ["success": .bool(true), "all_workplace_data": .array([.object([
                    "workplace": .object(["id": .number(21)]), "total_hours": .number(seconds),
                    "total_earnings": .number(pay), "track_hours": .array([.object(record)]),
                    "rota_details": .object(["rota": .array([])])
                ])])]
            }
            if !shift && ["POST", "DELETE"].contains(request.method) {
                XCTAssertEqual(request.body?["version"], .number(version))
                XCTAssertEqual(Set(request.body?.keys.map { $0 } ?? []), ["version"])
                if refusalOnClose { return ["success": .bool(false)] }
                if loseRequest { loseRequest = false; throw URLError(.timedOut) }
                closed = closes
                if loseClose { loseClose = false; throw URLError(.networkConnectionLost) }
                return ["success": .bool(true), "id": .number(wrongCloseKey ? 502 : 501), "done": .bool(true)]
            }
            if refuse { return ["success": .bool(false)] }
            if loseRequest { loseRequest = false; throw URLError(.timedOut) }
            if shift {
                XCTAssertEqual(request.method, "PUT")
                XCTAssertEqual(request.path, "/api/v1/track_hours/226/update_v2_track_hour.json")
                let patch = try XCTUnwrap(request.body?.object("track_hour"))
                note = patch.string("notes") ?? note
                extra = patch.double("extra_earning") ?? extra
                for var entry in try CmsOperationValues.objects(patch["shift_breaks_attributes"]) {
                    if entry.bool("_destroy") == true {
                        breaks.removeAll { $0.objectValue?["id"] == entry["id"] }
                    } else {
                        entry["id"] = .number(nextID)
                        nextID += 1
                        breaks.append(.object(entry))
                    }
                }
            } else {
                XCTAssertEqual(request.method, "PATCH")
                XCTAssertEqual(request.path, "/api/v1/orders/501")
                let patch = try XCTUnwrap(request.body?.object("order"))
                quantity = try XCTUnwrap(patch.double("quantity"))
                po = try XCTUnwrap(patch.string("po_number"))
                note = patch.string("internal_note") ?? note
                version += 1
            }
            if changeNoteAfterWrite { note = "Different private edit" }
            if dropReply { dropReply = false; throw URLError(.networkConnectionLost) }
            return ["success": .bool(true), shift ? "track_hour" : "order": .object([
                "id": row["id"]!, "state": .string("Completed"), "workplace_id": .number(21)
            ])]
        }
    }

    @MainActor
    private func bind(_ service: Service) throws -> (CmsRuntime, CmsMutationDef) {
        var config = CmsClientConfig(getToken: { nil })
        config.operationHost = service.host
        let runtime = CmsRuntime(cmsId: "offline", client: CmsClient(config: config))
        var mutation = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {"slug":"edit","action":{"form":{"editSessionSlug":"\(service.slug)","style":"singleCard","sections":[]}}}
        """.utf8))
        mutation.action?.inputs = service.shift ? [
            .init(name: "extra", type: "float"), .init(name: "notes", type: "string"),
            .init(name: "revision", type: "string")
        ] : [
            .init(name: "quantity", type: "integer"), .init(name: "internalNote", type: "string"),
            .init(name: "poNumber", type: "string"), .init(name: "version", type: "integer")
        ]
        runtime.mutationDefs = ["edit": mutation]
        let definition = service.definition
        try runtime.bindOperations(definition.apiOperations, sessions: definition.recordEditSessions, functions: definition.functions)
        XCTAssertTrue(config.recordSources.isEmpty)
        return (runtime, mutation)
    }

    @MainActor
    private func open(_ service: Service, _ context: (CmsRuntime, CmsMutationDef)) async throws -> (Row, CmsRecordSource.Updates) {
        let request = CmsRecordFormRequest(spec: .init(mutationSlug: "edit"), row: service.row)
        let record = try await request.resolved(context.1, client: context.0.client, runner: context.0.operationRunner)
        XCTAssertEqual(record.row, service.row)
        return (try XCTUnwrap(record.sessionFields), try XCTUnwrap(record.updates))
    }

    @MainActor
    func testBothSitesOnOneBinaryFromTappedRowThroughRepriceSaveReopenAndCancel() async throws {
        // A borrowed simulator can return the result bundle without copying
        // the linked products. Identify the binary executing both examples.
        let url = try XCTUnwrap(Bundle(for: Self.self).executableURL)
        let executable = try FileHandle(forReadingFrom: url)
        defer { try? executable.close() }
        var digest = SHA256()
        while let chunk = try executable.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            digest.update(data: chunk)
        }
        let identity = digest.finalize().map { String(format: "%02x", $0) }.joined()
        print("CMS running test bundle SHA256 \(identity)")
        for shift in [true, false] {
            let service = try Service(shift: shift)
            let context = try bind(service)
            let price = "totalPence", watched = shift ? "extra" : "quantity"
            let revision = shift ? "revision" : "version", note = shift ? "notes" : "internalNote"
            let (fields, updates) = try await open(service, context)
            XCTAssertEqual(updates.initial.numbers[price], shift ? 5000 : 3600)
            XCTAssertEqual(fields[note], .string(service.note))
            let inputs = try XCTUnwrap(context.1.action?.inputs)
            var draft = CmsActionForm.draft(inputs, values: fields)
            func submitted() throws -> Row {
                let check = CmsActionForm.validate(inputs, draft: draft)
                XCTAssertTrue(check.ready)
                return check.values
            }
            draft[note] = .text("Save explicitly")
            if !shift { draft["poNumber"] = .text("PO-pending") }
            _ = try await updates.change(submitted())
            XCTAssertEqual(service.methods, ["GET"])
            draft[watched] = .text("4")
            let receipt = try await updates.change(submitted())
            XCTAssertEqual(receipt.numbers[price], shift ? 5400 : 7200)
            XCTAssertNotEqual(fields[revision], receipt.fields[revision])
            XCTAssertNil(receipt.fields[note])
            XCTAssertNil(receipt.fields["poNumber"])
            XCTAssertEqual(service.note, "Original private text")
            XCTAssertEqual(service.po, "PO-1")
            let method = shift ? "PUT" : "PATCH"
            XCTAssertEqual(service.methods, ["GET", method, "GET"])
            do { _ = try await updates.change(submitted()); XCTFail("Expected a stale revision") }
            catch { XCTAssertEqual(error as? Failure, .staleRevision) }
            receipt.merge(into: &draft, inputs: inputs)
            let save = try XCTUnwrap(updates.save)
            let saved = try await save(CmsListSave.parentParams(inputs, values: submitted(), updates: updates))
            XCTAssertEqual(saved.numbers[price], receipt.numbers[price])
            XCTAssertEqual(service.note, "Save explicitly")
            if !shift { XCTAssertEqual(service.po, "PO-pending") }
            do { _ = try await save(submitted()); XCTFail("Closed session wrote again") }
            catch { XCTAssertEqual(error as? Failure, .closed) }
            XCTAssertEqual(service.methods, ["GET", method, "GET", method, "GET"])
            let (reopened, edit) = try await open(service, context)
            XCTAssertEqual(reopened[watched], .number(4))
            XCTAssertEqual(reopened[note], .string("Save explicitly"))
            var next = reopened
            next[watched] = .number(6)
            let repriced = try await edit.change(next)
            XCTAssertEqual(repriced.numbers[price], shift ? 5600 : 10800)
            let before = service.calls.count
            let restored = try await edit.restore()
            XCTAssertEqual(restored.numbers[price], saved.numbers[price])
            XCTAssertEqual(restored.fields[watched], .number(4))
            XCTAssertEqual(Array(service.methods.dropFirst(before)), ["GET", method, "GET"])
            _ = try await edit.restore()
            XCTAssertEqual(service.calls.count, before + 3)
            XCTAssertEqual(service.note, "Save explicitly")
            print("Verified \(shift ? "calendar entry" : "order") on one SDK with real QuickJS: \(service.methods.joined(separator: " "))")
        }
    }

    @MainActor
    func testOpeningChecksMutableLocatorAndKeepsPrivateDisplayLocal() async throws {
        let service = try Service(shift: false)
        var session = try XCTUnwrap(service.definition.recordEditSessions?.first?.objectValue)
        session["mutationSlug"] = .string("edit")
        var binding = try XCTUnwrap(session.object("bindRow"))
        binding["match"] = .array([.object(["field": .string("quantity"), "equals": .object(["ref": .string("$row.expected")])])])
        binding["privateDisplay"] = .object(["caption": .object(["field": .string("internalNote"), "empty": .string("Empty")])])
        session["bindRow"] = .object(binding)
        let host = Runner.Host(origin: service.origin, readPrivate: { _, _, _ in ["internalNote": .string("")] },
                               send: { try service.send($0) })
        let runner = try Runner(siteFunctions: service.definition.functions ?? [],
            apiOperations: service.definition.apiOperations, recordEditSessions: [.object(session)], host: host)
        let update = try XCTUnwrap(session.object("update")?.string("operationSlug"))
        XCTAssertTrue(runner.supports(update, writing: true))
        XCTAssertFalse(runner.acceptsSubmission(update))
        XCTAssertFalse(runner.acceptsSubmission("edit"))
        var row = service.row
        row["expected"] = .number(3)
        do {
            _ = try await runner.resolve(editSessionSlug: service.slug, mutation: "edit", row: row)
            XCTFail("Stale lookup")
        } catch { XCTAssertEqual(error as? Failure, .staleRevision) }
        row["expected"] = .number(2)
        let view = try await runner.resolve(editSessionSlug: service.slug, mutation: "edit", row: row, readOnly: true)
        XCTAssertEqual(view.fields.string("caption"), "Empty")
        XCTAssertNil(view.updates)
        let edit = try await runner.resolve(editSessionSlug: service.slug, mutation: "edit", row: row)
        XCTAssertNil(edit.fields["caption"])
        XCTAssertEqual(edit.fields.string("internalNote"), "")
        _ = try await edit.updates?.change(["quantity": .number(4)])
        _ = try await edit.updates?.restore()
        XCTAssertEqual(service.quantity, 2)
    }

    @MainActor
    func testSeparateLayoutBindsTheDataSiteAndKeepsPrivateMetadataOffTheForm() async throws {
        let service = try Service(shift: false)
        let index = CmsFunctionDef(id: "idx", slug: "api_operations", name: "Index",
            inputs: [.init(name: "origin", type: "string"), .init(name: "key", type: "string")],
            resultType: "string", code: """
              function compute(input) {
                return JSON.stringify({schemaVersion:1,forms:{edit:{source:"line",editSessionSlug:"order_edit_session"}}});
              }
            """)
        var session = try XCTUnwrap(service.definition.recordEditSessions?.first?.objectValue)
        session["mutationSlug"] = .string("edit")
        let host = Runner.Host(origin: service.origin, readPrivate: { _, _, raw in
            guard let text = raw["fetch_order"]?.object("order")?.string("internal_note") else { return nil }
            return ["internalNote": .string(String(text.dropFirst(4))), "prefix": .string(String(text.prefix(4)))]
        }, encodePrivate: { field, value, receipt in
            XCTAssertEqual(field, "internalNote")
            return .string(try XCTUnwrap(receipt.string("prefix")) + XCTUnwrap(value.stringValue))
        }, send: { try service.send($0) })
        service.note = "abc:before"
        let library = try Runner(siteFunctions: (service.definition.functions ?? []) + [index],
            apiOperations: service.definition.apiOperations, recordEditSessions: [.object(session)], host: host)
        var config = CmsClientConfig(getToken: { nil })
        config.operationLibrary = { library }
        XCTAssertTrue(config.recordSources.isEmpty)
        let mutation = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{"slug":"edit"}"#.utf8))
        let spec = try XCTUnwrap(CmsRowFormSpec(.object(["mutationSlug":.string("edit"),"source":.string("line")])))
        let request = CmsRecordFormRequest(spec: spec, row: service.row)
        let detail = try await request.resolved(mutation, client: CmsClient(config: config))
        XCTAssertEqual(detail.row, service.row)
        XCTAssertEqual(detail.sessionFields?.string("internalNote"), "before")
        XCTAssertNil(detail.sessionFields?["prefix"])
        let save = try XCTUnwrap(detail.updates?.save)
        _ = try await save(["internalNote":.string("after")])
        XCTAssertEqual(service.note, "abc:after")
        XCTAssertThrowsError(try library.binding(mutation: "edit", source: "other", declared: nil))
        XCTAssertThrowsError(try library.binding(mutation: "edit", source: "line", declared: "other"))
        config.embeddedRecordLayouts = ["edit"]
        var local = config
        local.operationLibrary = nil
        let inline = try await request.resolved(mutation, client: CmsClient(config: local))
        XCTAssertEqual(inline.row, service.row)
        XCTAssertNil(inline.updates)
        // Never fall back to the embedded version after session expiry.
        config.operationLibrary = { throw Failure.closed }
        do { _ = try await request.resolved(mutation, client: CmsClient(config: config)); XCTFail("Session ended") }
        catch { XCTAssertEqual(error as? Failure, .closed) }
        XCTAssertEqual(service.methods, ["GET","PATCH","GET"])
    }

    @MainActor
    func testPartialNumericReceiptDoesNotHideTheRecordOrInventAmounts() async throws {
        let service = try Service(shift: false)
        var spec = try XCTUnwrap(service.definition.recordEditSessions?.first?.objectValue)
        var receipt = try XCTUnwrap(spec.object("receipt"))
        var numbers = try XCTUnwrap(receipt.object("numbers"))
        numbers["omitted"] = .object(["ref": .string("$record.unavailable")])
        numbers["unknown"] = .null
        numbers["text"] = .string("0")
        numbers["free"] = .number(0)
        receipt["numbers"] = .object(numbers)
        spec["receipt"] = .object(receipt)
        let library = try Runner(functions: service.definition.functions ?? [],
            apiOperations: service.definition.apiOperations ?? [], recordEditSessions: [.object(spec)], host: service.host)
        let detail = try await library.resolve(editSessionSlug: service.slug, mutation: "edit", row: service.row)
        let updates = try XCTUnwrap(detail.updates)
        let change = try await updates.change(["quantity": .number(4)])
        let cancel = try await updates.restore()
        for (result, total) in [(updates.initial, 3600.0), (change, 7200.0), (cancel, 3600.0)] {
            XCTAssertEqual(result.numbers["totalPence"], total)
            XCTAssertEqual(result.numbers["free"], 0)
            XCTAssertNil(result.numbers["omitted"])
            XCTAssertNil(result.numbers["unknown"])
            XCTAssertNil(result.numbers["text"])
        }
    }

    @MainActor
    func testClosingTheSharedLibraryRevokesRetainedFormAndCachedRead() async throws {
        let service = try Service(shift: false)
        let context = try bind(service)
        let (_, updates) = try await open(service, context)
        let runner = try XCTUnwrap(context.0.operationRunner)
        _ = try await updates.change(["quantity": .number(4)])
        let before = service.methods
        await runner.close()
        do { _ = try await updates.restore(); XCTFail("Restored after sign-out") }
        catch { XCTAssertEqual(error as? Failure, .closed) }
        do { _ = try await updates.save?([:]); XCTFail("Saved after sign-out") }
        catch { XCTAssertEqual(error as? Failure, .closed) }
        do { _ = try await open(service, context); XCTFail("Loaded after sign-out") }
        catch { XCTAssertEqual(error as? Failure, .closed) }
        XCTAssertEqual(service.methods, before)
        XCTAssertEqual(service.quantity, 4)
    }

    /// A change the service took, whose answer was lost: whatever is pressed next reads the record first, with the numbers the
    /// service gave what was added, and never sends it twice.
    @MainActor
    func testALostReadbackIsSettledByReadingAgainWhateverIsPressedNext() async throws {
        for cancelling in [false, true] {
            let service = try Service(shift: true)
            let (initial, updates) = try await open(service, bind(service))
            var draft = initial
            draft["breaks"] = .array([.object(["total_break_time": .number(900), "is_paid_break": .bool(false),
                                              "break_type": .string("quick_break")])])
            service.failReadback = true
            do { _ = try await updates.change(draft); XCTFail("Expected an unconfirmed edit") }
            catch {
                XCTAssertEqual(error as? Failure, .unconfirmed)
                let said = await updates.words(error)
                XCTAssertEqual(said, "There was no answer, so this may not have been saved. Try again.")
            }
            XCTAssertEqual(service.breaks.count, 1)
            if cancelling {
                let receipt = try await updates.restore()
                XCTAssertEqual(receipt.numbers["totalPence"], 5000)
                XCTAssertTrue(service.breaks.isEmpty)
                XCTAssertEqual(service.methods, ["GET","PUT","GET","GET","PUT","GET"])
            } else {
                let saved = try await updates.save?(draft)
                XCTAssertEqual(saved?.numbers["totalPence"], 4688)
                XCTAssertEqual(service.breaks.count, 1)
                XCTAssertEqual(service.methods, ["GET","PUT","GET","GET"])
            }
        }
    }

    /// The same of an order, whose draft still has the version from before: it got through and is not sent again, or it never
    /// arrived and is. Either way the form, and any other of the order, goes on.
    @MainActor
    func testALostChangeIsSentAgainOnlyIfItNeverArrived() async throws {
        for (arrived, live) in [(true, false), (true, true), (false, false), (false, true)] {
            let service = try Service(shift: false)
            let context = try bind(service)
            let (initial, updates) = try await open(service, context)
            var draft = initial
            draft["quantity"] = .number(4)
            draft["poNumber"] = .string("PO-2")
            service.dropReply = arrived
            service.failReadback = arrived
            service.loseRequest = !arrived
            let press = live ? updates.change : try XCTUnwrap(updates.save)
            do { _ = try await press(draft); XCTFail("Nothing was lost") }
            catch { XCTAssertEqual(error as? Failure, .uncertain) }
            let before = service.calls.count
            let receipt = try await press(draft)
            XCTAssertEqual(receipt.numbers["totalPence"], 7200)
            XCTAssertEqual(receipt.fields["version"], .number(2))
            XCTAssertEqual(service.quantity, 4)
            XCTAssertEqual(service.version, 2, "it is made once")
            XCTAssertEqual(Array(service.methods.dropFirst(before)), arrived ? ["GET"] : ["GET","PATCH","GET"])
            let (_, second) = try await open(service, context)
            _ = try await second.change(["quantity": .number(5)])
            XCTAssertEqual(service.quantity, 5)
        }
    }

    /// Somebody else has changed it since. It is left as it is, and opened again it can be changed.
    @MainActor
    func testALostChangeNeverGoesOverSomebodyElses() async throws {
        let service = try Service(shift: false)
        let context = try bind(service)
        let (_, updates) = try await open(service, context)
        service.loseRequest = true
        do { _ = try await updates.change(["quantity": .number(4)]); XCTFail("Nothing was lost") }
        catch { XCTAssertEqual(error as? Failure, .uncertain) }
        service.quantity = 9
        service.version += 1
        for _ in 1...2 {
            do { _ = try await updates.save?(["quantity": .number(4)]); XCTFail("Went over another change") }
            catch { XCTAssertEqual(error as? Failure, .conflict) }
        }
        XCTAssertEqual(service.quantity, 9)
        XCTAssertEqual(service.methods.filter { $0 != "GET" }, ["PATCH"])
        let (reopened, edit) = try await open(service, context)
        XCTAssertEqual(reopened["quantity"], .number(9))
        _ = try await edit.change(["quantity": .number(4)])
        XCTAssertEqual(service.quantity, 4)
    }

    /// With no connection to look with, it says so, and looks again at the next press.
    @MainActor
    func testALostChangeWaitsForTheConnectionToLookWith() async throws {
        let service = try Service(shift: false)
        let (initial, updates) = try await open(service, bind(service))
        var draft = initial
        draft["quantity"] = .number(4)
        service.dropReply = true
        service.failReadback = true
        do { _ = try await updates.save?(draft); XCTFail("Nothing was lost") }
        catch { XCTAssertEqual(error as? Failure, .uncertain) }
        service.failReadback = true
        do { _ = try await updates.save?(draft); XCTFail("There was no answer") }
        catch {
            XCTAssertEqual((error as? URLError)?.code, .timedOut)
            let said = await updates.words(error)
            XCTAssertEqual(said, URLError(.timedOut).localizedDescription)
        }
        _ = try await updates.save?(draft)
        XCTAssertEqual(service.quantity, 4)
        XCTAssertEqual(service.version, 2)
    }

    @MainActor
    func testForeignChangesAndPrivateReadbackAreNeverOverwritten() async throws {
        for changePrivate in [false, true] {
            let service = try Service(shift: false)
            let (_, updates) = try await open(service, bind(service))
            service.changeNoteAfterWrite = changePrivate
            do {
                _ = try await updates.change(["quantity": .number(3)])
                XCTAssertFalse(changePrivate)
            } catch { XCTAssertTrue(changePrivate); XCTAssertEqual(error as? Failure, .unconfirmed) }
            if !changePrivate { service.version += 1 }
            do { _ = try await updates.restore(); XCTFail("Expected a conflict") }
            catch { XCTAssertEqual(error as? Failure, .conflict) }
            XCTAssertEqual(service.methods, ["GET","PATCH","GET","GET"])
        }
    }

    @MainActor
    func testClearPrivateFieldWithoutOverwritingAnotherRecord() async throws {
        let service = try Service(shift: false)
        let context = try bind(service)
        let (initial, updates) = try await open(service, context)
        var draft = initial
        draft["internalNote"] = .null
        _ = try await updates.save?(draft)
        XCTAssertEqual(service.note, "")
        XCTAssertEqual(service.calls.first { $0.method == "PATCH" }?.body?.object("order")?["internal_note"], .string(""))
        let guardRow: Row = ["id": .number(502)]
        let runner = try XCTUnwrap(context.0.operationRunner)
        do { _ = try await runner.resolve(editSessionSlug: service.slug, mutation: "edit", row: guardRow); XCTFail() }
        catch { XCTAssertEqual(error as? Failure, .invalidReply) }
        XCTAssertEqual(service.methods, ["GET","PATCH","GET","GET"])
    }

    @MainActor
    func testFormSaveAfterRepriceKeepsIdentityAndDoesNotReplay() async throws {
        for service in [try Service(shift: true), try Service(shift: false)] {
            let context = try bind(service)
            let (fields, updates) = try await open(service, context)
            var inputs = try XCTUnwrap(context.1.action?.inputs)
            var identity = CmsActionInputDef(name: "id", type: "integer", required: true)
            identity.hidden = true
            inputs.append(identity)
            var draft = CmsActionForm.draft(inputs, values: fields)
            draft[service.shift ? "extra" : "quantity"] = .text("4")
            let live = CmsActionForm.validate(inputs, draft: draft)
            XCTAssertTrue(live.ready)
            let receipt = try await updates.change(live.values)
            receipt.merge(into: &draft, inputs: inputs)
            let check = CmsActionForm.validate(inputs, draft: draft)
            XCTAssertTrue(check.ready)
            let params = CmsListSave.parentParams(inputs, values: check.values, updates: updates)
            XCTAssertEqual(params["id"], service.row["id"])
            XCTAssertEqual(params, check.values)
            let save = try XCTUnwrap(updates.save)
            let saved = try await save(params)
            XCTAssertEqual(saved.numbers["totalPence"], service.shift ? 5400 : 7200)
            XCTAssertEqual(service.methods, ["GET", service.shift ? "PUT" : "PATCH", "GET"])
        }
    }

    @MainActor
    func testExplicitRefusalAndLostReplyCleanSaveAndKeyGuard() async throws {
        let service = try Service(shift: false)
        let (initial, updates) = try await open(service, bind(service))
        var draft = initial
        draft["id"] = .number(502)
        do { _ = try await updates.change(draft); XCTFail("Wrong record") }
        catch { XCTAssertEqual(error as? Failure, .invalidInput) }
        draft = initial
        draft["quantity"] = .number(7)
        service.refuse = true
        do { _ = try await updates.change(draft); XCTFail("Expected refusal") }
        catch { XCTAssertEqual(error as? Failure, .refused) }
        service.refuse = false
        service.dropReply = true
        let live = try await updates.change(draft)
        draft.merge(live.fields) { _, fresh in fresh }
        _ = try await updates.save?(draft)
        XCTAssertEqual(service.methods, ["GET","PATCH","PATCH","GET"])
        XCTAssertEqual(service.quantity, 7)
    }

    /// Use the exact same layout mutation for the regular order and the page
    /// review. Only the data definition knows the terminal commands.
    /// `fresh`: its last commands look at what is there first, and its read says when there is nothing.
    @MainActor
    private func reviewContext(_ service: Service, key: String = "$key.id", version: String = "$current.version", fresh: Bool = false)
        throws -> (CmsRuntime, CmsMutationDef, CmsRecordFormRequest) {
        var (runtime, mutation) = try bind(service)
        mutation.action?.form?.stepButtonPlacement = "inCard"
        runtime.mutationDefs = ["edit": mutation]
        var operations = try XCTUnwrap(service.definition.apiOperations)
        var edits = try XCTUnwrap(service.definition.recordEditSessions)
        var pending = try XCTUnwrap(edits.first?.objectValue)
        pending["slug"] = .string("pending_order")
        let lock = try XCTUnwrap(operations.compactMap { $0.objectValue?["conflictLock"] }.first)
        var review: Row = ["formSlug": .string("edit")]
        func ref(_ path: String) -> CmsJSON { .object(["ref": .string(path)]) }
        for (name, label) in [("save", "Submit order"), ("undo", "Resume shopping"), ("delete", "Remove order")] {
            let slug = "order_" + name
            review[name] = .object(["label": .string(label), "confirmation": .string(label + "?"),
                                    "operationSlug": .string(slug),
                                    "inputs": .object(["id": ref(key), "version": ref(version)])])
            var plan = try JSONDecoder().decode(Row.self, from: Data("""
            {"schemaVersion":1,"kind":"write","slug":"\(slug)","allowedOrigins":["commerce_api"],
             "inputs":[{"name":"id","type":"integer","required":true},{"name":"version","type":"integer","required":true}],
             "steps":[{"kind":"http","id":"command","method":"\(name == "delete" ? "DELETE" : "POST")",
                "originId":"commerce_api","path":"/api/v1/orders/{id}/\(name)",
                "pathParams":{"id":{"ref":"$input.id"}},"body":{"version":{"ref":"$input.version"}},
                "successPath":"success","marksAcknowledged":true,
                "extract":{"id":{"paths":["id"],"type":"positiveInt"},"done":{"paths":["done"],"type":"boolean"}}}],
             "output":{"id":{"ref":"$steps.command.id"},"confirmed":{"ref":"$steps.command.done"}}}
            """.utf8))
            plan["conflictLock"] = lock
            if fresh {
                plan["resume"] = .object(["fresh": .bool(true)])
                plan["feedback"] = .object(["uncertain": .string("No answer yet. Press \(label) again.")])
            }
            operations.append(.object(plan))
        }
        pending["review"] = .object(review)
        edits.append(.object(pending))
        var functions = service.definition.functions ?? []
        if fresh {
            let at = try XCTUnwrap(functions.firstIndex { $0.slug == "order_map_record" })
            functions[at].code += "\ncompute=(map=>input=>input.order?'{\"record\":'+map(input)+'}':'{\"record\":null}')(compute)"
            operations = try operations.map { operation in
                guard var plan = operation.objectValue, plan.string("slug") == "read_order" else { return operation }
                var steps = try CmsOperationValues.objects(plan["steps"])
                steps[0]["extract"] = .object(["order": .object(["paths": .array([.string("order")]), "type": .string("object"), "optional": .bool(true)])])
                plan["steps"] = .array(steps.map(CmsJSON.object))
                plan["output"] = .object(["record": ref("$steps.map_order.record"), "entries": .array([ref("$steps.map_order.record")])])
                return .object(plan)
            }
        }
        try runtime.bindOperations(operations, sessions: edits, functions: functions)
        var row = service.row
        row["state"] = .string("Packed")
        let trigger = try XCTUnwrap(CmsReviewTrigger(["sourceQuerySlug": .string("cart"), "pendingReview": .object([
            "mutationSlug": .string("edit"), "editSessionSlug": .string("pending_order"), "keyFields": .array([.string("id")]),
            "when": .object(["column": .string("state"), "equals": .string("Packed")])
        ])]))
        var request = CmsRecordFormRequest(spec: .init(mutationSlug: "edit"), row: row)
        request.pendingReview = trigger
        return (runtime, mutation, request)
    }

    @MainActor
    private func pending(_ context: (CmsRuntime, CmsMutationDef, CmsRecordFormRequest)) async throws -> CmsRecordSource.Updates {
        let (runtime, mutation, request) = context
        let result = try await request.resolved(mutation, client: runtime.client, runner: runtime.operationRunner)
        XCTAssertEqual(result.sessionFields?.string("internalNote"), "Original private text")
        XCTAssertNil(result.row["internalNote"])
        let updates = try XCTUnwrap(result.updates)
        XCTAssertEqual(updates.review?.definition.undo?.label, "Resume shopping")
        XCTAssertEqual(updates.review?.definition.save.label, "Submit order")
        XCTAssertNil(updates.initial.fields["internalNote"])
        return updates
    }

    @MainActor
    func testReviewSupportsBothSingleCardActionPlacementsOnly() async throws {
        let service = try Service(shift: false)
        let (runtime, original, request) = try reviewContext(service)
        let trigger = try XCTUnwrap(request.pendingReview)
        XCTAssertTrue(trigger.accepts(original))
        var mutation = original
        mutation.action?.form?.stepButtonPlacement = "inline"
        mutation.action?.form?.sectionStyle = "panels"
        mutation.action?.form?.revertOnCancel = true
        XCTAssertTrue(trigger.accepts(mutation))
        runtime.mutationDefs = ["edit": mutation]
        let updates = try await pending((runtime, mutation, request))
        _ = try await updates.save?([:])
        XCTAssertEqual(service.methods, ["GET", "GET", "POST"])
        mutation.action?.form?.stepButtonPlacement = "pinned"
        XCTAssertFalse(trigger.accepts(mutation))
        mutation.action?.form?.stepButtonPlacement = "inline"
        mutation.action?.form?.style = "cards"
        XCTAssertFalse(trigger.accepts(mutation))
    }

    /// The page may word Save, Undo and Delete itself and say where each goes; what it leaves out stays the library's.
    func testAPageWordsItsReviewsCommands() throws {
        func trigger(_ extra: Row) throws -> CmsReviewTrigger {
            var review: Row = ["mutationSlug": .string("edit"), "editSessionSlug": .string("pending_order"),
                               "keyFields": .array([.string("id")]),
                               "when": .object(["column": .string("state"), "equals": .string("Packed")])]
            review.merge(extra) { _, new in new }
            return try XCTUnwrap(CmsReviewTrigger(["sourceQuerySlug": .string("cart"), "pendingReview": .object(review)]))
        }
        let plain = try trigger([:])
        XCTAssertNil(plain.save)
        XCTAssertNil(plain.undo)
        XCTAssertNil(plain.delete)
        XCTAssertEqual(plain.fixed, [])
        XCTAssertEqual(try trigger(["fixed": .array([.string("shop"), .number(3), .string("day")])]).fixed, ["shop", "day"])
        let worded = try trigger([
            "save": .object(["label": .string("Place"), "asks": .bool(false), "notice": .string("Order placed."),
                             "open": .object(["page": .string("orders")]), "askForReview": .object(["when": .string("result.tenth")])]),
            "undo": .object(["onBack": .bool(true), "question": .string("Go back to the basket?"), "confirm": .string("Go back")]),
            "delete": .object(["question": .string(" "), "notice": .string("Order removed.")]),
        ])
        XCTAssertEqual(worded.save?.label, "Place")
        XCTAssertEqual(worded.save?.asks, false)
        XCTAssertEqual(worded.save?.notice, "Order placed.")
        XCTAssertEqual(worded.save?.page, "orders")
        XCTAssertEqual(worded.save?.askForReview, .object(["when": .string("result.tenth")]))
        XCTAssertNil(worded.delete?.askForReview)
        XCTAssertEqual(worded.undo?.onBack, true)
        XCTAssertEqual(worded.undo?.asks, true)
        XCTAssertEqual(worded.undo?.question, "Go back to the basket?")
        XCTAssertEqual(worded.undo?.confirm, "Go back")
        XCTAssertNil(worded.undo?.page)
        XCTAssertNil(worded.delete?.question, "blank words are none: the library's stay")
        XCTAssertEqual(worded.delete?.notice, "Order removed.")
    }

    @MainActor
    func testReviewIsStateAndKeyBoundAndSubmitsEvenWithoutEdits() async throws {
        let service = try Service(shift: false)
        let context = try reviewContext(service)
        let (runtime, _, request) = context
        let trigger = try XCTUnwrap(request.pendingReview)
        XCTAssertNil(trigger.identity([]))
        XCTAssertNil(trigger.identity([service.row]))
        XCTAssertNil(trigger.identity([["state": .string("Packed")]]))
        XCTAssertNil(trigger.identity([request.row, request.row]))
        XCTAssertEqual(trigger.identity([request.row]), [.number(501)])
        let runner = try XCTUnwrap(runtime.operationRunner)
        XCTAssertThrowsError(try runner.checkBinding("pending_order", mutation: "edit"))
        XCTAssertFalse(runner.acceptsSubmission("order_save"))
        let updates = try await pending(context)
        let saved = try await updates.save?([:])
        XCTAssertEqual(service.methods, ["GET", "GET", "POST"])
        // What the service answered to the last command, for whatever follows it (`askForReview.when`).
        XCTAssertEqual(saved?.reply?.objectValue?["confirmed"], .bool(true))
        XCTAssertEqual(service.calls.last?.path, "/api/v1/orders/501/save")
        do { try await updates.review?.undo(); XCTFail("Replay") }
        catch { XCTAssertEqual(error as? Failure, .closed) }
    }

    @MainActor
    func testReviewFlushesLocalEditAndReusesRepricedVersionAfterFinalRefusal() async throws {
        let service = try Service(shift: false)
        let updates = try await pending(reviewContext(service))
        let live = try await updates.change(["quantity": .number(4)])
        XCTAssertEqual(live.numbers["totalPence"], 7200)
        service.refusalOnClose = true
        var draft: Row = ["internalNote": .string("Keep private"), "version": .number(2)]
        do { _ = try await updates.save?(draft); XCTFail("Expected refusal") }
        catch { XCTAssertEqual(error as? Failure, .refused) }
        XCTAssertEqual(service.note, "Keep private")
        let receipt = await updates.review?.lastUpdate()
        XCTAssertEqual(receipt?.fields["version"], .number(3))
        XCTAssertNil(receipt?.fields["internalNote"])
        draft["version"] = receipt?.fields["version"]
        service.refusalOnClose = false
        _ = try await updates.save?(draft)
        XCTAssertEqual(service.methods.filter { $0 != "GET" }, ["PATCH", "PATCH", "POST", "POST"])
    }

    @MainActor
    func testReviewSecondaryCommandsDoNotRestoreOrSubmitDraft() async throws {
        for deleting in [false, true] {
            let service = try Service(shift: false)
            let updates = try await pending(reviewContext(service))
            _ = try await updates.change(["quantity": .number(3)])
            let review = try XCTUnwrap(updates.review)
            try await (deleting ? review.delete : review.undo)()
            XCTAssertEqual(service.calls.last?.path, "/api/v1/orders/501/" + (deleting ? "delete" : "undo"))
            XCTAssertEqual(service.methods.filter { $0 != "GET" }, ["PATCH", deleting ? "DELETE" : "POST"])
            do { _ = try await updates.save?([:]); XCTFail("Closed record") }
            catch { XCTAssertEqual(error as? Failure, .closed) }
        }
    }

    @MainActor
    func testReviewRejectsUnrelatedKeyPrivateBindingAndConcurrentVersion() async throws {
        let service = try Service(shift: false)
        XCTAssertThrowsError(try reviewContext(service, key: "$current.id"))
        XCTAssertThrowsError(try reviewContext(service, version: "$current.internalNote"))
        let updates = try await pending(reviewContext(service))
        service.version += 1
        do { try await updates.review?.delete(); XCTFail("External revision") }
        catch { XCTAssertEqual(error as? Failure, .conflict) }
        XCTAssertTrue(service.methods.allSatisfy { $0 == "GET" })
    }

    @MainActor
    func testReviewLostOrMismatchedReceiptLocksAllCommandsAcrossReopen() async throws {
        for lost in [false, true] {
            let service = try Service(shift: false)
            let context = try reviewContext(service)
            let updates = try await pending(context)
            service.loseClose = lost
            service.wrongCloseKey = !lost
            do { _ = try await updates.save?([:]); XCTFail("Unconfirmed close") }
            catch { XCTAssertEqual(error as? Failure, lost ? .uncertain : .unconfirmed) }
            do { _ = try await updates.restore(); XCTFail("Cancel cannot reset command") }
            catch { XCTAssertEqual(error as? Failure, .blocked) }
            let reopened = try await pending(context)
            do { try await reopened.review?.undo(); XCTFail("Uncertain command cannot be replayed") }
            catch { XCTAssertEqual(error as? Failure, .blocked) }
            XCTAssertEqual(service.methods.filter { $0 != "GET" }, ["POST"])
        }
    }

    /// A last command that looks at what is there first may be sent again. The order is there still, so it never arrived; or it has
    /// gone, so it got through, and it isn't sent twice. Whatever else is pressed is settled the same way, and nothing stays locked.
    @MainActor
    func testALastCommandThatLooksFirstIsSettledByWhetherTheOrderIsStillThere() async throws {
        for arrived in [true, false] {
            for next in ["save", "undo", "delete", "restore"] {
                let service = try Service(shift: false)
                let context = try reviewContext(service, fresh: true)
                let updates = try await pending(context)
                service.closes = true
                service.loseClose = arrived
                service.loseRequest = !arrived
                do { _ = try await updates.save?([:]); XCTFail("Nothing was lost") }
                catch {
                    XCTAssertEqual(error as? Failure, .uncertain)
                    let said = await updates.words(error)
                    XCTAssertEqual(said, "No answer yet. Press Submit order again.")
                }
                XCTAssertEqual(service.closed, arrived)
                let before = service.calls.count
                func press() async throws {
                    switch next {
                    case "save": _ = try await updates.save?([:])
                    case "undo": try await updates.review?.undo()
                    case "delete": try await updates.review?.delete()
                    default: _ = try await updates.restore()
                    }
                }
                if arrived && ["undo", "delete"].contains(next) {
                    // The order was submitted: too late for another command, and the form can be left.
                    do { try await press(); XCTFail("The order is gone") }
                    catch { XCTAssertEqual(error as? Failure, .conflict) }
                    _ = try await updates.restore()
                } else { try await press() }
                let sent = service.calls.dropFirst(before).filter { $0.method != "GET" }.map(\.path)
                XCTAssertEqual(sent, arrived || next == "restore" ? [] : ["/api/v1/orders/501/" + next], "\(arrived) \(next)")
                service.closed = false
                let another = try await pending(context)
                _ = try await another.change(["quantity": .number(3)])
                XCTAssertEqual(service.quantity, 3, "nothing is locked")
            }
        }
    }

    /// What was changed in the form after the save that got through can't go to an order that is gone.
    @MainActor
    func testAChangeAfterALastCommandThatGotThroughIsTooLate() async throws {
        let service = try Service(shift: false)
        let updates = try await pending(reviewContext(service, fresh: true))
        service.closes = true
        service.loseClose = true
        do { _ = try await updates.save?([:]); XCTFail("Nothing was lost") }
        catch { XCTAssertEqual(error as? Failure, .uncertain) }
        do { _ = try await updates.save?(["quantity": .number(6)]); XCTFail("The order is gone") }
        catch { XCTAssertEqual(error as? Failure, .conflict) }
        XCTAssertEqual(service.quantity, 2)
        XCTAssertEqual(service.methods.filter { $0 != "GET" }, ["POST"])
    }
}
