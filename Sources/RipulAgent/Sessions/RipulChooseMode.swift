import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Choose-mode state for the `ripul://choose` hand-off: another app asks Ripul
/// (or an SDK host) for a session to work in; picking a row returns the session
/// to the caller via its callback URL instead of opening it.
///
/// Ported verbatim from the native app (`iOS/ContentView.swift`) for the M8
/// whole-screen extraction. The screen treats it as an optional slot — hosts
/// without a choose hand-off pass nil and no banner/interception appears.
@available(iOS 15.0, macOS 13.0, *)
public final class RipulChooseMode: ObservableObject {
    /// Shared instance for hosts that use the `ripul://choose` URL hand-off
    /// (the first-party app). SDK hosts may instead own an instance and pass
    /// it via `RipulAgentScreenSlots.chooseMode`.
    public static let shared = RipulChooseMode()

    @Published public private(set) var active = false
    public private(set) var appName: String?
    private var callback: URL?
    private let allowedCallback: URL?

    public convenience init() { self.init(allowedCallback: URL(string: "wac://ripul-session")!) }

    /// SDK hosts can register one exact hand-off URL for their own integration.
    /// Set this in native code, never from the incoming deep link.
    public init(allowedCallback: URL) {
        self.allowedCallback = Self.normalizedCallback(allowedCallback)
    }

    private static func normalizedCallback(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(),
              !["javascript", "data", "file", "ripul", "http", "about", "blob"].contains(scheme),
              let host = parts.percentEncodedHost?.lowercased(), !host.isEmpty, !host.contains("%"),
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil else { return nil }
        // The callback result replaces the caller's query with the picked session.
        parts.scheme = scheme
        parts.percentEncodedHost = host
        parts.query = nil
        return parts.url
    }

    /// A deep link does not identify its sender. Accept only the exact
    /// configured endpoint and ignore a caller-supplied display name.
    @discardableResult
    public func begin(callback: URL, appName _: String?) -> Bool {
        guard let allowedCallback, Self.normalizedCallback(callback) == allowedCallback else { return false }
        self.callback = allowedCallback
        self.appName = allowedCallback.scheme == "https" ? allowedCallback.host : allowedCallback.scheme?.uppercased()
        active = true
        return true
    }

    public func cancel() { active = false; callback = nil; appName = nil }

    /// Return the picked session to the caller, then exit choose mode.
    public func pick(_ session: ChatSession) {
        guard active, let cb = callback,
              var comps = URLComponents(url: cb, resolvingAgainstBaseURL: false) else { cancel(); return }
        comps.queryItems = [URLQueryItem(name: "id", value: session.id),
                            URLQueryItem(name: "title", value: session.displayName)]
        let out = comps.url
        cancel()
        if let out {
            #if os(iOS)
            UIApplication.shared.open(out)
            #elseif os(macOS)
            NSWorkspace.shared.open(out)
            #endif
        }
    }
}
