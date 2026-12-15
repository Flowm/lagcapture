import XCTest

@MainActor
final class ReviewTests: LagCaptureTestCase {
    private func timeline(_ app: XCUIApplication) -> XCUIElement {
        let chart = app.descendants(matching: .any)["Signal timeline"]
        XCTAssertTrue(chart.waitForExistence(timeout: movieTimeout))
        return chart
    }

    private func position(_ chart: XCUIElement) -> Int {
        let value = chart.value as? String ?? ""
        let frame = value.split(separator: " ").dropFirst().first ?? ""
        return Int(frame.replacingOccurrences(of: ",", with: "")) ?? -1
    }

    private func drag(_ chart: XCUIElement, by distance: CGFloat, height: CGFloat = 0.5) {
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5 + distance / 2, dy: height))
        let end = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5 - distance / 2, dy: height))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    private func advanceOneFrame(_ chart: XCUIElement) {
        let before = position(chart)
        for _ in 0..<4 { chart.pinch(withScale: 5, velocity: 6) }
        XCTAssertEqual(position(chart), before)
        drag(chart, by: 1.0 / 6)
        XCTAssertEqual(position(chart), before + 1)
    }

    func testFrameCorrectionAndReprocess() {
        let app = launch()
        analyzeFixture(app, mechanical: true)
        app.buttons["Frame review"].tap()
        let chart = timeline(app)
        let next = app.buttons["Next Press"]
        let previous = app.buttons["Previous Press"]
        XCTAssertFalse(previous.isEnabled)
        next.tap()
        XCTAssertEqual(position(chart), 248)
        next.tap()
        XCTAssertEqual(position(chart), 728)
        XCTAssertFalse(next.isEnabled)
        previous.tap()
        XCTAssertEqual(position(chart), 248)
        app.buttons["Correct events"].tap()
        app.buttons["Exclude Measurement"].tap()
        guard app.buttons["Include Measurement"].waitForExistence(timeout: 5) else {
            return XCTFail(app.debugDescription)
        }
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'UITestCalibration'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        row.tap()
        app.buttons["Detection Settings"].tap()
        app.buttons["Place regions"].tap()
        let box = app.descendants(matching: .any)["Move Response"]
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        let original = box.value as? String
        let center = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 12, dy: 0)))
        XCTAssertNotEqual(box.value as? String, original)
        app.navigationBars["Place regions"].buttons.firstMatch.tap()
        let reprocess = app.buttons["Reprocess"]
        if !reprocess.isHittable { app.swipeUp() }
        reprocess.tap()
        app.alerts.buttons["Cancel"].tap()
        app.buttons["Cancel"].tap()
        app.buttons["Frame review"].tap()
        XCTAssertTrue(app.buttons["Correct events"].waitForExistence(timeout: movieTimeout))
        app.buttons["Correct events"].tap()
        XCTAssertTrue(app.buttons["Include Measurement"].waitForExistence(timeout: 10))
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.buttons["Exclude Measurement"].waitForExistence(timeout: 5))
        app.buttons["Edit history"].tap()
        app.buttons["Redo"].tap()
        XCTAssertTrue(app.buttons["Include Measurement"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Detection Settings"].tap()
        app.buttons["Place regions"].tap()
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        XCTAssertEqual(box.value as? String, original)
        app.navigationBars["Place regions"].buttons.firstMatch.tap()
        app.buttons["Button · 90%"].tap()
        if !reprocess.isHittable { app.swipeUp() }
        reprocess.tap()
        app.buttons["Replace Analysis"].tap()
        let median = app.staticTexts["Median latency"]
        XCTAssertTrue(median.waitForExistence(timeout: 8))
        XCTAssertTrue(median.wait(for: \.label, toEqual: "0.88 ms", timeout: movieTimeout), median.label)
        app.buttons["Frame review"].tap()
        XCTAssertTrue(app.buttons["Correct events"].waitForExistence(timeout: movieTimeout))
        app.buttons["Correct events"].tap()
        XCTAssertTrue(app.buttons["Exclude Measurement"].waitForExistence(timeout: 10))
    }

    func testGuidedCorrectionAndOriginalVideoShare() {
        let app = launch()
        analyzeFixture(app, mechanical: true)
        app.buttons["Frame review"].tap()
        let edit = app.buttons["Correct events"]
        XCTAssertTrue(edit.waitForExistence(timeout: movieTimeout))
        edit.tap()
        app.buttons["Move Response"].tap()
        let chart = timeline(app)
        XCTAssertEqual(position(chart), 260)
        advanceOneFrame(chart)
        let useFrame = app.buttons["Use frame 261"]
        XCTAssertTrue(useFrame.wait(for: \.isEnabled, toEqual: true, timeout: movieTimeout))
        useFrame.tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        XCTAssertTrue(app.staticTexts["Show frame 261"].exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["Show frame 260"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Export"].tap()
        app.buttons["Share original video"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5) || app.buttons["Copy"].exists)
    }

    func testScrubAndAddPairedEvents() {
        let app = launch()
        analyzeFixture(app, mechanical: true)
        app.buttons["Frame review"].tap()
        let chart = timeline(app)
        XCTAssertFalse(app.buttons["Show progress"].exists)
        XCTAssertFalse(app.buttons["Near frame"].exists)
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()
        XCTAssertEqual(position(chart), 0)
        drag(chart, by: -0.3)
        XCTAssertEqual(position(chart), 0)
        drag(chart, by: 0.4, height: 0.08)
        // UIKit starts reporting pan translation after the initial touch threshold.
        let forward = position(chart)
        XCTAssertTrue((430...490).contains(forward), "Dragged to frame \(forward)")
        drag(chart, by: -0.1, height: 0.94)
        let input = position(chart)
        XCTAssertTrue((70...130).contains(forward - input), "Dragged back to frame \(input)")
        // Frame decoding and saving corrections both disable editing asynchronously.
        XCTAssertTrue(app.buttons["Add Input"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["Add Input"].tap()
        advanceOneFrame(chart)
        XCTAssertTrue(app.buttons["Add Response"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["Add Response"].tap()
        XCTAssertTrue(app.buttons["Correct events"].wait(for: \.isEnabled, toEqual: true, timeout: 8))
        app.buttons["Correct events"].tap()
        XCTAssertTrue(app.staticTexts["Show frame \(input)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Show frame \(input + 1)"].exists)
        XCTAssertTrue(app.staticTexts["4.17 ms"].exists)
    }

    func testAddingDuringPlaybackPausesOnSavedFrame() {
        let app = launch()
        analyzeFixture(app, mechanical: true)
        app.buttons["Frame review"].tap()
        let chart = timeline(app)
        for _ in 0..<3 { app.buttons["Slower"].tap() }
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 3))
        app.buttons["Add Input"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 3))
        let saved = position(chart)
        XCTAssertGreaterThan(saved, 0)
        app.buttons["Correct events"].tap()
        XCTAssertTrue(app.staticTexts["Show frame \(saved)"].waitForExistence(timeout: 3))
        XCTAssertEqual(position(chart), saved)
    }

    func testPlaybackStopsAtLastFrame() {
        let app = launch()
        analyzeFixture(app, mechanical: true)
        app.buttons["Frame review"].tap()
        let chart = timeline(app)
        let play = app.buttons["Play"]
        let faster = app.buttons["Faster"]
        XCTAssertEqual(play.value as? String, "1×")
        app.buttons["Slower"].tap()
        XCTAssertEqual(play.value as? String, "0.5×")
        play.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 3))
        faster.tap()
        faster.tap()
        faster.tap()
        XCTAssertFalse(faster.isEnabled)
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        XCTAssertEqual(play.value as? String, "2×")
        XCTAssertEqual(position(chart), 1199)
        drag(chart, by: 0.3)
        XCTAssertEqual(position(chart), 1199)
        app.buttons["Previous Press"].tap()
        XCTAssertEqual(position(chart), 728)
        let slower = app.buttons["Slower"]
        for _ in 0..<5 { slower.tap() }
        XCTAssertFalse(slower.isEnabled)
        play.tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 3))
        drag(chart, by: -0.3)
        XCTAssertTrue(play.waitForExistence(timeout: 3))
        XCTAssertLessThan(position(chart), 728)
    }

    func testReprocessRequiresValidHoldLimits() {
        let app = launch()
        app.openDemo("Standard")
        app.analyzeDemo()
        app.buttons["Detection Settings"].tap()
        let maximum = app.textFields["Maximum Hold"]
        if !maximum.isHittable { app.swipeUp() }
        XCTAssertEqual(maximum.value as? String, "2")
        // The text is right aligned. A center tap can put the caret before the digit.
        maximum.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        maximum.typeText(XCUIKeyboardKey.delete.rawValue)
        app.swipeUp()
        let reprocess = app.buttons["Reprocess"]
        XCTAssertTrue(reprocess.waitForExistence(timeout: 5))
        XCTAssertFalse(reprocess.isEnabled)
        maximum.typeText("0")
        XCTAssertEqual(maximum.value as? String, "0")
        XCTAssertFalse(reprocess.isEnabled)
        maximum.typeText(".5")
        XCTAssertEqual(maximum.value as? String, "0.5")
        XCTAssertTrue(reprocess.isEnabled)
    }

    func testDemoAndDirectReview() {
        let app = launch()
        app.openDemo("Game Mode")
        XCTAssertTrue(app.buttons["Run details"].isHittable)
        chooseKey(app, verifyOnly: true)
        app.analyzeDemo()
        XCTAssertTrue(app.staticTexts["Demo · Game Mode"].exists)
        XCTAssertTrue(app.staticTexts["Median latency"].label.hasPrefix("29."))
        let press = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Press 2'")).firstMatch
        for _ in 0..<4 where !press.isHittable { app.swipeUp() }
        press.tap()
        app.buttons["Review this press"].tap()
        let chart = timeline(app)
        XCTAssertEqual(position(chart), 366)
        app.buttons["Previous Press"].tap()
        XCTAssertEqual(position(chart), 126)
        app.buttons["Next Press"].tap()
        XCTAssertEqual(position(chart), 366)
    }
}
