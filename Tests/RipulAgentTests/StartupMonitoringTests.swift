import XCTest
import WebKit
import Darwin
@testable import RipulAgentCore
import RipulCmsCore
@testable import RipulCmsUI

/// Minimal loopback TCP/HTTP server for exercising real `WKWebView` provisional
/// navigation failures, hanging requests, and retries without external network.
final class LoopbackHTTPServer: @unchecked Sendable {
    enum Mode {
        case reset   // TCP RST immediately -> didFailProvisionalNavigation
        case hang    // accept and hold open without replying
        case html(String)
    }

    private let listenFD: Int32
    let port: UInt16
    private let lock = NSLock()
    private var mode: Mode
    private var requestLines: [String] = []
    private var clientFDs: Set<Int32> = []
    private var stopped = false
    private let queue = DispatchQueue(label: "ripul.test.loopback-http")

    init(initialMode: Mode) throws {
        self.mode = initialMode
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, listen(fd, 16) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }

        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        self.listenFD = fd
        self.port = UInt16(bigEndian: bound.sin_port)

        queue.async { [weak self] in self?.acceptLoop() }
    }

    func setMode(_ next: Mode) {
        lock.lock()
        mode = next
        lock.unlock()
    }

    var requests: [String] {
        lock.withLock { requestLines }
    }

    func stop() {
        lock.lock()
        if stopped { lock.unlock(); return }
        stopped = true
        for fd in clientFDs { shutdown(fd, SHUT_RDWR) }
        lock.unlock()
        shutdown(listenFD, SHUT_RDWR)
        close(listenFD)
    }

    deinit { stop() }

    private func acceptLoop() {
        while true {
            var clientAddr = sockaddr_in()
            var clientLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(listenFD, $0, &clientLen)
                }
            }
            if clientFD < 0 { break }

            lock.lock()
            let isStopped = stopped
            if !isStopped { clientFDs.insert(clientFD) }
            lock.unlock()
            if isStopped { close(clientFD); break }

            DispatchQueue.global(qos: .userInitiated).async { [self] in
                defer {
                    lock.withLock { _ = clientFDs.remove(clientFD) }
                    close(clientFD)
                }
                handle(clientFD)
            }
        }
    }

    private func handle(_ fd: Int32) {
        if case .reset = lock.withLock({ mode }) {
            var reset = linger(l_onoff: 1, l_linger: 0)
            setsockopt(fd, SOL_SOCKET, SO_LINGER, &reset, socklen_t(MemoryLayout<linger>.size))
            return
        }

        var noPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noPipe, socklen_t(MemoryLayout<Int32>.size))
        var buffer = [UInt8](repeating: 0, count: 4096)
        var pending = Data()
        let headerEnd = Data("\r\n\r\n".utf8)
        while true {
            if let end = pending.range(of: headerEnd) {
                let header = String(decoding: pending[..<end.lowerBound], as: UTF8.self)
                pending.removeSubrange(..<end.upperBound)
                let currentMode = lock.withLock {
                    requestLines.append(header.components(separatedBy: "\r\n")[0])
                    return mode
                }
                // WebKit may reuse a socket after cancelling a request which has
                // not committed. Hang only that request and read the next one
                // even if it arrives on the same TCP connection.
                if case .hang = currentMode { continue }
                guard case .html(let body) = currentMode else { return }
                let bodyData = Data(body.utf8)
                let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                let payload = Data(reply.utf8) + bodyData
                payload.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    var sent = 0
                    while sent < payload.count {
                        let count = send(fd, base.advanced(by: sent), payload.count - sent, 0)
                        if count <= 0 { break }
                        sent += count
                    }
                }
                return
            }
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0, pending.count + count <= 16_384 else { return }
            pending.append(contentsOf: buffer.prefix(count))
        }
    }

}

final class StartupMonitoringTests: XCTestCase {
    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    @MainActor
    func testBridgeConnectionStillWaitsForReturningUsersToken() async {
        let bridge = AgentBridge()
        var auth: String? = "unknown"
        bridge.startupAuthenticationState = { auth }
        bridge.beginStartupMonitoring()
        let start = ProcessInfo.processInfo.systemUptime
        bridge.isConnected = true
        bridge.updateStartupMonitoring(at: start, isActive: true)
        XCTAssertEqual(bridge.startupLoadState.message, "Signing in…")

        bridge.updateStartupMonitoring(at: start + 20, isActive: true)
        XCTAssertNil(bridge.loadError)
        XCTAssertTrue(bridge.startupLoadState.isTakingLonger)
        auth = "alive"
        bridge.updateStartupMonitoring(at: start + 25, isActive: true)
        XCTAssertEqual(bridge.startupLoadState.message, "Restoring your session…")
        bridge.updateStartupMonitoring(at: start + 54, isActive: true)
        XCTAssertNil(bridge.loadError)
        bridge.updateStartupMonitoring(at: start + 55, isActive: true)
        XCTAssertEqual(bridge.loadError, "Signing in didn’t complete")

        // A late token heals the timeout without requiring a reload.
        auth = nil
        bridge.updateStartupMonitoring(at: start + 56, isActive: true)
        XCTAssertNil(bridge.loadError)
        XCTAssertNil(bridge.loadErrorDetails)
        XCTAssertEqual(bridge.startupLoadState.message, "Ready")
    }

