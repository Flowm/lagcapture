import XCTest

@MainActor
final class CaptureTests: LagCaptureTestCase {
    // The preview replaces the previous outcome before XCTest necessarily sees it.
    private func liveOutcome(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label MATCHES 'Press [1-9][0-9]* · .+'")).firstMatch
    }

    func testDiagnosticsLaunchWithoutPermissions() {
        let app = launch()
        app.buttons["Support"].tap()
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

    func testLiveFormatChangesAndSingleTapBack() {
        let app = launch(testFormats: true)
        app.buttons["New Live Run"].tap()
        let format = app.buttons["Format"]
        XCTAssertTrue(format.waitForExistence(timeout: 8))
        XCTAssertEqual(format.value as? String, "720p · 240 fps")
        let input = app.descendants(matching: .any)["Move Input"]
        let original = input.value as? String
        for option in ["1080p · 240 fps", "1080p · 120 fps", "720p · 60 fps"] {
            format.tap()
            let choice = app.buttons[option]
            guard choice.waitForExistence(timeout: 4) else { return XCTFail(app.debugDescription) }
            choice.tap()
            let selected = NSPredicate(format: "value == %@", option)
            XCTAssertEqual(
                XCTWaiter.wait(
                    for: [XCTNSPredicateExpectation(predicate: selected, object: format)],
                    timeout: 6), .completed)
            XCTAssertTrue(app.buttons["Start recording"].waitForExistence(timeout: 4))
            if option.hasPrefix("1080p") { XCTAssertNotEqual(input.value as? String, original) }
        }
        let back = app.buttons["Back"]
        XCTAssertGreaterThanOrEqual(back.frame.width, 44)
        back.coordinate(withNormalizedOffset: CGVector(dx: 0.18, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 4))
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(format.waitForExistence(timeout: 8))
        XCTAssertEqual(format.value as? String, "720p · 240 fps")
        XCTAssertEqual(input.value as? String, original)
    }

    func testFailedCameraLockLeavesNoRecording() {
        let app = launch(testFormats: true)
        app.buttons["New Live Run"].tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        start.tap()
        XCTAssertTrue(app.staticTexts["Camera lock failed."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Stop recording"].exists)
        app.launch()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Recover recording"].exists)
    }

    func testFullWidthCameraAndReset() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        let input = app.descendants(matching: .any)["Move Input"]
        let original = input.frame
        let response = app.descendants(matching: .any)["Resize Response"]
        XCTAssertGreaterThan(
            app.descendants(matching: .any)["Move Response"].frame.minY,
            app.buttons["Format"].frame.maxY)
        XCTAssertLessThan(response.frame.maxY, original.minY)
        XCTAssertLessThan(original.maxY, app.buttons["Run details"].frame.minY)
        let placement = input.value as? String
        // The accessibility frame includes the label above the box. Its bottom
        // edge still matches the Input region in the 512 × 288 camera fixture.
        XCTAssertEqual(original.width, app.frame.width * 0.27, accuracy: 1)
        let frameHeight = app.frame.width * 16 / 9
        XCTAssertEqual(original.maxY, app.frame.minY + frameHeight * (0.56 + 0.115 / 2), accuracy: 2)
        app.buttons["Fit between controls"].tap()
        XCTAssertLessThan(input.frame.height, original.height)
        XCTAssertEqual(input.value as? String, placement)
        app.buttons["Expand preview"].tap()
        XCTAssertEqual(input.frame.height, original.height, accuracy: 1)
        XCTAssertEqual(input.frame.midY, original.midY, accuracy: 1)
        XCTAssertEqual(input.value as? String, placement)
        detectCalibration(app)
        chooseKey(app)
        let guide = app.buttons["Rhythm guide"]
        guide.tap()
        XCTAssertFalse(app.buttons["Lock"].exists)
        start.tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Settings"].exists)
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'"))
                .firstMatch.waitForExistence(timeout: 5))
        let reset = app.buttons["Reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Run details"].exists)
        XCTAssertFalse(app.buttons["Setup Check"].exists)
        reset.tap()
        app.alerts.buttons["Cancel"].tap()
        let outcome = liveOutcome(in: app)
        XCTAssertTrue(outcome.waitForExistence(timeout: movieTimeout))
        reset.tap()
        app.alerts.buttons["Discard and restart"].tap()
        XCTAssertTrue(app.staticTexts["Waiting for the first Press"].waitForExistence(timeout: 3))
        XCTAssertEqual(guide.label, "Rhythm guide on")
        XCTAssertTrue(reset.exists)
        XCTAssertFalse(start.exists)
        XCTAssertTrue(outcome.waitForExistence(timeout: movieTimeout))
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
        XCTAssertEqual(app.staticTexts["Median latency"].label, "50.00 ms")
        app.launch()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label CONTAINS '50.00 ms'")).count, 1)
        XCTAssertFalse(app.buttons["Recover recording"].exists)
    }

