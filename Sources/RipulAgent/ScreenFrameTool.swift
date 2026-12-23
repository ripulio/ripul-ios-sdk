import Foundation
#if canImport(UIKit)
import UIKit
#endif

// MARK: - screen_frame

/// One frame of the host app's screen for a live viewer: a small JPEG plus the
/// window size in points — the space `touch` takes, so a tap on the picture
/// maps straight to a touch. A viewer polls with `since` set to the last
/// frame's id and gets `unchanged` without an image while nothing moves.
public struct ScreenFrameTool: NativeTool {
    public let name = "screen_frame"
    /// A picture of the screen: shared only when the person shares their screen.
    public let access: NativeToolAccess = .readsScreen
    public let description = "One frame of the host app's screen for a live view: a JPEG (base64) and the window "
        + "size in points, the space touch uses. Pass since=<the previous frame's id>: if the screen hasn't "
        + "changed the result is unchanged:true with no image. Excludes the Ripul dev-assistant overlay."
    public let inputSchema: [String: Any] = ToolSchema.object(
        .string("since", "The previous frame's id; an unchanged screen then returns no image"),
        .integer("maxDimension", "Long side of the image in pixels (240–1200, default 640)"),
        .number("quality", "JPEG quality 0.2–0.9 (default 0.5)"),
        .string("purpose", "\"liveview\" when a Live View viewer asks; leave out otherwise"),
        .string("viewer", "The Live View viewer's name, shown on this device while it watches")
    )
    public var timeout: TimeInterval { 10 }

    /// SDK-internal — see `RipulDeveloperOnlyTool`.
    init() {}

    @MainActor
    public func execute(args: [String: Any]) async throws -> Any {
        try SecureInputProtection.checkScreen()
        #if canImport(UIKit)
        if let refusal = LiveStreamHost.shared.relayRefusal(args) {
            return ["success": false, "error": refusal]
        }
        guard let window = RipulChrome.inspectedWindow() else {
            return ["success": false, "error": "No app window on screen"]
        }
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            return ["success": false, "error": "The app window has no size"]
        }
        let maxDimension = CGFloat(min(max((args["maxDimension"] as? NSNumber)?.intValue ?? 640, 240), 1200))
        let quality = CGFloat(min(max((args["quality"] as? NSNumber)?.doubleValue ?? 0.5, 0.2), 0.9))
        // The whole window, or in a Debug build the part of the inspected one an agent asked for.
        var region = bounds
        #if DEBUG
        if window === RipulChrome.inspectedWindowOverride, let part = RipulChrome.inspectedRegionOverride {
            let clipped = part.intersection(bounds)
            if !clipped.isNull, clipped.width > 0, clipped.height > 0 { region = clipped }
        }
        #endif
        let factor = min(1, maxDimension / max(region.width, region.height))
        let size = CGSize(width: (region.width * factor).rounded(), height: (region.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        // 8-bit sRGB: the default wide-colour buffer made drawing about 2.5x
        // slower on an iPhone 15 (139 ms against 52 ms at 430x932), and JPEG
        // keeps 8 bits anyway.
        format.preferredRange = .standard
        format.opaque = true
        let started = CACurrentMediaTime()
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: CGRect(x: -region.minX * factor, y: -region.minY * factor,
                                            width: bounds.width * factor, height: bounds.height * factor),
                                 afterScreenUpdates: false)
        }
        let drawn = CACurrentMediaTime()
        guard let jpeg = image.jpegData(compressionQuality: quality) else {
            return ["success": false, "error": "Could not encode the frame"]
        }
        let id = ScreenFrameID.of(jpeg)
        let liveInstallId = RipulLiveViewIdentity.ensureDeviceBoundInstallId()
        var result: [String: Any] = ["success": true, "frame": id,
                                     "captureMs": ((drawn - started) * 1000).rounded(),
                                     "encodeMs": ((CACurrentMediaTime() - drawn) * 1000).rounded(),
                                     "width": Double(bounds.width), "height": Double(bounds.height),
                                     "installId": liveInstallId,
                                     "installationId": InstallationIdentity.id,
                                     "processId": RipulLiveViewIdentity.processId,
                                     "model": RipulLiveViewIdentity.model,
                                     "modelName": RipulLiveViewIdentity.modelName,
                                     "app": RipulLiveViewIdentity.appName,
                                     "system": UIDevice.current.systemVersion]
        if let fingerprint = InstallationIdentity.deviceFingerprint {
            result["deviceFingerprint"] = fingerprint
        }
        // A simulator says which one it is, so the Mac can show it in the chat that drives it.
        if let udid = ProcessInfo.processInfo.environment["SIMULATOR_UDID"], UUID(uuidString: udid) != nil {
            result["simulatorUdid"] = udid
        }
        if let since = args["since"] as? String, since == id {
            result["unchanged"] = true
        } else {
            result["jpeg"] = jpeg.base64EncodedString()
            result["pixelWidth"] = Int(size.width)
            result["pixelHeight"] = Int(size.height)
        }
        return result
        #else
        return ["success": false, "error": "screen_frame needs UIKit"]
        #endif
    }
}