    @MainActor
    func testResourcesExtendStartupAndRetryResetsDeadline() async {
        let bridge = AgentBridge()
        bridge.beginStartupMonitoring()
        let start = ProcessInfo.processInfo.systemUptime
        bridge.updateStartupMonitoring(at: start, isActive: true)
        bridge.updateStartupMonitoring(at: start + 20, isActive: true)
        bridge.recordStartupProgress()
        bridge.updateStartupMonitoring(at: start + 40, isActive: true)
        XCTAssertNil(bridge.loadError)
        bridge.updateStartupMonitoring(at: start + 50, isActive: true)
        XCTAssertNotNil(bridge.loadError)

        bridge.beginStartupMonitoring()
        let retry = ProcessInfo.processInfo.systemUptime
        bridge.updateStartupMonitoring(at: retry, isActive: true)
        bridge.updateStartupMonitoring(at: retry + 20, isActive: true)
        XCTAssertNil(bridge.loadError)
    }

    @MainActor
    func testNavigationDoesNotResetOverallStartupBudget() async {
        let bridge = AgentBridge()
        bridge.beginStartupMonitoring()
        let start = ProcessInfo.processInfo.systemUptime
        bridge.updateStartupMonitoring(at: start, isActive: true)
        for offset in stride(from: 20, through: 100, by: 20) {
            bridge.updateStartupMonitoring(at: start + Double(offset), isActive: true)
            bridge.pageDidStartLoading()
            XCTAssertNil(bridge.loadError)
        }
        bridge.updateStartupMonitoring(at: start + 120, isActive: true)
        XCTAssertTrue(bridge.loadErrorDetails?.contains("2-minute") == true)
    }

    @MainActor
    func testRealLoadErrorsAreNotReplacedByWatchdog() async {
        let bridge = AgentBridge()
        bridge.beginStartupMonitoring()
        let start = ProcessInfo.processInfo.systemUptime
        bridge.updateStartupMonitoring(at: start, isActive: true)
        bridge.loadError = "No internet connection"
        bridge.loadErrorDetails = "The internet connection appears to be offline."
        bridge.updateStartupMonitoring(at: start + 40, isActive: true)
        XCTAssertEqual(bridge.loadError, "No internet connection")
    }

    @MainActor
    func testReloadAfterProvisionalFailureLoadsInitialURL() async throws {
        let server = try LoopbackHTTPServer(initialMode: .reset)
        defer { server.stop() }

        let bridge = AgentBridge()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let coordinator = AgentWebView.Coordinator(bridge: bridge, baseURL: URL(string: "http://127.0.0.1:\(server.port)")!)
        webView.navigationDelegate = coordinator
        let initialURL = URL(string: "http://127.0.0.1:\(server.port)/popup#/?native=true")!
        bridge.initialURL = initialURL
        bridge.attach(to: webView)

        webView.load(URLRequest(url: AgentBridge.cacheBustedURL(initialURL, timestampMs: 1)))

        let failed = await waitUntil { bridge.loadError != nil }
        XCTAssertTrue(failed, "Initial provisional navigation should surface loadError")
        XCTAssertNil(webView.backForwardList.currentItem, "Provisional failure leaves currentItem nil")
        XCTAssertNil(webView.url, "Provisional failure leaves webView.url nil")

        // Server recovers — Retry must actually load initialURL instead of calling no-op webView.reload().
        server.setMode(.html("<!doctype html><html><head><title>RipulOK</title></head><body>ok</body></html>"))
        bridge.reload()

        XCTAssertNil(bridge.loadError)
        let loaded = await waitUntil { bridge.startupNavigationFinished }
        XCTAssertTrue(loaded, "Retry after provisional failure must complete navigation once server is reachable")
        XCTAssertEqual(webView.title, "RipulOK")
        XCTAssertEqual(webView.url?.path, "/popup")
        XCTAssertEqual(webView.url?.fragment, "/?native=true")
        XCTAssertNil(bridge.loadError)
    }

