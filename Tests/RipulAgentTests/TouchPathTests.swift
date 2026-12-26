import CoreGraphics
import XCTest
@testable import RipulAgentCore
import RipulCmsEngine

final class TouchPathTests: XCTestCase {
    func testMovesEndAtTheLiftPointAndExcludeTheStart() {
        let moves = TouchPath.moves(from: CGPoint(x: 0, y: 100), to: CGPoint(x: 0, y: 0), steps: 4)
        XCTAssertEqual(moves, [CGPoint(x: 0, y: 75), CGPoint(x: 0, y: 50), CGPoint(x: 0, y: 25), CGPoint(x: 0, y: 0)])
    }

    func testStepsAreAboutSixtyPerSecondWithAFloor() {
        XCTAssertEqual(TouchPath.steps(for: 0.25), 15)
        XCTAssertEqual(TouchPath.steps(for: 1), 60)
        XCTAssertEqual(TouchPath.steps(for: 0), 2)
        XCTAssertEqual(TouchPath.moves(from: .zero, to: CGPoint(x: 10, y: 0), steps: 0), [CGPoint(x: 10, y: 0)])
    }

    func testSpreadOffsetsCentreAnyNumberOfFingers() {
        XCTAssertEqual(TouchPath.spreadOffsets(count: 1, spread: 60), [0])
        XCTAssertEqual(TouchPath.spreadOffsets(count: 2, spread: 60), [-30, 30])
        XCTAssertEqual(TouchPath.spreadOffsets(count: 3, spread: 52), [-52, 0, 52])
        XCTAssertEqual(TouchPath.spreadOffsets(count: 4, spread: 40), [-60, -20, 20, 60])
    }
}

final class ScreenFrameIDTests: XCTestCase {
    func testSameBytesSameIdDifferentBytesDifferentId() {
        let a = ScreenFrameID.of(Data([1, 2, 3]))
        XCTAssertEqual(a, ScreenFrameID.of(Data([1, 2, 3])))
        XCTAssertNotEqual(a, ScreenFrameID.of(Data([1, 2, 4])))
        XCTAssertEqual(ScreenFrameID.of(Data()), "cbf29ce484222325")
    }
}

final class LiveViewIdentityTests: XCTestCase {
    func testModelNames() {
        XCTAssertEqual(RipulLiveViewIdentity.name(forModel: "iPhone16,2"), "iPhone 15 Pro Max")
        XCTAssertEqual(RipulLiveViewIdentity.name(forModel: "iPhone18,5"), "iPhone 17e")
        XCTAssertEqual(RipulLiveViewIdentity.name(forModel: "iPhone18,2"), "iPhone 17 Pro Max")
        XCTAssertEqual(RipulLiveViewIdentity.name(forModel: "iPhone99,9"), "iPhone")
        XCTAssertEqual(RipulLiveViewIdentity.name(forModel: "iPad16,3"), "iPad")
    }

    func testMatchesThisDeviceRejectsMacCatalystAndSimulatorMismatches() {
        let macLocal = RipulLiveViewIdentity.LocalDeviceIdentity(
            isMacOrCatalyst: true,
            isSimulator: false,
            hardware: "arm64",
            installationId: "85F5752F-AA64-4597-AFA6-AE59FB201773",
            liveInstallId: "CLONED-LIVE-ID",
            processId: "PROC-MAC",
            deviceFingerprint: nil
        )
        let phoneRemote = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-85F5752FAA644597AFA6AE59FB201773",
            liveInstallId: "CLONED-LIVE-ID",
            installationId: "85F5752F-AA64-4597-AFA6-AE59FB201773",
            processId: "PROC-MAC",
            hardware: "iPhone18,2",
            isSimulator: false
        )
        XCTAssertFalse(RipulLiveViewIdentity.matchesThisDevice(local: macLocal, remote: phoneRemote))