/// A frame's identity: FNV-1a over its JPEG bytes. The same pixels encode to
/// the same bytes, so an unchanged screen keeps its id.
enum ScreenFrameID {
    static func of(_ data: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
    }
}

/// Which install of the SDK a frame came from, so a viewer can tell that a
/// device it lists is the phone it's running on (the relay names every
/// iPhone of an account alike).
public enum RipulLiveViewIdentity {
    private static let key = "ripul.liveview.installId"
    private static let vendorKey = "ripul.liveview.installId.vendor"

    /// Ephemeral identity for this running process only (never persisted or backed up).
    public static let processId: String = UUID().uuidString

    public static var installId: String {
        if let existing = UserDefaults.standard.string(forKey: key) { return existing }
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: key)
        return created
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cachedBoundInstallId: String?
    nonisolated(unsafe) private static var cachedLocalIdentity: LocalDeviceIdentity?

    /// Generates and persists a fresh Live View install id, clearing any remembered vendor binding.
    @discardableResult
    public static func reset() -> String {
        let created = UUID().uuidString
        UserDefaults.standard.set(created, forKey: key)
        UserDefaults.standard.removeObject(forKey: vendorKey)
        cacheLock.withLock {
            cachedBoundInstallId = nil
            cachedLocalIdentity = nil
        }
        return created
    }

    /// Returns a Live View install id bound to the current device's hardware-scoped vendor fingerprint,
    /// resetting any backup-cloned id left behind from another device.
    @MainActor
    public static func ensureDeviceBoundInstallId() -> String {
        if let cached = cacheLock.withLock({ cachedBoundInstallId }) {
            return cached
        }
        guard let fingerprint = InstallationIdentity.deviceFingerprint, !fingerprint.isEmpty else {
            let resolved = installId
            cacheLock.withLock { cachedBoundInstallId = resolved }
            return resolved
        }
        if let storedVendor = UserDefaults.standard.string(forKey: vendorKey),
           !storedVendor.isEmpty,
           storedVendor.caseInsensitiveCompare(fingerprint) != .orderedSame {
            _ = reset()
        }
        let resolved = installId
        if UserDefaults.standard.string(forKey: vendorKey)?.caseInsensitiveCompare(fingerprint) != .orderedSame {
            UserDefaults.standard.set(fingerprint, forKey: vendorKey)
        }
        cacheLock.withLock { cachedBoundInstallId = resolved }
        return resolved
    }

    /// Pure snapshot of the viewing app's local identity for testing and comparison.
    public struct LocalDeviceIdentity: Sendable {
        public let isMacOrCatalyst: Bool
        public let isSimulator: Bool
        public let hardware: String
        public let installationId: String
        public let liveInstallId: String
        public let processId: String
        public let deviceFingerprint: String?
        public let simulatorUdid: String?

