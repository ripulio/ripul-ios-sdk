import XCTest
import Combine
@testable import RipulAgentCore
import RipulCmsCore
import RipulCmsEngine
@testable import RipulCmsUI

final class CmsDocumentTests: XCTestCase {
    typealias Transport = CmsDocumentTransport

    private final class Fixture: URLProtocol {
        /// How many times a query has been read. Each answer's row says which it was.
        private static var reads = 0

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}

        override func startLoading() {
            let url = request.url!
            var mime = Transport.Format.pdf.mime
            var bytes = Data("%PDF-1.4\n%%EOF".utf8)
            var status = 200
            if url.host == "storage.invalid" {
                XCTAssertNil(request.value(forHTTPHeaderField: "X-Local"))
            } else if url.path.hasPrefix("/docs") {
                XCTAssertEqual(request.value(forHTTPHeaderField: "X-Local"), "fixture")
            }
            switch url.path {
            case "/docs/link", "/docs/unlisted":
                mime = "application/json"
                let host = url.path == "/docs/link" ? "storage.invalid" : "other.invalid"
                bytes = Data("{\"attachment\":{\"url\":\"https://\(host)/one?temporary=fixture\"}}".utf8)
            case "/docs/expired": status = 410
            case "/docs/login": status = 401
            case "/docs/incomplete": status = 206
            case "/docs/html": mime = "text/html"
            case "/docs/wrong": bytes = Data("empty".utf8)
            case "/docs/large": bytes.append(Data(repeating: 0, count: 2048))
            case "/docs/table", "/docs/aisle 7/table":
                mime = url.path == "/docs/table" ? Transport.Format.xlsx.mime : "application/xlsx"
                bytes = Data([80,75,3,4]) + Data("[Content_Types].xml xl/workbook.xml".utf8)
            case "/docs/hold":
                NotificationCenter.default.post(name: Notification.Name("CmsTestDownloading"), object: nil)
                return
            default:
                if url.path.contains("/queries/") {
                    mime = "application/json"
                    Self.reads += 1
                    bytes = Data("{\"ok\":true,\"rows\":[{\"id\":\"desk\",\"read\":\(Self.reads)}]}".utf8)
                }
            }
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                           headerFields: ["Content-Type":mime])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: bytes)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Fixture.self]
        config.timeoutIntervalForRequest = 3
        return URLSession(configuration: config)
    }

    private func transport(rejected: @escaping () -> Void = {}) -> Transport {
        Transport(origin: URL(string: "https://archive.invalid")!, session: session(),
                  signedOrigins: [URL(string: "https://storage.invalid")!], maximumBytes: 1024,
                  rejected: rejected) { path in
            let host = path == "/docs/wrong-origin" ? "other.invalid" : "archive.invalid"
            var request = URLRequest(url: URL(string: "https://" + host + path)!)
            request.setValue("fixture", forHTTPHeaderField: "X-Local")
            return request
        }
    }

    func testSeparatePresentationsAndSessionCleanupAreIdempotent() async throws {
        let first = CmsSessionResources(), second = CmsSessionResources()
        let data = Data("Year,Total\n2026,32".utf8)
        let a = try await first.prepare(data, name: "summary.csv")
        let b = try await first.prepare(data, name: "summary.csv")
        let c = try await second.prepare(data, name: "summary.csv")
        XCTAssertNotEqual(a.url,b.url)
        let root = a.url.deletingLastPathComponent().deletingLastPathComponent()
        a.finish()
        await a.finish().value
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.url.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: b.url), data)
        first.close()
        XCTAssertTrue(first.isClosed)
        await first.closeAndWait()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        for (scope, name) in [(first, "new.csv"), (second, "../other.csv")] {
            do { _ = try await scope.prepare(data, name: name); XCTFail("Staged an invalid export") }
            catch CmsDocumentTransport.Failure.unavailable {}
        }
        XCTAssertEqual(try Data(contentsOf: c.url), data)
        await c.finish().value
        XCTAssertFalse(FileManager.default.fileExists(atPath: c.url.path))
        second.close()
    }

    func testBinaryDocumentsAndOneUseLocationsNeverExposeRemoteNames() async throws {
        let scope = CmsSessionResources(documents: transport())
        defer { scope.close() }
        for name in ["file", "table", "link"] {
            let format: Transport.Format = name == "table" ? .xlsx : .pdf
            let file = try await scope.fetch(.init(path: "/docs/" + name, query: [:], format: format,
                                                   linkPath: name == "link" ? ["attachment","url"] : []))
            XCTAssertEqual(file.url.lastPathComponent, "document." + format.rawValue)
            XCTAssertTrue(file.url.isFileURL)
            XCTAssertTrue(format.accepts(try Data(contentsOf: file.url)))
            await file.finish().value
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        }
    }

    func testExpiryOriginMimeContentAndByteCeiling() async throws {
        var rejections = 0
        let client = transport { rejections += 1 }
        for (name,failure): (String, Transport.Failure) in [
            ("expired",.expired),("html",.invalid),("wrong",.invalid),("incomplete",.invalid),
            ("large",.tooLarge),("wrong-origin",.invalid),("unlisted",.invalid),("../other",.invalid),("login",.expired)
        ] {
            do {
                _ = try await client.fetch(.init(path: "/docs/" + name, query: [:], format: .pdf,
                                                 linkPath: name == "unlisted" ? ["attachment","url"] : []))
                XCTFail("Unexpected file")
            } catch {
                XCTAssertEqual(error as? Transport.Failure, failure)
                XCTAssertFalse(error.localizedDescription.contains("temporary="))
            }
        }
        XCTAssertEqual(rejections,1)
    }

    func testClosingOrCancellingDuringTransferCannotCreateFiles() async throws {
        for logout in [false,true] {
            let scope = CmsSessionResources(documents: transport())
            let started = expectation(forNotification: .init("CmsTestDownloading"), object: nil)
            let download = Task { try await scope.fetch(.init(path:"/docs/hold",query:[:],format:.pdf)) }
            await fulfillment(of: [started], timeout: 2)
            if logout { scope.close() } else { download.cancel() }
            do { _ = try await download.value; XCTFail("Retired transfer") } catch {}
            XCTAssertEqual(scope.isClosed, logout)
            scope.close()
        }
    }

    /// After a change a form's choices are read again, and keep the rows they have until then.
    /// A session that has ended leaves none.
    @MainActor
    func testParameterChoicesRefreshOnQueryOperationAndSessionChanges() async throws {
        var config = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://layout.invalid")
        config.urlSession = session()
        let runtime = CmsRuntime(cmsId: "rooms", client: CmsClient(config: config))
        let params: [String:CmsJSON] = ["room":.string("2")]
        func which(_ state: CmsRuntime.QueryState?) -> Double? {
            guard case .ok(let result)? = state, case .number(let read)? = result.rows.first?["read"] else { return nil }
            return read
        }
        var shown: Double? { which(runtime.optionList("equipment", params: params)) }
        /// Asks for the list as a form does, and waits for rows newer than those shown.
        func read() async {
            let before = shown ?? 0, loaded = expectation(description: "read")
            let subscription = runtime.$optionLists.first { $0.values.contains { (which($0) ?? 0) > before } }.sink { _ in loaded.fulfill() }
            runtime.ensureOptionList("equipment", params: params)
            await fulfillment(of: [loaded], timeout: 2)
            subscription.cancel()
        }
        await read()
        let first = try XCTUnwrap(shown)
        runtime.invalidate("other")
        runtime.ensureOptionList("equipment", params: params)
        runtime.invalidate("equipment")
        XCTAssertEqual(shown, first, "its rows stay")
        await read()
        XCTAssertEqual(shown, first + 1, "another query's change reads nothing")
        for closing in [false,true] {
            let changed = expectation(description: "changed")
            let subscription = runtime.$optionListGeneration.dropFirst().first().sink { _ in changed.fulfill() }
            if closing { config.resources.close() } else { config.resources.invalidateChoices() }
            await fulfillment(of: [changed], timeout: 2)
            subscription.cancel()
            XCTAssertEqual(shown, closing ? nil : first + 1)
            if !closing { await read() }
        }
        runtime.ensureOptionList("equipment", params: params)
        XCTAssertTrue(runtime.optionLists.isEmpty)
    }

    /// A list that failed is not asked for again until the person says so: its message replaces the spinner,
    /// and each change of the two asks for the list as it comes on screen.
    @MainActor
    func testAFailedChoiceListIsAskedForOnceUntilTryAgain() async throws {
        var config = CmsClientConfig(getToken: { "fixture" }, baseUrl: "https://layout.invalid")
        config.urlSession = session()
        let runtime = CmsRuntime(cmsId: "rooms", client: CmsClient(config: config))
        var asked = 0
        runtime.queryExecutor = { _, _, _ in asked += 1; throw CmsApiOperationRunner.Failure.refused }
        let params: [String: CmsJSON] = ["room": .string("2")]
        func appear(reload: Bool = false) async throws {
            runtime.ensureOptionList("equipment", params: params, reload: reload)
            try await Task.sleep(nanoseconds: 60_000_000)
            guard case .error = runtime.optionList("equipment", params: params) else { return XCTFail("The failure stays") }
        }
        for _ in 0..<3 { try await appear() }
        XCTAssertEqual(asked, 1)
        try await appear(reload: true)
        XCTAssertEqual(asked, 2, "Try again asks once")
    }

    @MainActor
    func testBoundDocumentSegmentsAndFormatSpecificAlias() async throws {
        var props: [String:CmsJSON] = [
            "format":.string("xlsx"), "path":.string("/docs/{aisle}/table"),
            "pathParams":.object(["aisle":.string("selected")]),
            "mimeAliases":.object(["xlsx":.array([.string("application/xlsx")])])
        ]
        let row: [String:CmsJSON] = ["selected":.string("aisle 7")]
        let bound = try XCTUnwrap(CmsDocumentBlockView.request(props, row:row))
        XCTAssertEqual(bound.resolvedPath, "/docs/aisle%207/table")
        let bytes = try await transport().fetch(bound)
        XCTAssertTrue(Transport.Format.xlsx.accepts(bytes))
        for bad in ["", "..", "x/other", "t%2F", "\\", "a\nb", "?q", "#part", "{other}", "a\u{0}"] {
            XCTAssertNil(CmsDocumentBlockView.request(props, row:["selected":.string(bad)]))
        }
        XCTAssertNil(CmsDocumentBlockView.request(props, row:[:]))
        props["mimeAliases"] = nil
        let strict = try XCTUnwrap(CmsDocumentBlockView.request(props, row: row))
        do { _ = try await transport().fetch(strict); XCTFail("Unconfigured type accepted") }
        catch { XCTAssertEqual(error as? Transport.Failure, .invalid) }
        for value in ["text/html", "application/pdf", "application/*","application/json", "application/xlsx\r\nX: value"] {
            props["mimeAliases"] = .object(["xlsx":.array([.string(value)])])
            XCTAssertNil(CmsDocumentBlockView.request(props, row:row))
        }
        props["format"] = .string("pdf")
        props["mimeAliases"] = .object(["xlsx":.array([.string("application/xlsx")])])
        XCTAssertEqual(CmsDocumentBlockView.request(props,row:row)?.acceptedTypes, ["application/pdf"])
    }

    func testSweepOnlyOwnPriorProcessDirectoriesAndPreserveLivePresentations() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root, withIntermediateDirectories:true)
        defer { try? fm.removeItem(at: root) }
        func path() -> URL { root.appendingPathComponent("cms-share-" + UUID().uuidString) }
        let expired = path(), link = path(), file = path(), other = root.appendingPathComponent("cms-share-unrelated")
        for folder in [expired, other] {
            try fm.createDirectory(at:folder, withIntermediateDirectories:true)
            try Data([1]).write(to:folder.appendingPathComponent("sample.pdf"))
        }
        try Data([1]).write(to:file)
        try fm.createSymbolicLink(at:link, withDestinationURL:other)
        CmsSessionResources.sweepOrphans(in:root)
        XCTAssertFalse(fm.fileExists(atPath:expired.path))
        for retained in [link, file, other, other.appendingPathComponent("sample.pdf")] {
            XCTAssertTrue(fm.fileExists(atPath:retained.path))
        }
        let first = CmsSessionResources()
        let live = try await first.prepare(Data([2]), name:"one.csv")
        let second = CmsSessionResources()
        await second.closeAndWait()
        XCTAssertTrue(fm.fileExists(atPath:live.url.path))
        await first.closeAndWait()
        XCTAssertFalse(fm.fileExists(atPath:live.url.path))
    }
}
