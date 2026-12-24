import AuthenticationServices
import Network
import SwiftUI

/// `--web-sign-in <address>`: the system's sign-in sheet on that address, and what came back. With `popup`, on a
/// page of this app's own that signs in as Google's button does: in a second window, which tells the first and
/// closes, and the first then goes back to the app.
struct WebSignInFixture: View {
    let address: String
    @Environment(\.webAuthenticationSession) private var web
    @State private var answer = "nothing yet"

    var body: some View {
        VStack(spacing: 20) {
            Text(verbatim: answer).accessibilityIdentifier("WebSignIn.answer")
            Button("Open") { Task { await open() } }.accessibilityIdentifier("WebSignIn.open")
        }
    }

    private func open() async {
        if address == "popup" { PretendPage.serve() }
        guard let url = address == "popup" ? PretendPage.address : URL(string: address) else { return answer = "no address" }
        do { answer = try await web.authenticate(using: url, callbackURLScheme: "ripul", preferredBrowserSession: .ephemeral).absoluteString }
        catch { answer = "ended: \(error.localizedDescription)" }
    }
}

/// A website's own sign-in page, on a port of this simulator's own. It signs in as Google's button does: in a second
/// window, which tells the first and closes. Then it goes back to the app that opened it, with a code, as the
/// real one does (chrome-extension/src/cms/SiteAppSignIn).
enum PretendPage {
    static let code = "rsc_pretend"
    /// What the app that opened it said it would prove itself with.
    nonisolated(unsafe) private(set) static var challenge: String?
    nonisolated(unsafe) private static var listener: NWListener?
    /// Simulators share their Mac's ports: on one for all of them, an app was sent another's page.
    private static let port = 20000 + (ProcessInfo.processInfo.environment["SIMULATOR_UDID"].flatMap { UInt16($0.prefix(4), radix: 16) } ?? 0) % 20000
    static let host = "localhost:\(port)", address = URL(string: "http://\(host)/")!

    static func serve() {
        guard listener == nil, let made = try? NWListener(using: .tcp, on: NWEndpoint.Port(integerLiteral: port)) else { return }
        made.newConnectionHandler = { connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let asked = String(decoding: data ?? Data(), as: UTF8.self).split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                if let sent = URLComponents(string: asked)?.queryItems?.first(where: { $0.name == "app-sign-in" })?.value { challenge = sent }
                let page = asked.hasPrefix("/popup") ? popup : first
                let answer = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
                connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        made.start(queue: .main)
        listener = made
    }

    private static let head = "<!doctype html><meta name=viewport content='width=device-width'><style>body{font:20px system-ui;padding:40px}button{font:inherit;padding:16px}</style>"
    private static let first = head + """
    <button onclick="w=window.open('/popup','g_popup','width=500,height=600');document.getElementById('s').textContent=w?'window opened':'window refused'">Continue with pretend Google</button><p id=s>ready</p>
    <script>addEventListener('message',async e=>{document.getElementById('s').textContent='told '+e.data;await new Promise(r=>setTimeout(r,1500));
    location.replace((new URLSearchParams(location.search).get('redirect')||'ripul://site-sign-in')+'?code='+e.data)})</script>
    """
    private static let popup = head + """
    <p>Pretend Google</p><button onclick="opener?opener.postMessage('\(code)','*'):document.body.append(' no opener');window.close()">Allow</button>
    """
}
