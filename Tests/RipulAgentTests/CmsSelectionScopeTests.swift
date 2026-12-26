import XCTest
import Combine
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

@MainActor
final class CmsSelectionScopeTests: XCTestCase {
    private final class DelayedReply: URLProtocol {
        static let sent = Notification.Name("CmsSelectionScopeTests.sent")
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixtures.invalid" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { NotificationCenter.default.post(name: Self.sent, object: self) }
        override func stopLoading() {}

        func answer(_ value: String?) {
            let bytes = Data((value.map { #"{"ok":true,"rows":[{"id":"\#($0)"}]}"# } ?? #"{"ok":true,"rows":[]}"#).utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
        func lose() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    }

    private func start(_ action: () -> Void) async throws -> DelayedReply {
        let started = expectation(description: "request reached transport")
        var call: DelayedReply?
        let listener = NotificationCenter.default.publisher(for: DelayedReply.sent).first().sink { event in
            call = event.object as? DelayedReply
            started.fulfill()
        }
        defer { listener.cancel() }
        action()
        await fulfillment(of: [started], timeout: 3)
        return try XCTUnwrap(call)
    }

    private func waitForRows(_ runtime: CmsRuntime, _ action: () -> Void) async {
        let loaded = expectation(description: "received selected parent's rows")
        let listener = runtime.queriesDidChange.first { slug in
            if slug == "bins", case .ok = runtime.state(for: slug) { return true }
            return false
        }.sink { _ in loaded.fulfill() }
        defer { listener.cancel() }
        action()
        await fulfillment(of: [loaded], timeout: 3)
    }

    private func runtime() -> CmsRuntime {
        var config = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://fixtures.invalid")
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [DelayedReply.self]
        config.urlSession = URLSession(configuration: session)
        let runtime = CmsRuntime(cmsId:"warehouse", client:CmsClient(config:config))
        runtime.queryDefs["rooms"] = .init(slug:"rooms")
        runtime.queryDefs["bins"] = .init(slug:"bins", paramSources:[
            "room":.init(sourceQuerySlug:"rooms",column:"id",debounceMs:100)
        ])
        return runtime
    }

    private func visible(_ runtime: CmsRuntime) -> String? {
        guard case .ok(let result) = runtime.state(for:"bins") else { return nil }
        return result.rows.first?["id"]?.stringValue
    }

    /// A tap on a widget: what the app has kept can be old, so only rows just read say an action no longer applies.
    func testAnActionAskedForOutsideThePageIsCheckedAgainstFreshRows() async throws {
        let r = runtime(), empty = CmsJSON.object(["rows": .string("rooms"), "empty": .bool(true)])
        // The app can ask again before a read is answered, and only the newest answer counts, so each gets one.
        func asks(_ answer: String?, lost: Bool = false, limit: TimeInterval) async -> Bool? {
            let server = NotificationCenter.default.publisher(for: DelayedReply.sent).sink {
                guard let call = $0.object as? DelayedReply else { return }
                if lost { call.lose() } else { call.answer(answer) }
            }
            defer { server.cancel() }
            return await r.holds(empty, limit: limit)
        }
        var held = await asks("A", limit: 2)
        // The first read said there is one. It is asked again before it is believed, and still says so.
        XCTAssertEqual(r.rowsShown("rooms")?.count, 1)
        XCTAssertEqual(held, false)
        held = await asks(nil, lost: true, limit: 1)
        XCTAssertNil(held, "what is kept says no, and with no signal nobody knows")
        XCTAssertEqual(r.rowsShown("rooms")?.count, 1)
        held = await asks(nil, limit: 20)
        XCTAssertEqual(held, true, "it was old: the room is gone")
        held = await r.holds(empty, limit: 1)
        XCTAssertEqual(held, true, "nothing says otherwise, so nothing is asked")
        held = await r.holds(nil)
        XCTAssertEqual(held, true)
    }

    func testDelayedPreviousSelectionCannotRestoreRowsDuringDebounce() async throws {
        let r = runtime()
        r.setSelectedRows("rooms",rows:[["id":.string("A")]])
        let first = try await start { r.ensureLoaded("bins") }
        await waitForRows(r) { first.answer("bin A") }
        r.setSelectedRows("bins",rows:[["id":.string("bin A")]])
        let old = try await start { r.invalidate("bins") }
        XCTAssertEqual(visible(r), "bin A")
        r.setSelectedRows("rooms",rows:[["id":.string("A"),"title":.string("Renamed")]])
        XCTAssertEqual(visible(r), "bin A")
        let next = try await start {
            r.setSelectedRows("rooms",rows:[["id":.string("B")]])
            XCTAssertNil(visible(r))
            XCTAssertNil(r.selectedRow("bins"))
            old.answer("late bin A")
        }
        XCTAssertNil(visible(r))
        await waitForRows(r) { next.answer("bin B") }
        XCTAssertEqual(visible(r), "bin B")
        r.setSelectedRows("rooms",rows:[])
        guard case .waiting = r.state(for:"bins") else { return XCTFail("Orphaned detail remained visible") }
    }

    func testRapidReturnLoadsAgainAndManualSourcesStayPinned() async throws {
        let r = runtime()
        let firstRow: [String:CmsJSON] = ["id":.string("A")]
        r.setSelectedRows("rooms",rows:[firstRow])
        let first = try await start { r.ensureLoaded("bins") }
        await waitForRows(r) { first.answer("original") }
        let reloaded = try await start {
            r.setSelectedRows("rooms",rows:[["id":.string("B")]])
            r.setSelectedRows("rooms",rows:[firstRow])
        }
        await waitForRows(r) { reloaded.answer("returned") }
        XCTAssertEqual(visible(r), "returned")
        r.queryDefs["bins"]?.paramSources?["room"]?.autoRefresh = false
        r.setSelectedRows("rooms",rows:[["id":.string("C")]])
        XCTAssertEqual(visible(r), "returned")
    }
}
