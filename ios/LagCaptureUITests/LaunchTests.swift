import XCTest

@MainActor
final class LaunchTests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-LAGCAPTURE_UI_TEST_ID", UUID().uuidString,
        ]
        app.launch()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 10))
        return app
    }

    func testDiagnosticsLaunchWithoutPermissions() {
        let app = launch()
        app.buttons["Diagnostics"].tap()
        XCTAssertTrue(app.navigationBars["Diagnostics"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Start recording"].exists)
        XCTAssertTrue(app.buttons["Choose video"].exists)
        XCTAssertTrue(app.buttons["Open file"].exists)
        #if targetEnvironment(simulator)
            app.buttons["Start recording"].tap()
            let alert = app.alerts["Check incomplete"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            alert.buttons["OK"].tap()
            XCTAssertTrue(app.buttons["Choose video"].isEnabled)
        #endif
    }

    func testLiveCaptureReplaysAndRestoresSettings() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let lock = app.buttons["Lock"]
        guard lock.waitForExistence(timeout: 8) else { return XCTFail(app.debugDescription) }
        let rhythm = app.switches["Rhythm guide"].firstMatch
        XCTAssertEqual(rhythm.value as? String, "0")
        rhythm.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(rhythm.value as? String, "1")
        app.buttons["Mute"].tap()
        XCTAssertTrue(app.buttons["Unmute"].exists)
        app.buttons["Key · 50%"].tap()
        lock.tap()
        let start = app.buttons["Start recording"]
        guard start.waitForExistence(timeout: 5) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'")).firstMatch.waitForExistence(
                timeout: 5))
        app.buttons["Unmute"].tap()
        start.tap()
        let outcome = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Press 1'")).firstMatch
        guard outcome.waitForExistence(timeout: 7) else { return XCTFail(app.debugDescription) }
        app.buttons["Stop recording"].tap()
        guard app.navigationBars["Review"].waitForExistence(timeout: 12) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(app.staticTexts["Median latency"].label, "50.00 ms")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Camera drops"].exists)
        app.launch()
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Key · 50%"].isSelected)
        XCTAssertEqual(rhythm.value as? String, "0")
    }

    private func importMovie(_ app: XCUIApplication) {
        app.buttons["Import Video"].tap()
        app.buttons["Calibration fixture"].tap()
        XCTAssertTrue(app.navigationBars["Place regions"].waitForExistence(timeout: 8))
    }

    func testCancelledImportIsAbsentAfterRelaunch() {
        let app = launch()
        importMovie(app)
        let handle = app.descendants(matching: .any)["Resize Input"]
        let box = app.descendants(matching: .any)["Move Input"]
        let width = box.frame.width
        let corner = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        corner.press(forDuration: 0.15, thenDragTo: corner.withOffset(CGVector(dx: -24, dy: 8)))
        XCTAssertLessThan(box.frame.width, width)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 5))
        app.launch()
        XCTAssertTrue(app.staticTexts["No runs yet"].waitForExistence(timeout: 5))
    }

    func testCalibrationReplay() {
        let app = launch()
        importMovie(app)
        app.sliders["Scrub Recording"].adjust(toNormalizedSliderPosition: 0.3)
        let box = app.descendants(matching: .any)["Move Response"]
        let original = box.frame
        let center = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 12, dy: 0)))
        XCTAssertGreaterThan(box.frame.midX, original.midX)
        print("Placed Response", box.value ?? "")
        app.buttons["Key · 50%"].tap()
        app.buttons["Analyze"].tap()
        let review = app.navigationBars["Review"]
        guard review.waitForExistence(timeout: 15) else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(app.staticTexts["Median latency"].label, "50.00 ms")
        app.buttons["Edit"].tap()
        app.textFields["Optional"].tap()
        app.textFields["Optional"].typeText("50")
        app.buttons["Save"].tap()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'UITestCalibration'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(review.waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["Median latency"].label, "50.00 ms")
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Interval coverage"].exists)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Press 1'")).firstMatch.tap()
        let input = app.staticTexts["Input Event time"]
        let response = app.staticTexts["Response Event time"]
        guard input.waitForExistence(timeout: 3), response.exists else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(input.label.replacingOccurrences(of: ",", with: ""), "1033.33 ms")
        XCTAssertEqual(response.label.replacingOccurrences(of: ",", with: ""), "1083.33 ms")
        app.swipeUp()
        app.buttons["Delete Run"].tap()
        app.sheets.buttons["Delete Run"].tap()
        XCTAssertTrue(app.staticTexts["No runs yet"].waitForExistence(timeout: 5))
    }
}
