import XCTest
import Combine
@testable import RipulAgent

@MainActor
final class CmsSelectionScopeTests: XCTestCase {
    private final class DelayedReply: URLProtocol {
        static let sent = Notification.Name("CmsSelectionScopeTests.sent")
        override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixtures.invalid" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { NotificationCenter.default.post(name: Self.sent, object: self) }
        override func stopLoading() {}

        func answer(_ value: String) {
            let bytes = Data(#"{"ok":true,"rows":[{"id":"\#(value)"}]}"#.utf8)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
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
