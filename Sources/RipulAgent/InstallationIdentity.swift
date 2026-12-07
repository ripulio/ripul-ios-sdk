import CryptoKit
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Stable per-installation identity for this app install.
///
/// Backed by `UserDefaults.standard`, which survives an install-over
/// (devicectl / OTA — the app data container is preserved) but is wiped by a
/// full uninstall (container deleted). That lifetime deliberately matches the
/// web layer's localStorage caches (pairings, roomId): an install-over keeps
/// identity AND caches, so the client rejoins the relay with the SAME clientId
/// and the relay's same-clientId replace logic evicts the pre-install ghost
/// immediately instead of waiting for the ~90s stale reaper; an uninstall
/// wipes both, so regenerating a fresh identity is correct there.
///
/// Injected into the web layer as `window.__ripulInstallationId` at document
/// start (see AgentWebView).
public enum InstallationIdentity {

    private static let defaultsKey = "ripul.installationId"
    private static var cached: String?

    /// Raw UUID, stable for the lifetime of the install.
    public static var id: String {
        if let cached { return cached }
        if let existing = UserDefaults.standard.string(forKey: defaultsKey) {
            cached = existing
            return existing
        }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: defaultsKey)
        cached = fresh
        return fresh
    }

    /// A fresh id for this install, for a device that came with another's: set
    /// up from that device's backup, the two joined every relay room as one
    /// client and took each other's place (`DeviceIdentityConflict`).
    @discardableResult
    public static func reset() -> String {
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: defaultsKey)
        cached = fresh
        RipulLiveViewIdentity.reset()
        return fresh
    }

    /// The device this install runs on, as the relay is told it: iOS's
    /// per-vendor device id, hashed, which no backup carries to another device.
    /// The same phone reconnecting gives the same value; a second device that
    /// came with a copy of `id` gives another. Nil on the Mac.
    @MainActor private static var cachedDeviceFingerprint: String?

    @MainActor public static var deviceFingerprint: String? {
        if let cachedDeviceFingerprint { return cachedDeviceFingerprint }
        #if canImport(UIKit)
        guard let vendor = UIDevice.current.identifierForVendor else { return nil }
        let digest = SHA256.hash(data: Data("ripul.device.\(vendor.uuidString)".utf8))
        let fingerprint = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        cachedDeviceFingerprint = fingerprint
        return fingerprint
        #else
        return nil
        #endif
    }

    /// Hyphen-free form for embedding in relay clientIds — the web layer parses
    /// `controller-<userId>-<suffix>` by splitting on '-', so the suffix must
    /// not contain hyphens.
    public static var clientIdSegment: String {
        id.replacingOccurrences(of: "-", with: "")
    }
}