        public init(isMacOrCatalyst: Bool, isSimulator: Bool, hardware: String,
                    installationId: String, liveInstallId: String, processId: String,
                    deviceFingerprint: String? = nil, simulatorUdid: String? = nil) {
            self.isMacOrCatalyst = isMacOrCatalyst
            self.isSimulator = isSimulator
            self.hardware = hardware
            self.installationId = installationId
            self.liveInstallId = liveInstallId
            self.processId = processId
            self.deviceFingerprint = deviceFingerprint
            self.simulatorUdid = simulatorUdid
        }
    }

    /// Pure snapshot of a remote streaming peer's identity signals.
    public struct RemoteDeviceIdentity: Sendable {
        public let clientId: String?
        public let liveInstallId: String?
        public let installationId: String?
        public let processId: String?
        public let deviceFingerprint: String?
        public let hardware: String?
        public let isSimulator: Bool
        public let simulatorUdid: String?

        public init(clientId: String? = nil, liveInstallId: String? = nil, installationId: String? = nil,
                    processId: String? = nil, deviceFingerprint: String? = nil, hardware: String? = nil,
                    isSimulator: Bool = false, simulatorUdid: String? = nil) {
            self.clientId = clientId
            self.liveInstallId = liveInstallId
            self.installationId = installationId
            self.processId = processId
            self.deviceFingerprint = deviceFingerprint
            self.hardware = hardware
            self.isSimulator = isSimulator
            self.simulatorUdid = simulatorUdid
        }
    }

    /// Returns whether a remote Live View stream belongs to the physical device currently running this app.
    public static func matchesThisDevice(local: LocalDeviceIdentity, remote: RemoteDeviceIdentity) -> Bool {
        func nonEmpty(_ s: String?) -> String? {
            guard let trimmed = s?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }
        // 1. A Mac or Catalyst viewer is never an iOS phone or simulator.
        if local.isMacOrCatalyst { return false }
        // 2. Simulators and physical devices never match across classes.
        if local.isSimulator != remote.isSimulator { return false }
        // 3. On a simulator, conflicting simulator UDIDs never match.
        if local.isSimulator,
           let localUdid = nonEmpty(local.simulatorUdid),
           let remoteUdid = nonEmpty(remote.simulatorUdid),
           localUdid.caseInsensitiveCompare(remoteUdid) != .orderedSame {
            return false
        }
        // 4. Different hardware models (e.g. iPhone18,2 vs iPhone19,4) never match.
        if let remoteHardware = nonEmpty(remote.hardware),
           let localHardware = nonEmpty(local.hardware),
           remoteHardware != localHardware {
            return false
        }
        // 5. Ephemeral per-process UUID matches this running app instantaneously; otherwise rely on hardware vendor fingerprint.
        if let remoteProcess = nonEmpty(remote.processId) {
            if remoteProcess == local.processId { return true }
            if let localFP = nonEmpty(local.deviceFingerprint),
               let remoteFP = nonEmpty(remote.deviceFingerprint) {
                return localFP.caseInsensitiveCompare(remoteFP) == .orderedSame
            }
            return false
        }
        // 6. Hardware-bound vendor fingerprint (cannot travel across iCloud/Finder backups).
        if let localFP = nonEmpty(local.deviceFingerprint),
           let remoteFP = nonEmpty(remote.deviceFingerprint) {
            return localFP.caseInsensitiveCompare(remoteFP) == .orderedSame
        }
        // 7. Relay-enforced InstallationIdentity client segment.
        let remoteInstallSegment: String? = {
            if let rawInstall = nonEmpty(remote.installationId) {
                return rawInstall.replacingOccurrences(of: "-", with: "").uppercased()
            }
            if let clientId = nonEmpty(remote.clientId) {
                let withoutWindow = clientId.split(separator: "~").first.map(String.init) ?? clientId
                let lastPart = withoutWindow.split(separator: "-").last.map(String.init) ?? withoutWindow
                return nonEmpty(lastPart)?.uppercased()
            }
            return nil
        }()
        let localInstallSegment = nonEmpty(local.installationId)?
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
        if let remoteSeg = remoteInstallSegment, let localSeg = localInstallSegment {
            if remoteSeg != localSeg { return false }
            if let remoteLive = nonEmpty(remote.liveInstallId), remoteLive != local.liveInstallId {
                return false
            }
            return true
        }
        // 8. Legacy fallback when only raw liveInstallId is present (already gated by 1-4).
        guard let remoteLive = nonEmpty(remote.liveInstallId),
              let localLive = nonEmpty(local.liveInstallId) else {
            return false
        }
        return remoteLive == localLive
    }

