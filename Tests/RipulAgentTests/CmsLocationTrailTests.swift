import XCTest
#if os(iOS)
import CoreLocation
#endif
@testable import RipulAgentCore
@testable import RipulCmsUI

final class CmsLocationTrailTests: XCTestCase {

    func testSpecParsesLocationTrailFromMutationAfter() throws {
        let mut = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
        {
          "slug": "wac_in",
          "name": "Clock in",
          "action": {
            "enabled": true,
            "after": {
              "locationTrail": {
                "query": "running_shift",
                "key": "id",
                "stateColumn": "state",
                "activeStates": ["Started", "Break"],
                "endedStates": ["Ended"],
                "hostQuery": "host:shift_trail",
                "setting": "location_tracking",
                "stationaryPauseSeconds": 90,
                "inferredCadenceSeconds": 600
              }
            }
          }
        }
        """.utf8))
        let specs = CmsLocationTrailSpec.all(["wac_in": mut])
        XCTAssertEqual(specs.count, 1)
        let spec = try XCTUnwrap(specs.first)
        XCTAssertEqual(spec.query, "running_shift")
        XCTAssertEqual(spec.hostQuery, "host:shift_trail")
        XCTAssertEqual(spec.activeStates, ["Started", "Break"])
        XCTAssertEqual(spec.endedStates, ["Ended"])
        XCTAssertEqual(spec.stationaryPauseSeconds, 90)
        XCTAssertEqual(spec.inferredCadenceSeconds, 600)
    }

    /// The question about location waits for the countdown that starts the record to go: a second after it.
    func testTheLocationQuestionWaitsForTheCountdown() throws {
        func spec(_ countdown: String) throws -> CmsLocationTrailSpec {
            let def = try JSONDecoder().decode(CmsMutationDef.self, from: Data("""
            { "slug": "start", "name": "Start", "action": { "enabled": true, "after": { \(countdown)
              "locationTrail": { "query": "running", "key": "id", "hostQuery": "host:trail" } } } }
            """.utf8))
            return try XCTUnwrap(CmsLocationTrailSpec.all(["start": def]).first)
        }
        XCTAssertEqual(try spec("").askAfter, 0)
        XCTAssertEqual(try spec("\"countdown\": 3,").askAfter, 4)
        XCTAssertEqual(try spec("\"countdown\": 60,").askAfter, 11, "a countdown is never longer than 10 seconds")
    }

    #if os(iOS)
    @MainActor
    func testAlwaysIsAskedOnlyOfSomeoneWhoSaidYesAndIsBeingRecorded() {
        func asks(_ status: CLAuthorizationStatus, recording: Bool = true, backgroundMode: Bool = true) -> Bool {
            CmsLocationTrailService.asksForAlways(status, recording: recording, backgroundMode: backgroundMode)
        }
        XCTAssertTrue(asks(.authorizedWhenInUse))
        XCTAssertFalse(asks(.authorizedWhenInUse, recording: false), "nothing is running")
        XCTAssertFalse(asks(.authorizedWhenInUse, backgroundMode: false), "the app can't use it")
        for status in [CLAuthorizationStatus.notDetermined, .denied, .restricted, .authorizedAlways] { XCTAssertFalse(asks(status)) }
    }
    #endif

    func testMotionGatedPauseBackfillsInferredPointsAndUnconditionallySeals() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        var recorder = CmsLocationTrailRecorder(
            recordKey: "shift-42",
            stationaryPauseSeconds: 90,
            inferredCadenceSeconds: 600,
            maxAccuracyMeters: 150
        )

        // Reject inaccurate fix (>150m), accept valid arrival fix.
        XCTAssertFalse(recorder.recordFix(lat: 51.5074, lng: -0.1278, accuracy: 250, at: t0))
        XCTAssertTrue(recorder.recordFix(lat: 51.5074, lng: -0.1278, accuracy: 12, at: t0))
        // Deduplicate tiny jitter (<5m within 10s).
        XCTAssertFalse(recorder.recordFix(lat: 51.507401, lng: -0.127801, accuracy: 10, at: t0.addingTimeInterval(4)))

        // Stationary for 30s does not pause yet; stationary at 95s pauses GPS.
        XCTAssertEqual(recorder.handleMotion(stationary: true, at: t0.addingTimeInterval(10)), .none)
        XCTAssertEqual(recorder.handleMotion(stationary: true, at: t0.addingTimeInterval(40)), .none)
        XCTAssertEqual(recorder.handleMotion(stationary: true, at: t0.addingTimeInterval(105)), .pauseGPS)
        XCTAssertNotNil(recorder.pausedSince)

        // Moving 25 minutes later resumes GPS and backfills 10-minute inferred points.
        let tResume = t0.addingTimeInterval(105 + 25 * 60)
        XCTAssertEqual(recorder.handleMotion(stationary: false, at: tResume), .resumeGPS)
        XCTAssertNil(recorder.pausedSince)
        XCTAssertGreaterThanOrEqual(recorder.points.filter(\.inferred).count, 2)

        // Record another measured point and seal 5 minutes later.
        XCTAssertTrue(recorder.recordFix(lat: 51.5084, lng: -0.1278, accuracy: 15, at: tResume.addingTimeInterval(5)))
        let tEnd = tResume.addingTimeInterval(305)
        let sealed = recorder.sealAndStop(at: tEnd)
        XCTAssertTrue(recorder.sealed)
        XCTAssertEqual(sealed.last?.timestamp, tEnd)
        XCTAssertEqual(sealed.last?.inferred, true)

        let summary = CmsLocationTrailSummary.compute(sealed)
        XCTAssertEqual(summary.formattedDuration, "32m")
        XCTAssertGreaterThan(summary.distanceMeters, 100)
        XCTAssertEqual(summary.measuredCount, 2)
        XCTAssertGreaterThanOrEqual(summary.inferredCount, 3)
    }

    func testShortStationaryShiftStillSealsToTwoPointsWithAccurateDuration() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        var recorder = CmsLocationTrailRecorder(recordKey: "short-shift")
        XCTAssertTrue(recorder.recordFix(lat: 53.4808, lng: -2.2426, accuracy: 8, at: t0))

        // Stop 45 seconds later without ever hitting the 90s stationary pause.
        let sealed = recorder.sealAndStop(at: t0.addingTimeInterval(45))
        XCTAssertEqual(sealed.count, 2)
        let summary = CmsLocationTrailSummary.compute(sealed)
        XCTAssertEqual(summary.durationSeconds, 45, accuracy: 0.1)
        XCTAssertEqual(summary.formattedDuration, "1m")
    }

    func testStorePersistsAndReloadsTrailPoints() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let points = [
            CmsLocationTrailPoint(lat: 51.5, lng: -0.12, timestamp: t0, accuracy: 10, inferred: false),
            CmsLocationTrailPoint(lat: 51.501, lng: -0.121, timestamp: t0.addingTimeInterval(600), accuracy: 10, inferred: true),
        ]
        await CmsLocationTrailStore.saveAndWait(points, siteId: "cms_test", recordKey: "99", baseDirectory: tempDir)
        let loaded = await CmsLocationTrailStore.load(siteId: "cms_test", recordKey: "99", baseDirectory: tempDir)
        XCTAssertEqual(loaded, points)
    }

    func testRoundingWindowAndLocationTrackingSettingsPersist() throws {
        let suiteName = "io.ripul.tests.trail.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(CmsMutationAfter.roundingSetting("rounding", defaults: defaults).on, true)
        XCTAssertEqual(CmsMutationAfter.roundingSetting("rounding", defaults: defaults).windowMinutes, 5)
        CmsMutationAfter.setRounding("rounding", on: false, defaults: defaults)
        CmsMutationAfter.setRoundingWindow("rounding", minutes: 10, defaults: defaults)
        XCTAssertEqual(CmsMutationAfter.roundingSetting("rounding", defaults: defaults).on, false)
        XCTAssertEqual(CmsMutationAfter.roundingSetting("rounding", defaults: defaults).windowMinutes, 10)

        XCTAssertTrue(CmsMutationAfter.locationTrackingSetting("location_tracking", defaults: defaults))
        CmsMutationAfter.setLocationTracking("location_tracking", on: false, defaults: defaults)
        XCTAssertFalse(CmsMutationAfter.locationTrackingSetting("location_tracking", defaults: defaults))
    }
}