        let phoneLocal = RipulLiveViewIdentity.LocalDeviceIdentity(
            isMacOrCatalyst: false,
            isSimulator: false,
            hardware: "iPhone18,2",
            installationId: "B0E9C4B3-D815-4FA7-9FF8-C8CB3A17C7FD",
            liveInstallId: "CLONED-LIVE-ID",
            processId: "PROC-17",
            deviceFingerprint: "fp17000000000001"
        )
        let simRemote = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-B0E9C4B3D8154FA79FF8C8CB3A17C7FD",
            liveInstallId: "CLONED-LIVE-ID",
            installationId: "B0E9C4B3-D815-4FA7-9FF8-C8CB3A17C7FD",
            processId: "PROC-17",
            deviceFingerprint: "fp17000000000001",
            hardware: "iPhone18,2",
            isSimulator: true
        )
        XCTAssertFalse(RipulLiveViewIdentity.matchesThisDevice(local: phoneLocal, remote: simRemote))
    }

    func testMatchesThisDeviceRejectsClonedBackupIdsAcrossDevices() {
        let localDuo = RipulLiveViewIdentity.LocalDeviceIdentity(
            isMacOrCatalyst: false,
            isSimulator: false,
            hardware: "iPhone19,4",
            installationId: "C6039635-339B-42EB-A380-98AA2CCE21A3",
            liveInstallId: "CLONED-LIVE-ID",
            processId: "PROC-DUO",
            deviceFingerprint: "fpduo00000000002"
        )

        // Different hardware model (iPhone 17 Pro Max vs Duo) must never match even with cloned liveInstallId.
        let remote17ByModel = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-B0E9C4B3D8154FA79FF8C8CB3A17C7FD",
            liveInstallId: "CLONED-LIVE-ID",
            hardware: "iPhone18,2",
            isSimulator: false
        )
        XCTAssertFalse(RipulLiveViewIdentity.matchesThisDevice(local: localDuo, remote: remote17ByModel))

        // Same model + cloned liveInstallId, but different relay clientId install segment -> false.
        let sameModelLocal = RipulLiveViewIdentity.LocalDeviceIdentity(
            isMacOrCatalyst: false,
            isSimulator: false,
            hardware: "iPhone18,2",
            installationId: "AAAAAAAA-0000-0000-0000-000000000001",
            liveInstallId: "CLONED-LIVE-ID",
            processId: "PROC-A"
        )
        let sameModelDifferentRelay = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-BBBBBBBB000000000000000000000002",
            liveInstallId: "CLONED-LIVE-ID",
            hardware: "iPhone18,2",
            isSimulator: false
        )
        XCTAssertFalse(RipulLiveViewIdentity.matchesThisDevice(local: sameModelLocal, remote: sameModelDifferentRelay))

        // Same model + even cloned installationId + liveInstallId, but different vendor fingerprint -> false.
        let sameModelFpA = RipulLiveViewIdentity.LocalDeviceIdentity(
            isMacOrCatalyst: false,
            isSimulator: false,
            hardware: "iPhone18,2",
            installationId: "AAAAAAAA-0000-0000-0000-000000000001",
            liveInstallId: "CLONED-LIVE-ID",
            processId: "PROC-A",
            deviceFingerprint: "1111111111111111"
        )
        let sameModelFpB = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-AAAAAAAA000000000000000000000001",
            liveInstallId: "CLONED-LIVE-ID",
            installationId: "AAAAAAAA-0000-0000-0000-000000000001",
            processId: "PROC-B",
            deviceFingerprint: "2222222222222222",
            hardware: "iPhone18,2",
            isSimulator: false
        )
        XCTAssertFalse(RipulLiveViewIdentity.matchesThisDevice(local: sameModelFpA, remote: sameModelFpB))
    }

    func testMatchesThisDeviceAcceptsSameProcessOrSameVendorFingerprint() {
        let local = RipulLiveViewIdentity.LocalDeviceIdentity(
            isMacOrCatalyst: false,
            isSimulator: false,
            hardware: "iPhone18,2",
            installationId: "B0E9C4B3-D815-4FA7-9FF8-C8CB3A17C7FD",
            liveInstallId: "LIVE-17",
            processId: "PROC-17",
            deviceFingerprint: "abcdef0123456789"
        )

        let sameProcess = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-B0E9C4B3D8154FA79FF8C8CB3A17C7FD",
            liveInstallId: "LIVE-17",
            installationId: "B0E9C4B3-D815-4FA7-9FF8-C8CB3A17C7FD",
            processId: "PROC-17",
            hardware: "iPhone18,2",
            isSimulator: false
        )
        XCTAssertTrue(RipulLiveViewIdentity.matchesThisDevice(local: local, remote: sameProcess))

        // Different app on the same physical phone (e.g. Ripul Alice) shares the same deviceFingerprint.
        let siblingAppSamePhone = RipulLiveViewIdentity.RemoteDeviceIdentity(
            clientId: "controller-user-57A2D57830BF4798818635B85F8D7F32",
            liveInstallId: "LIVE-ALICE",
            installationId: "57A2D578-30BF-4798-8186-35B85F8D7F32",
            processId: "PROC-ALICE",
            deviceFingerprint: "ABCDEF0123456789",
            hardware: "iPhone18,2",
            isSimulator: false
        )
        XCTAssertTrue(RipulLiveViewIdentity.matchesThisDevice(local: local, remote: siblingAppSamePhone))
    }

    @MainActor
    func testCurrentLocalIdentityCachesAndInvalidatesOnReset() {
        let first = RipulLiveViewIdentity.currentLocalIdentity()
        let second = RipulLiveViewIdentity.currentLocalIdentity()
        XCTAssertEqual(first.liveInstallId, second.liveInstallId)
        XCTAssertEqual(first.installationId, second.installationId)
        XCTAssertEqual(first.hardware, second.hardware)
        XCTAssertEqual(first.deviceFingerprint, second.deviceFingerprint)

        let freshInstallId = RipulLiveViewIdentity.reset()
        let afterReset = RipulLiveViewIdentity.currentLocalIdentity()
        XCTAssertEqual(afterReset.liveInstallId, freshInstallId)
        XCTAssertNotEqual(afterReset.liveInstallId, first.liveInstallId)
    }
}
