import Foundation

/// Tells a connection that failed from an answer that refused. What counts as offline for the
/// app's own cache and outbox is beside them (`CmsOfflineOutbox.swift`).
public enum CmsOfflineError {
    /// The connection failed: before the request could go, or while its answer was awaited. In the second case the
    /// service may have done what it was asked, so only what looks first may be sent again.
    public static func isConnectionError(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return isPreSendCode(urlError.code) || isLostCode(urlError.code)
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            let code = URLError.Code(rawValue: ns.code)
            return isPreSendCode(code) || isLostCode(code)
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return isConnectionError(underlying)
        }
        return false
    }

    private static func isLostCode(_ code: URLError.Code) -> Bool {
        code == .timedOut || code == .networkConnectionLost
    }

    /// Returns true ONLY for transport failures that occur before a TCP/HTTP
    /// connection is established to the origin (zero bytes of the request could
    /// have been delivered to the server, so retrying a mutating write is safe
    /// and cannot cause duplicates). Deliberately excludes `.timedOut` and
    /// `.networkConnectionLost`, where a write may have already reached the server.
    public static func isPreSendNetworkError(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return isPreSendCode(urlError.code)
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            return isPreSendCode(URLError.Code(rawValue: ns.code))
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPreSendNetworkError(underlying)
        }
        return false
    }

    private static func isPreSendCode(_ code: URLError.Code) -> Bool {
        switch code {
        case .notConnectedToInternet,
             .cannotFindHost,
             .dnsLookupFailed,
             .cannotConnectToHost,
             .dataNotAllowed,
             .internationalRoamingOff,
             .cannotLoadFromNetwork:
            return true
        default:
            return false
        }
    }
}
