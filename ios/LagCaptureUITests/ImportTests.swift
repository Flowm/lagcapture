import XCTest

@MainActor
final class ImportTests: LagCaptureTestCase {
    func testImportMenuOffersPhotosAndFilesWithoutDemo() {
        let app = launch()
        app.buttons["Import Video"].tap()
        XCTAssertTrue(app.buttons["Photos"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Files"].exists)
        XCTAssertFalse(app.buttons["Demo"].exists)
    }

    func testAutoDetectImportAndUndo() {
        let app = launch()
        importMovie(app)
        let input = app.descendants(matching: .any)["Move Input"]
        let original = input.value as? String
        detectCalibration(app)
        XCTAssertEqual(input.value as? String, "32,120,192,48")
        app.buttons["Undo"].tap()
        XCTAssertEqual(input.value as? String, original)
        detectCalibration(app)
        chooseKey(app)
        app.buttons["Analyze"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
        XCTAssertEqual(app.staticTexts["Median latency"].label, "50.00 ms")
    }

    func testImportRunDetailsKeyboard() {
        let app = launch()
        importMovie(app)
        app.buttons["Run details"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.textFields["Title"].typeText("\n")
        let description = app.textFields["Description"]
        description.typeText("Display test")
        XCTAssertEqual(description.value as? String, "Display test")
        app.navigationBars["Run details"].buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Analyze"].waitForExistence(timeout: 5))
    }

    func testInvalidExpectedLatencyCannotBeSaved() {
        let app = launch()
        importMovie(app)
        app.buttons["Run details"].tap()
        let field = app.textFields["Optional"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("12..5")
        let save = app.buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "5")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        app.buttons["Run details"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "12.5")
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
        placeCalibrationRegions(app)
        app.sliders["Scrub Recording"].adjust(toNormalizedSliderPosition: 0.3)
        let box = app.descendants(matching: .any)["Move Response"]
        let original = box.frame
        let center = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 12, dy: 0)))
        XCTAssertGreaterThan(box.frame.midX, original.midX)
        print("Placed Response", box.value ?? "")
        chooseKey(app)
        app.buttons["Analyze"].tap()
        let review = app.navigationBars["Review"]
        guard review.waitForExistence(timeout: movieTimeout) else { return XCTFail(app.debugDescription) }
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
        let press = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Press 1'")).firstMatch
        for _ in 0..<4 where !press.isHittable { app.swipeUp() }
        press.tap()
        let input = app.staticTexts["Input Event time"]
        let response = app.staticTexts["Response Event time"]
        if !response.exists { app.swipeUp() }
        guard input.waitForExistence(timeout: 3), response.exists else { return XCTFail(app.debugDescription) }
        XCTAssertEqual(input.label.replacingOccurrences(of: ",", with: ""), "1031.25 ms")
        XCTAssertEqual(response.label.replacingOccurrences(of: ",", with: ""), "1081.25 ms")
        for _ in 0..<4 where !app.buttons["Delete Run"].isHittable { app.swipeUp() }
        app.buttons["Delete Run"].tap()
        app.sheets.buttons["Delete Run"].tap()
        XCTAssertTrue(app.staticTexts["No runs yet"].waitForExistence(timeout: 5))
    }
}
