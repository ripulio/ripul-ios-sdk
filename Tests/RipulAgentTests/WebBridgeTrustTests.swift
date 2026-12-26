import CryptoKit
import WebKit
import XCTest
@testable import RipulAgentCore
@testable import RipulCmsUI

final class WebBridgeTrustTests: XCTestCase {
    func testHostedOriginMatchesSchemeHostAndPort() {
        let hosted = URL(string: "https://demo.ripul.io")!
        XCTAssertTrue(WebBridgeTrust.matches(scheme: "https", host: "demo.ripul.io", port: 0, url: hosted))
        XCTAssertTrue(WebBridgeTrust.matches(scheme: "https", host: "demo.ripul.io", port: 443, url: hosted))
        XCTAssertFalse(WebBridgeTrust.matches(scheme: "http", host: "demo.ripul.io", port: 0, url: hosted))
        XCTAssertFalse(WebBridgeTrust.matches(scheme: "https", host: "demo.ripul.io", port: 444, url: hosted))
        XCTAssertFalse(WebBridgeTrust.matches(scheme: "https", host: "demo.ripul.io.example", port: 0, url: hosted))
        XCTAssertFalse(WebBridgeTrust.matches(scheme: "file", host: "", port: 0, url: URL(fileURLWithPath: "/tmp/page.html")))
    }

    @MainActor
    func testHostedPageAcceptsOnlyItsOwnMainFrameInItsOwnWebView() async throws {
        let page = """
            <script>webkit.messageHandlers.probe.postMessage("main")</script>
            <iframe srcdoc='<script>webkit.messageHandlers.probe.postMessage("child")</script>'></iframe>
            """
        let hosted = try LoopbackHTTPServer(initialMode: .html(page))
        let other = try LoopbackHTTPServer(initialMode: .html("<script>webkit.messageHandlers.probe.postMessage('other')</script>"))
        defer { hosted.stop(); other.stop() }
        let hostedURL = URL(string: "http://127.0.0.1:\(hosted.port)")!
        let otherURL = URL(string: "http://127.0.0.1:\(other.port)")!
        let main = expectation(description: "trusted main frame")
        let child = expectation(description: "same-origin child frame")
        let wrongPort = expectation(description: "other origin on the same host")
        let unrelatedView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        let probe = MessageProbe()
        let webView = makeWebView(probe)
        probe.receive = { [weak webView] message in
            let passes = WebBridgeTrust.allowsAgentPage(message, in: webView, baseURL: hostedURL, standalone: false)
            switch message.body as? String {
            case "main":
                XCTAssertTrue(passes)
                XCTAssertFalse(WebBridgeTrust.allows(message, in: unrelatedView, origin: hostedURL))
                XCTAssertFalse(WebBridgeTrust.allows(message, in: nil, origin: hostedURL))
                main.fulfill()
            case "child":
                XCTAssertFalse(passes)
                child.fulfill()
            case "other":
                XCTAssertFalse(passes)
                wrongPort.fulfill()
            default: XCTFail("Unexpected fixture message")
            }
        }
        webView.load(URLRequest(url: hostedURL))
        await fulfillment(of: [main, child], timeout: 10)
        webView.load(URLRequest(url: otherURL))
        await fulfillment(of: [wrongPort], timeout: 10)
    }

    @MainActor
    func testStandaloneAcceptsLiveBundleButNotAnotherLoopbackListener() async throws {
        let html = Data("<script>webkit.messageHandlers.probe.postMessage('bundle')</script>".utf8)
        let fixture = try makeBundle(html: html)
        defer { try? FileManager.default.removeItem(at: fixture.bundleURL) }
        let defaults = UserDefaults.standard
        let oldPort = defaults.object(forKey: "ripul.standalone.assetPort")
        defer { defaults.set(oldPort, forKey: "ripul.standalone.assetPort") }
        defaults.removeObject(forKey: "ripul.standalone.assetPort")
        let bundledURL = try await BundledAgentRuntime.shared.start(bundle: fixture)
        let other = try LoopbackHTTPServer(initialMode: .html("<script>webkit.messageHandlers.probe.postMessage('other')</script>"))
        defer { other.stop() }
        let otherURL = URL(string: "http://127.0.0.1:\(other.port)")!
        let realBundle = expectation(description: "bundled main frame")
        let unrelatedListener = expectation(description: "other loopback listener")
        let probe = MessageProbe()
        let webView = makeWebView(probe)
        probe.receive = { [weak webView] message in
            let passes = WebBridgeTrust.allowsAgentPage(message, in: webView, baseURL: otherURL, standalone: true)
            if message.body as? String == "bundle" {
                XCTAssertTrue(passes)
                realBundle.fulfill()
            } else {
                XCTAssertFalse(passes, "Standalone does not fall back to the configured hosted origin")
                unrelatedListener.fulfill()
            }
        }
        webView.load(URLRequest(url: bundledURL.appendingPathComponent("popup")))
        await fulfillment(of: [realBundle], timeout: 10)
        webView.load(URLRequest(url: otherURL))
        await fulfillment(of: [unrelatedListener], timeout: 10)
    }

    @MainActor
    private func makeWebView(_ probe: MessageProbe) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(probe, name: "probe")
        return WKWebView(frame: .zero, configuration: configuration)
    }

    @MainActor
    private final class MessageProbe: NSObject, WKScriptMessageHandler {
        var receive: ((WKScriptMessage) -> Void)?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            receive?(message)
        }
    }

    private func makeBundle(html: Data) throws -> Bundle {
        let bundle = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bundle")
        #if os(macOS)
        let contents = bundle.appendingPathComponent("Contents")
        let resources = contents.appendingPathComponent("Resources")
        #else
        let contents = bundle
        let resources = bundle
        #endif
        let runtime = resources.appendingPathComponent("StandaloneRuntime")
        try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
        let info: [String: String] = ["CFBundleIdentifier": "io.ripul.test.bridge-fixture", "CFBundlePackageType": "BNDL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let sha = SHA256.hash(data: html).map { String(format: "%02x", $0) }.joined()
        let manifest: [String: Any] = ["version": 1, "protocolVersion": 1, "entry": "popup.html",
                                       "files": ["popup.html": ["bytes": html.count, "sha256": sha]]]
        try JSONSerialization.data(withJSONObject: manifest).write(to: runtime.appendingPathComponent("runtime-manifest.json"))
        try html.write(to: runtime.appendingPathComponent("popup.html"))
        return try XCTUnwrap(Bundle(url: bundle))
    }
}
