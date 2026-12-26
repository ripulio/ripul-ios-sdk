import XCTest
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

final class CmsPrivateReceiptTests: XCTestCase {
    typealias Runner = CmsApiOperationRunner
    typealias Row = Runner.Row
    typealias Failure = Runner.Failure

    private let definition = #"""
    {"schemaVersion":1,"slug":"admission","mutationSlug":"edit_pass","privateReceipt":{
      "originId":"museum","path":"/members/{member}","method":"PUT","successPath":"success",
      "identity":[{"field":"member","readPath":"profile.id","bindRow":true},
                  {"field":"unit","readPath":"profile.pass.id","writePath":"profile.pass_attributes.id","bindRow":false}],
      "requires":[{"readPath":"profile.locked","equals":false}],
      "fields":[
        {"field":"code","readPath":["profile","pass","entry.key"],"writePath":"profile.pass_attributes.code","label":"Room code","required":true},
        {"field":"limit","readPath":"profile.pass.limit","writePath":"profile.pass_attributes.limit","type":"decimal","label":"Spending limit","min":0,"max":900,"scale":2},
        {"field":"audio","readPath":"profile.pass.audio","writePath":"profile.pass_attributes.audio","type":"boolean","label":"Audio guide"},
        {"field":"venue","readPath":"profile.pass.venue","writePath":"profile.pass_attributes.venue","type":"choice","label":"Venue","choices":["North","South"]}
      ]}}
    """#

    private actor Museum {
        enum Mode { case ok, locked, otherMember, otherPass, changed, refused, lost, wrongAck, ignoredWrite, end }
        var mode = Mode.ok
        var methods = [String]()
        var writes = 0
        var exact = true
        var value: CmsJSON = .string("hidden-canary")
        var limit: CmsJSON = .number(42.90)
        let resources = CmsSessionResources()
        func set(_ mode: Mode) { self.mode = mode }

        func send(_ request: Runner.Request) throws -> Row {
            guard request.path == "/members/22", request.query.isEmpty else { throw Failure.invalidInput }
            methods.append(request.method)
            if request.method == "PUT" {
                writes += 1
                if mode == .refused { return ["success":.bool(false), "error":.string("private-canary")] }
                if mode == .lost { throw NSError(domain:"private-canary", code:1) }
                let values = request.body?.object("profile")?.object("pass_attributes")
                exact = exact && request.body?.count == 1 && request.body?.object("profile")?.count == 1 &&
                    values?["id"] == .number(8) && values?["code"] == .string("new-canary") &&
                    values?["limit"] == .string("91.05") && values?.count == 3
                guard exact, let code = values?["code"], let amount = values?["limit"] else { throw Failure.invalidInput }
                if mode != .ignoredWrite {
                    value = code
                    limit = amount
                }
            } else if request.method != "GET" || request.body != nil { throw Failure.invalidInput }
            if mode == .end { resources.close() }
            let mismatched = mode == .otherPass || (mode == .wrongAck && request.method == "PUT")
            return ["success":.bool(true),"rawError":.string("private-canary"),
                    "profile":.object(["id":.number(mode == .otherMember ? 24 : 22),
                      "locked":.bool(mode == .locked), "pass":.object([
                        "id":.number(mismatched ? 9 : 8), "entry.key":mode == .changed ? .string("changed-canary") : value,
                        "limit":limit, "audio":.bool(true), "venue":.string("North"), "notes":.string("untouched-canary")
                      ])])]
        }
    }

    private func build(_ service: Museum, replacing: (String,String)? = nil) throws -> Runner {
        let text = replacing.map { definition.replacingOccurrences(of: $0.0, with: $0.1) } ?? definition
        let spec = try JSONDecoder().decode(CmsJSON.self, from: Data(text.utf8))
        return try Runner(functions: [], apiOperations: [], recordEditSessions: [spec],
                          host: .init(origin: "museum", resources: service.resources) { try await service.send($0) })
    }

    private func open(_ runner: Runner) async throws -> CmsPrivateRecord {
        try await CmsPrivateRecord.open("admission", mutation: "edit_pass", row: ["member":.number(22)], runner: runner)
    }

    @MainActor private func edit(_ editor: CmsPrivateRecord) {
        editor.change("code", to: .string("new-canary"))
        editor.change("limit", to: .string("91.05"))
    }

    @MainActor
    func testProtectedBindingCannotPopulateOrdinaryFormsQueriesOrScripts() async throws {
        let service = Museum()
        let runner = try build(service)
        let client = CmsClient(config: .init(getToken: { nil }))
        let request = CmsRecordFormRequest(spec: .init(mutationSlug:"edit_pass"), row:["member":.number(22)])
        let mutation = try JSONDecoder().decode(CmsMutationDef.self, from: Data(#"{"slug":"edit_pass","action":{"form":{"editSessionSlug":"admission","sections":[]}}}"#.utf8))
        try runner.checkBinding("admission", mutation: "edit_pass")
        XCTAssertFalse(runner.acceptsSubmission("edit_pass"))
        XCTAssertFalse(runner.supports("admission", writing:false))
        XCTAssertThrowsError(try runner.evaluate("admission", inputs:[:]))
        do { _ = try await runner.run("edit_pass", inputs:[:], writing:true); XCTFail() } catch {}
        do { _ = try await request.resolved(mutation, client:client, runner:runner); XCTFail() } catch {}
        let before = await service.methods
        XCTAssertTrue(before.isEmpty)
        guard case .protected(let editor) = try await request.destination(mutation, client:client, runner:runner, allowPrivate:true)
        else { return XCTFail("Expected an isolated editor") }
        XCTAssertTrue(editor.value("code") == .string("hidden-canary"))
        XCTAssertNil(editor.value("notes"))
        XCTAssertNil(request.sessionFields)
        XCTAssertNil(request.snapshot)
        XCTAssertNil(request.updates)
        XCTAssertTrue(request.row == ["member":.number(22)])
        let publicOnly = try JSONEncoder().encode([request.row,runner.host.session,runner.environment])
        XCTAssertNil(publicOnly.range(of: Data("canary".utf8)))
        XCTAssertFalse(CmsPublicField.validates(["notes":"untouched-canary"]))
        editor.dismiss()
        XCTAssertNil(editor.value("code"))
    }

    @MainActor
    func testOnlyEditedNestedFieldsAndOriginalKeysAreWrittenThenReadBack() async throws {
        let service = Museum()
        let runner = try build(service)
        let editor = try await open(runner)
        XCTAssertTrue(editor.value("limit") == .string("42.9"))
        edit(editor)
        try await editor.save()
        let methods = await service.methods
        let exact = await service.exact
        XCTAssertTrue(exact)
        XCTAssertEqual(methods, ["GET","GET","PUT","GET"])
        XCTAssertNil(editor.value("code"))
        let other = try await open(runner)
        XCTAssertTrue(other.value("code") == .string("new-canary"))
        other.dismiss()
    }

    @MainActor
    func testAccountChangeSessionCloseOrDismissRetiresEveryBinding() async throws {
        for reason in 0..<3 {
            let service = Museum()
            let runner = try build(service)
            let editor = try await open(runner)
            edit(editor)
            if reason == 0 { service.resources.close() }
            if reason == 1 { await runner.close() }
            if reason == 2 { editor.dismiss() }
            editor.change("code", to:.string("replayed"))
            XCTAssertNil(editor.value("code"))
            do { try await editor.save(); XCTFail() } catch { XCTAssertTrue(error as? Failure == .closed) }
            let total = await service.writes
            XCTAssertEqual(total, 0)
        }
    }

    @MainActor
    func testWrongMemberChangedNestedKeyOrLockCannotWrite() async throws {
        for mode in [Museum.Mode.otherMember,.otherPass,.changed,.locked,.end] {
            let service = Museum()
            let runner = try build(service)
            let editor = try await open(runner)
            edit(editor)
            await service.set(mode)
            do { try await editor.save(); XCTFail() } catch {}
            let total = await service.writes
            XCTAssertEqual(total, 0)
            if mode == .end { XCTAssertNil(editor.value("code")) }
            editor.dismiss()
        }
    }

    @MainActor
    func testWrongAckLostOrUnconfirmedReplyRequiresNewReadAndNeverEchoesDetails() async throws {
        for mode in [Museum.Mode.wrongAck,.lost,.ignoredWrite] {
            let service = Museum()
            let runner = try build(service)
            let editor = try await open(runner)
            edit(editor)
            await service.set(mode)
            do { try await editor.save(); XCTFail() }
            catch {
                XCTAssertFalse(error.localizedDescription.contains("canary"))
                XCTAssertTrue(error as? Failure == .unconfirmed || error as? Failure == .uncertain)
            }
            XCTAssertNil(editor.value("code"))
            do { try await editor.save(); XCTFail() } catch {}
            let total = await service.writes
            XCTAssertEqual(total, 1)
        }
    }

    @MainActor
    func testExplicitRefusalRetainsOnlyThisEditorForRetry() async throws {
        let service = Museum()
        let runner = try build(service)
        let editor = try await open(runner)
        edit(editor)
        await service.set(.refused)
        do { try await editor.save(); XCTFail() }
        catch { XCTAssertTrue(error as? Failure == .refused) }
        XCTAssertTrue(editor.value("code") == .string("new-canary"))
        await service.set(.ok)
        try await editor.save()
        XCTAssertNil(editor.value("code"))
    }

    @MainActor
    func testOutOfRangeUnlistedAndExcessPrecisionDoNotReachTransport() async throws {
        let service = Museum()
        let editor = try await open(build(service))
        for input in ["1.001","-1","1e3","900.01","1.2.3"] {
            editor.change("limit", to:.string(input))
            do { try await editor.save(); XCTFail() } catch { XCTAssertTrue(error as? Failure == .invalidInput) }
        }
        edit(editor)
        editor.change("venue", to:.string("Automatic"))
        do { try await editor.save(); XCTFail() } catch { XCTAssertTrue(error as? Failure == .invalidInput) }
        let total = await service.writes
        XCTAssertEqual(total, 0)
        editor.dismiss()
    }

    func testReplacementLaunchAndSignOutRetireEditorsWithoutPersistingCanaries() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = CmsQuerySnapshotCache(directory: root)
        let policy = CmsPublicProjection(cmsId:"museum", querySlug:"lobby", fields:["open":.flag])
        let origin = "https://museum.invalid"
        let launch = try await CmsLaunchSession.start(origin: origin, cacheScopeKey:"first", projections:[policy], snapshots:store)
        let service = Museum()
        launch.bind(resources: service.resources, readOnlyReason: nil)
        let editor = try await open(build(service))
        await edit(editor)
        await store.save(launch.id, policy:policy, params:[:], result:.init(rows:[["open":.bool(true)]], schema:[]))
        await store.flush()
        let folder = root.appendingPathComponent("RipulCmsQueries")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 1)
        let bytes = try Data(contentsOf: XCTUnwrap(files.first))
        XCTAssertNil(bytes.range(of: Data("canary".utf8)))
        let saved = await store.load(launch.id, policy:policy, params:[:])
        XCTAssertEqual(saved?.rows, [["open":.bool(true)]])
        let next = try await CmsLaunchSession.start(origin:origin, cacheScopeKey:"second", snapshots:store)
        XCTAssertNil(editor.value("code"))
        let second = Museum()
        next.bind(resources: second.resources, readOnlyReason:nil)
        let another = try await open(build(second))
        XCTAssertTrue(another.value("code") == .string("hidden-canary"))
        try await next.close()
        XCTAssertNil(another.value("code"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    @MainActor
    func testTwoWindowsCannotBlindlyOverwriteEachOther() async throws {
        let service = Museum()
        let runner = try build(service)
        let first = try await open(runner)
        let second = try await open(runner)
        edit(first)
        edit(second)
        async let left: Void? = try? first.save()
        async let right: Void? = try? second.save()
        let outcomes = await [left, right]
        XCTAssertEqual(outcomes.compactMap { $0 }.count, 1)
        let count = await service.writes
        XCTAssertEqual(count, 1)
        first.dismiss()
        second.dismiss()
    }

    func testAmbiguousPathsUnboundResourcesAndExtraChannelsAreRejected() {
        for pair in [
            ("/members/{member}","/members/{code}"),
            ("profile.pass_attributes.limit","profile.pass_attributes.code"),
            ("profile.pass_attributes.limit","profile.pass_attributes"),
            (#""museum""#, #""other""#),
            (#""PUT""#, #""POST""#),
            (#""method":"PUT""#, #""method":"PUT","cacheSnapshot":true"#),
            (#""label":"Room code""#, #""label":"Room code","functionSlug":"display""#),
            (#""bindRow":true"#, #""bindRow":false"#)
        ] { XCTAssertThrowsError(try build(Museum(), replacing: pair)) }
    }
}