    @MainActor
    func testReloadDuringHangingProvisionalLoadSendsFreshRequest() async throws {
        let server = try LoopbackHTTPServer(initialMode: .hang)
        defer { server.stop() }

        let bridge = AgentBridge()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let coordinator = AgentWebView.Coordinator(bridge: bridge, baseURL: URL(string: "http://127.0.0.1:\(server.port)")!)
        webView.navigationDelegate = coordinator
        let initialURL = URL(string: "http://127.0.0.1:\(server.port)/popup#/?native=true")!
        bridge.initialURL = initialURL
        bridge.attach(to: webView)

        webView.load(URLRequest(url: AgentBridge.cacheBustedURL(initialURL, timestampMs: 1)))

        let hung = await waitUntil { server.requests.count == 1 && webView.isLoading }
        XCTAssertTrue(hung, "First provisional request should reach the server and remain uncommitted")
        XCTAssertNil(webView.backForwardList.currentItem)

        server.setMode(.html("<!doctype html><html><head><title>RecoveredHang</title></head><body>ok</body></html>"))
        bridge.reload()

        let loaded = await waitUntil { bridge.startupNavigationFinished }
        XCTAssertTrue(loaded, "Retry during a hanging provisional load must send a new HTTP request")
        XCTAssertGreaterThanOrEqual(server.requests.count, 2)
        XCTAssertEqual(server.requests.first, "GET /popup?_cb=1 HTTP/1.1")
        let retry = try XCTUnwrap(server.requests.dropFirst().first)
        XCTAssertTrue(retry.hasPrefix("GET /popup?_cb="), retry)
        XCTAssertNotEqual(retry, server.requests.first)
        XCTAssertEqual(webView.title, "RecoveredHang")
        XCTAssertNil(bridge.loadError)
    }

    @MainActor
    func testClearCacheAndReloadAfterProvisionalFailureLoadsInitialURL() async throws {
        let server = try LoopbackHTTPServer(initialMode: .reset)
        defer { server.stop() }

        let bridge = AgentBridge()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: config)
        let coordinator = AgentWebView.Coordinator(bridge: bridge, baseURL: URL(string: "http://127.0.0.1:\(server.port)")!)
        webView.navigationDelegate = coordinator
        let initialURL = URL(string: "http://127.0.0.1:\(server.port)/popup#/?native=true")!
        bridge.initialURL = initialURL
        bridge.attach(to: webView)

        webView.load(URLRequest(url: AgentBridge.cacheBustedURL(initialURL, timestampMs: 1)))
        let failed = await waitUntil { bridge.loadError != nil }
        XCTAssertTrue(failed)
        XCTAssertNil(webView.url)

        server.setMode(.html("<!doctype html><html><head><title>CacheClearedOK</title></head><body>ok</body></html>"))
        bridge.clearCacheAndReload()

        let loaded = await waitUntil { bridge.startupNavigationFinished }
        XCTAssertTrue(loaded, "Clear Cache & Reload must fall back to initialURL when webView.url is nil")
        XCTAssertEqual(webView.title, "CacheClearedOK")
        XCTAssertNil(bridge.loadError)
    }

    @MainActor
    func testReloadWithNilWebViewClearsErrorAndTriggersPreparationRetry() async {
        let bridge = AgentBridge()
        bridge.beginStartupMonitoring()
        bridge.loadError = "Startup is taking too long"
        bridge.loadErrorDetails = "Stage: Preparing app…"
        XCTAssertEqual(bridge.startupPreparationGeneration, 0)

        bridge.reload()

        XCTAssertNil(bridge.loadError)
        XCTAssertNil(bridge.loadErrorDetails)
        XCTAssertEqual(bridge.startupPreparationGeneration, 1)
        XCTAssertTrue(bridge.startupMonitoring)
    }

    @MainActor
    func testStaleWebViewFailureDoesNotClobberReplacementWebView() async {
        let bridge = AgentBridge()
        let wv1 = WKWebView(frame: .zero)
        let wv2 = WKWebView(frame: .zero)
        let coordinator1 = AgentWebView.Coordinator(bridge: bridge, baseURL: URL(string: "http://127.0.0.1")!)

        bridge.attach(to: wv1)
        bridge.loadError = "No internet connection"
        bridge.loadErrorDetails = "stale error from page 1"

        // Attaching page 2 clears stale errors from page 1.
        bridge.attach(to: wv2)
        XCTAssertNil(bridge.loadError)
        XCTAssertNil(bridge.loadErrorDetails)

        // Late provisional failure arriving from retired page 1 is ignored.
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        coordinator1.webView(wv1, didFailProvisionalNavigation: nil, withError: offline)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(bridge.loadError)
    }

    @MainActor
    func testCacheBustedURLReplacesParamAndPreservesFragment() {
        let original = URL(string: "https://demo.ripul.io/popup?_cb=100&foo=bar#/?native=true&theme=dark")!
        let busted = AgentBridge.cacheBustedURL(original, timestampMs: 200)
        let components = URLComponents(url: busted, resolvingAgainstBaseURL: false)
        let cbValues = components?.queryItems?.filter { $0.name == "_cb" }.map(\.value)
        XCTAssertEqual(cbValues, ["200"])
        XCTAssertEqual(components?.queryItems?.first(where: { $0.name == "foo" })?.value, "bar")
        XCTAssertEqual(components?.fragment, "/?native=true&theme=dark")
    }
}
