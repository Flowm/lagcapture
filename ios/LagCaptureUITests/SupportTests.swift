import XCTest

@MainActor
final class SupportTests: LagCaptureTestCase {
    func testTutorialAndDemo() {
        let app = launch()
        let start = app.buttons["Start tutorial"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(start.frame.width, start.frame.height)
        XCTAssertGreaterThanOrEqual(start.frame.height, 44)
        start.tap()
        let input = app.descendants(matching: .any)["Move Input"]
        XCTAssertTrue(input.waitForExistence(timeout: 15), app.debugDescription)
        let original = input.value as? String
        let center = input.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 24, dy: 0)))
        XCTAssertNotEqual(input.value as? String, original)
        app.buttons["Reset boxes"].tap()
        XCTAssertEqual(input.value as? String, original)
        app.buttons["Press the key"].tap()
        let flash = app.buttons["Show the flash"]
        XCTAssertTrue(flash.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        flash.tap()
        let open = app.buttons["Open demo"]
        XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["Analyze"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 8))

        start.tap()
        app.segmentedControls.buttons["Screen flash"].tap()
        XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        open.tap()
        XCTAssertTrue(app.buttons["Analyze"].wait(for: \.isEnabled, toEqual: true, timeout: 10))
        app.analyzeDemo()
        XCTAssertTrue(app.staticTexts["Demo · Game Mode"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Support"].tap()
        app.buttons["Tutorial"].tap()
        XCTAssertTrue(app.buttons["Press the key"].waitForExistence(timeout: 10))
        app.buttons["Record your setup"].tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Choose New Live Run'"))
                .firstMatch.waitForExistence(timeout: 5))
    }

    func testSupportWithoutPermissions() {
        let app = launch()
        let runs = app.navigationBars["Runs"]
        XCTAssertFalse(runs.buttons["Diagnostics"].exists)
        XCTAssertFalse(runs.buttons["Privacy"].exists)
        runs.buttons["Support"].tap()
        XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 5))
        let permissions = app.buttons["Camera or Photos access is blocked"]
        permissions.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Open Settings"].waitForExistence(timeout: 5))
        permissions.tap()
        let recovery = app.buttons["A recording was interrupted"]
        recovery.tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Recover recording'"))
                .firstMatch.waitForExistence(timeout: 5))
        recovery.tap()
        let copy = app.buttons["Copy diagnostics"]
        if !copy.isHittable { app.swipeUp() }
        XCTAssertTrue(app.descendants(matching: .any)["Report an issue"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["View project on GitHub"].exists)
        copy.tap()
        XCTAssertTrue(app.buttons["Diagnostics copied"].waitForExistence(timeout: 2))
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
    }

    func testPrivacyWithoutPermissions() {
        let app = launch()
        app.buttons["Support"].tap()
        let privacy = app.buttons["Privacy"]
        if !privacy.isHittable { app.swipeUp() }
        privacy.tap()
        XCTAssertTrue(app.navigationBars["Privacy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Privacy policy"].exists)
    }
}