    @MainActor
    public static func currentLocalIdentity() -> LocalDeviceIdentity {
        if let cached = cacheLock.withLock({ cachedLocalIdentity }) {
            return cached
        }
        #if os(macOS)
        let isMacOrCatalyst = true
        #else
        let isMacOrCatalyst = ProcessInfo.processInfo.isMacCatalystApp
        #endif
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        let resolved = LocalDeviceIdentity(
            isMacOrCatalyst: isMacOrCatalyst,
            isSimulator: isSimulator,
            hardware: model,
            installationId: InstallationIdentity.id,
            liveInstallId: ensureDeviceBoundInstallId(),
            processId: processId,
            deviceFingerprint: InstallationIdentity.deviceFingerprint,
            simulatorUdid: ProcessInfo.processInfo.environment["SIMULATOR_UDID"]
        )
        cacheLock.withLock { cachedLocalIdentity = resolved }
        return resolved
    }

    @MainActor
    public static func isThisDevice(clientId: String?, liveInstallId: String?, installationId: String?,
                                    processId: String?, deviceFingerprint: String?, hardware: String?,
                                    isSimulator: Bool, simulatorUdid: String?) -> Bool {
        matchesThisDevice(
            local: currentLocalIdentity(),
            remote: RemoteDeviceIdentity(
                clientId: clientId,
                liveInstallId: liveInstallId,
                installationId: installationId,
                processId: processId,
                deviceFingerprint: deviceFingerprint,
                hardware: hardware,
                isSimulator: isSimulator,
                simulatorUdid: simulatorUdid
            )
        )
    }

    private static let cachedModel: String = {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }()

    /// The hardware identifier, e.g. "iPhone16,2" (a simulator reports the one it simulates).
    public static var model: String { cachedModel }

    /// What people call the model ("iPhone 15 Pro Max"). iOS won't give an app
    /// the name the owner chose for the phone, so this is the best label there is.
    public static var modelName: String { name(forModel: model) }

    /// The app's own name, as on the home screen.
    public static var appName: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleDisplayName"] as? String ?? info?["CFBundleName"] as? String ?? "App"
    }

    /// "iPhone 15 Pro Max" for "iPhone16,2"; the family, or the identifier itself, for one not listed.
    public static func name(forModel model: String) -> String {
        let names: [String: String] = [
            "iPhone14,2": "iPhone 13 Pro", "iPhone14,3": "iPhone 13 Pro Max", "iPhone14,4": "iPhone 13 mini",
            "iPhone14,5": "iPhone 13", "iPhone14,6": "iPhone SE", "iPhone14,7": "iPhone 14",
            "iPhone14,8": "iPhone 14 Plus", "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus", "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max", "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max", "iPhone18,3": "iPhone 17",
            "iPhone18,4": "iPhone Air", "iPhone18,5": "iPhone 17e", "iPhone19,2": "iPhone 18 Pro",
            "iPhone19,4": "iPhone Duo",
        ]
        if let known = names[model] { return known }
        for family in ["iPhone", "iPad", "Mac"] where model.hasPrefix(family) { return family }
        return model
    }
}