    func testCustomActuationRange() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        app.buttons["Key · 50%"].tap()
        app.buttons["Custom"].tap()
        let slider = app.sliders["Actuation Point"]
        XCTAssertTrue(slider.waitForExistence(timeout: 5))
        let middle = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let left = slider.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let right = slider.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
        middle.press(forDuration: 0.1, thenDragTo: left)
        XCTAssertEqual(slider.value as? String, "1%")
        left.press(forDuration: 0.1, thenDragTo: right)
        XCTAssertEqual(slider.value as? String, "100%")
        app.buttons["Done"].tap()
        XCTAssertTrue(settings.label.contains("100%"))
    }

    func testLiveCameraLandscape() {
        let app = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["New Live Run"].tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        let input = app.descendants(matching: .any)["Move Input"]
        let response = app.descendants(matching: .any)["Move Response"]
        XCTAssertLessThan(response.frame.maxY, input.frame.minY)
        XCTAssertTrue(input.isHittable && response.isHittable)
        chooseKey(app)
        start.tap()
        let reset = app.buttons["Reset"]
        XCTAssertTrue(reset.wait(for: \.isHittable, toEqual: true, timeout: 3))
        XCTAssertGreaterThan(app.buttons["Stop recording"].frame.width, 72)
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
    }

    func testLiveCaptureReplaysAndRestoresSettings() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let start = app.buttons["Start recording"]
        guard start.waitForExistence(timeout: 8) else { return XCTFail(app.debugDescription) }
        let input = app.descendants(matching: .any)["Move Input"]
        let initial = input.value as? String
        detectCalibration(app)
        XCTAssertNotEqual(input.value as? String, initial)
        let rhythm = app.buttons["Rhythm guide"]
        XCTAssertEqual(rhythm.label, "Rhythm guide off")
        rhythm.tap()
        XCTAssertEqual(rhythm.label, "Rhythm guide on")
        XCTAssertFalse(app.buttons["Mute"].exists)
        chooseKey(app)
        start.tap()
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'")).firstMatch.waitForExistence(
                timeout: 5))
        XCTAssertEqual(rhythm.label, "Rhythm guide on")
        let outcome = liveOutcome(in: app)
        guard outcome.waitForExistence(timeout: movieTimeout) else { return XCTFail(app.debugDescription) }
        app.buttons["Stop recording"].tap()
        guard app.navigationBars["Review"].waitForExistence(timeout: movieTimeout) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(app.staticTexts["Live run"].exists)
        XCTAssertEqual(app.staticTexts["Median latency"].label, "50.00 ms")
        app.swipeUp()
        if !app.staticTexts["Camera drops"].exists { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["Camera drops"].exists)
        app.launch()
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, initial)
        chooseKey(app, verifyOnly: true)
        XCTAssertEqual(rhythm.label, "Rhythm guide off")
    }

    func testInterruptedRecordingCanBeRecoveredOnce() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(app.buttons["Start recording"].waitForExistence(timeout: 8))
        app.buttons["Start recording"].tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 5))

        // The fixture copies a complete movie at start, before Stop finalizes its metadata.
        app.terminate()
        app.launch()
        let recover = app.buttons["Recover recording"]
        XCTAssertTrue(recover.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Recording interrupted. The movie may be incomplete."].exists)
        app.buttons["Discard"].tap()
        let alert = app.alerts["Discard this unfinished recording?"]
        XCTAssertTrue(alert.buttons["Delete recording"].waitForExistence(timeout: 4))
        alert.buttons["Cancel"].tap()
        recover.tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
        XCTAssertTrue(app.staticTexts["Live run"].exists)
        app.launch()
        let saved = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Live run'"))
        XCTAssertTrue(saved.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(saved.count, 1)
        XCTAssertFalse(recover.exists)
    }

    func testLiveRunDetailsKeyboard() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let details = app.buttons["Run details"]
        XCTAssertTrue(details.waitForExistence(timeout: 8))
        chooseKey(app)
        let input = app.descendants(matching: .any)["Move Input"]
        let center = input.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 12, dy: 0)))
        let placement = input.value as? String
        details.tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let sheet = app.navigationBars["Run details"]
        XCTAssertGreaterThan(sheet.frame.minY, app.frame.height * 0.35)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        title.tap()
        let space = app.keyboards.keys["space"]
        XCTAssertTrue(space.wait(for: \.isHittable, toEqual: true, timeout: 5))
        title.typeText("Monitor")
        let description = app.textFields["Description"]
        description.tap()
        description.typeText("Game mode")
        let latency = app.textFields["Optional"]
        app.staticTexts["ms"].tap()
        XCTAssertTrue(app.keyboards.keys["1"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        latency.typeText("25")
        title.tap()
        XCTAssertTrue(space.wait(for: \.isHittable, toEqual: true, timeout: 5))
        title.typeText(" A")
        app.buttons["Save"].tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        chooseKey(app, verifyOnly: true)
        XCTAssertEqual(input.value as? String, placement)
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        details.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(sheet.frame.minY, app.frame.height * 0.35)
        title.tap()
        XCTAssertTrue(space.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertEqual(title.value as? String, "Monitor A")
        XCTAssertEqual(description.value as? String, "Game mode")
        XCTAssertEqual(latency.value as? String, "25")
        title.typeText(" draft")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
        app.activate()
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.value as? String, "Monitor A draft")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        start.tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 5))
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
        XCTAssertTrue(app.staticTexts["Monitor A"].exists)
    }

    func testLivePreviewResumesAfterBackground() {
        let app = XCUIApplication.isolated()
        app.launchArguments += ["-LAGCAPTURE_UI_TEST_SLOW_LOCK", "YES"]
        app.launch()
        app.buttons["New Live Run"].tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        chooseKey(app)
        app.buttons["Rhythm guide"].tap()
        let box = app.descendants(matching: .any)["Move Input"]
        let center = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: 12, dy: 0)))
        let placement = box.value as? String
        func suspend() {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5))
            app.activate()
        }
        suspend()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertEqual(box.value as? String, placement)
        chooseKey(app, verifyOnly: true)
        XCTAssertEqual(app.buttons["Rhythm guide"].label, "Rhythm guide on")
        start.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Preparing camera…"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts["Recording time"].exists)
        XCTAssertFalse(app.buttons["Stop recording"].exists)
        suspend()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertEqual(box.value as? String, placement)
        XCTAssertFalse(app.buttons["Stop recording"].exists)
        start.tap()
        XCTAssertTrue(app.buttons["Stop recording"].waitForExistence(timeout: 10))
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
    }

    func testLiveAutoDetect() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(app.buttons["Auto-detect"].waitForExistence(timeout: 6))
        detectCalibration(app)
        let input = app.descendants(matching: .any)["Move Input"]
        XCTAssertEqual(input.value as? String, "32,120,192,48")
        XCTAssertTrue(app.buttons["Expand preview"].exists)
        app.buttons["Undo"].tap()
        XCTAssertNotEqual(input.value as? String, "32,120,192,48")
        XCTAssertTrue(app.buttons["Start recording"].isEnabled)
    }
}
