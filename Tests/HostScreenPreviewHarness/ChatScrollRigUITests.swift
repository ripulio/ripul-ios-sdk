import XCTest

/// Functional verification only. Accessibility polling contaminates timing, so
/// this host labels every result "functional" and the comparison tool rejects it.
final class ChatScrollRigUITests: XCTestCase {
    func testFlickRestoresItsStartAfterWarmupAndFinishesCoastsOnRepeatedRuns() {
        let app = XCUIApplication()
        app.launchArguments = ["--scroll-rig-ui-tests", "--rig-renderer=native",
            "--rig-workload=quiet", "--rig-copies=4", "--rig-gesture=flick", "--rig-strokes=2",
            "-ripul.debug.probesOff", "YES"]
        app.launch()
        let run = app.buttons["ScrollRig.run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        let status = app.staticTexts["ScrollRig.status"]
        for _ in 0..<2 {
            run.tap()
            let preparing = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Preparing'"), object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [preparing], timeout: 5), .completed)
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Done' OR label BEGINSWITH 'Invalid' OR label BEGINSWITH 'Run invalid'"), object: status)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 45), .completed)
            // Each run also rejects an anchor that was moved by a leftover
            // warm-up coast, before recording any of these measured coasts.
            XCTAssertTrue(status.label.hasPrefix("Done"), status.label)
            XCTAssertTrue(status.label.contains("coasts 2/2"), status.label)
        }
    }

    func testProductionRendererScrollsAndReplaysWithoutAnAgentBridge() {
        let app = XCUIApplication()
        app.launchArguments = ["--scroll-rig-ui-tests", "--rig-renderer=native",
            "--rig-workload=replay", "--rig-copies=2", "--rig-strokes=8", "-ripul.debug.probesOff", "YES"]
        app.launch()
        let run = app.buttons["ScrollRig.run"]
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        run.tap()
        let status = app.staticTexts["ScrollRig.status"]
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Done' OR label BEGINSWITH 'Invalid' OR label BEGINSWITH 'Run invalid'"), object: status)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 45), .completed)
        XCTAssertTrue(status.label.hasPrefix("Done"), status.label)
    }
}
