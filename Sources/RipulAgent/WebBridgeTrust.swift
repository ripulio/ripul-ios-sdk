import Foundation
import WebKit

/// Admission checks for native message handlers. Use WebKit's sender origin,
/// not the top-level URL or an origin supplied in the message body.
@MainActor
public enum WebBridgeTrust {
    public static func isFromMainFrame(_ message: WKScriptMessage, of expectedWebView: WKWebView?) -> Bool {
        guard let expectedWebView else { return false }
        return message.webView === expectedWebView && message.frameInfo.isMainFrame
    }

    public static func allows(_ message: WKScriptMessage, in expectedWebView: WKWebView?, origin url: URL) -> Bool {
        isFromMainFrame(message, of: expectedWebView) && matches(message.frameInfo.securityOrigin, url)
    }

    public static func matches(_ origin: WKSecurityOrigin, _ url: URL) -> Bool {
        matches(scheme: origin.protocol, host: origin.host, port: origin.port, url: url)
    }

    nonisolated static func matches(scheme: String, host: String, port: Int, url: URL) -> Bool {
        guard !scheme.isEmpty, !host.isEmpty,
              let expectedScheme = url.scheme?.lowercased(), scheme.lowercased() == expectedScheme,
              let expectedHost = url.host?.lowercased(), host.lowercased() == expectedHost else { return false }
        let defaultPort = expectedScheme == "https" ? 443 : expectedScheme == "http" ? 80 : 0
        // WebKit reports 0 for an implicit port. Do not treat it as a wildcard.
        return (port == 0 ? defaultPort : port) == (url.port ?? defaultPort)
    }

    public nonisolated static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let scheme = lhs.scheme, let host = lhs.host else { return false }
        guard lhs.port != 0, rhs.port != 0 else { return false }
        return matches(scheme: scheme, host: host, port: lhs.port ?? 0, url: rhs)
    }

    /// An HTTP(S) origin in the format used by JavaScript's location.origin.
    /// Use it to recheck the recipient inside WebContent when replying later.
    public static func webOriginString(_ origin: WKSecurityOrigin) -> String? {
        let scheme = origin.protocol.lowercased()
        guard scheme == "https" || scheme == "http", !origin.host.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = origin.host.lowercased()
        let defaultPort = scheme == "https" ? 443 : 80
        if origin.port != 0 && origin.port != defaultPort { parts.port = origin.port }
        return parts.string
    }

    public static func allowsAgentPage(_ message: WKScriptMessage, in expectedWebView: WKWebView?,
                                       baseURL: URL, standalone: Bool) -> Bool {
        guard isFromMainFrame(message, of: expectedWebView) else { return false }
        return standalone
            ? BundledAgentRuntime.shared.trusts(message)
            : matches(message.frameInfo.securityOrigin, baseURL)
    }
}
