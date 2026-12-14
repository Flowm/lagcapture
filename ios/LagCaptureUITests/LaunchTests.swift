import XCTest

@MainActor
final class LaunchTests: XCTestCase {
    // Reading the whole HEVC fixture can take longer on a shared simulator host.
    private let movieTimeout: TimeInterval = 45

    private func launch(testFormats: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-LAGCAPTURE_UI_TEST_ID", UUID().uuidString,
        ]
        if testFormats { app.launchArguments += ["-LAGCAPTURE_UI_TEST_FORMATS", "YES"] }
        app.launch()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 10))
        return app
    }

    func testTutorialAndDemo() {
        let app = launch()
        let start = app.buttons["Start tutorial"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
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
        let open = app.buttons["Open Game Mode demo"]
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
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Choose New Live Run'"))
            .firstMatch.waitForExistence(timeout: 5))
    }

    func testSupportWithoutPermissions() {
        let app = launch()
        app.buttons["Support"].tap()
        XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 5))
        let permissions = app.buttons["Camera or Photos access is blocked"]
        permissions.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Open Settings"].waitForExistence(timeout: 5))
        permissions.tap()
        let recovery = app.buttons["A recording was interrupted"]
        recovery.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Recover recording'"))
            .firstMatch.waitForExistence(timeout: 5))
        recovery.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'LagCapture ' AND label CONTAINS 'iOS '"))
            .firstMatch.waitForExistence(timeout: 5))
        app.buttons["Share support details"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 5) || app.buttons["Copy"].exists)
    }

    func testPrivacyWithoutPermissions() {
        let app = launch()
        app.buttons["Privacy"].tap()
        XCTAssertTrue(app.navigationBars["Privacy"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["Privacy policy"].exists)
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

    private func chooseKey(_ app: XCUIApplication, verifyOnly: Bool = false) {
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 4))
        let key = app.buttons["Key · 50%"]
        XCTAssertTrue(key.waitForExistence(timeout: 4))
        if verifyOnly { XCTAssertTrue(key.isSelected) } else { key.tap() }
        app.buttons["Done"].tap()
        XCTAssertTrue(settings.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(settings.label.contains("50%"))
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
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: format)],
                timeout: 6), .completed)
            XCTAssertTrue(app.buttons["Lock"].waitForExistence(timeout: 4))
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

    private func detectCalibration(_ app: XCUIApplication) {
        app.buttons["Auto-detect"].tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: movieTimeout))
    }

    func testFullScreenCameraAndReset() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let lock = app.buttons["Lock"]
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
        let input = app.descendants(matching: .any)["Move Input"]
        let original = input.frame
        let response = app.descendants(matching: .any)["Resize Response"]
        XCTAssertGreaterThan(app.descendants(matching: .any)["Move Response"].frame.minY,
            app.buttons["Format"].frame.maxY)
        XCTAssertLessThan(response.frame.maxY, original.minY)
        XCTAssertLessThan(original.maxY, app.buttons["Run details"].frame.minY)
        let placement = input.value as? String
        XCTAssertTrue(app.buttons["Fill screen"].exists)
        app.buttons["Fill screen"].tap()
        XCTAssertGreaterThan(input.frame.height, original.height)
        XCTAssertEqual(input.value as? String, placement)
        app.buttons["Fit whole frame"].tap()
        XCTAssertEqual(input.frame.height, original.height, accuracy: 1)
        XCTAssertEqual(input.value as? String, placement)
        detectCalibration(app)
        chooseKey(app)
        let guide = app.buttons["Rhythm guide"]
        guide.tap()
        lock.tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Settings"].exists)
        app.buttons["Setup Check"].tap()
        XCTAssertFalse(app.buttons["Key · 50%"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'"))
            .firstMatch.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        start.tap()
        let reset = app.buttons["Reset"]
        XCTAssertTrue(reset.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Run details"].exists)
        XCTAssertFalse(app.buttons["Setup Check"].exists)
        reset.tap()
        app.alerts.buttons["Cancel"].tap()
        let outcome = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Press 1'")).firstMatch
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

    func testLiveCameraLandscape() {
        let app = launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["New Live Run"].tap()
        let lock = app.buttons["Lock"]
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
        let input = app.descendants(matching: .any)["Move Input"]
        let response = app.descendants(matching: .any)["Move Response"]
        XCTAssertLessThan(response.frame.maxY, input.frame.minY)
        XCTAssertTrue(input.isHittable && response.isHittable)
        chooseKey(app)
        lock.tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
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
        let lock = app.buttons["Lock"]
        guard lock.waitForExistence(timeout: 8) else { return XCTFail(app.debugDescription) }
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
        lock.tap()
        let start = app.buttons["Start recording"]
        guard start.waitForExistence(timeout: 5) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'")).firstMatch.waitForExistence(
                timeout: 5))
        XCTAssertEqual(rhythm.label, "Rhythm guide on")
        start.tap()
        let outcome = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Press 1'")).firstMatch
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
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
        XCTAssertEqual(input.value as? String, initial)
        chooseKey(app, verifyOnly: true)
        XCTAssertEqual(rhythm.label, "Rhythm guide off")
    }

    func testInterruptedRecordingCanBeRecoveredOnce() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(app.buttons["Lock"].waitForExistence(timeout: 8))
        app.buttons["Lock"].tap()
        XCTAssertTrue(app.buttons["Start recording"].waitForExistence(timeout: 6))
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
        app.buttons["Lock"].tap()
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
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'")).firstMatch.waitForExistence(
                timeout: 6))
        start.tap()
        app.buttons["Stop recording"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
        XCTAssertTrue(app.staticTexts["Monitor A"].exists)
    }

    func testLivePreviewResumesAfterBackground() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        let lock = app.buttons["Lock"]
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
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
        XCTAssertTrue(lock.waitForExistence(timeout: 8))
        XCTAssertEqual(box.value as? String, placement)
        chooseKey(app, verifyOnly: true)
        XCTAssertEqual(app.buttons["Rhythm guide"].label, "Rhythm guide on")
        lock.tap()
        let start = app.buttons["Start recording"]
        XCTAssertTrue(start.waitForExistence(timeout: 6))
        suspend()
        XCTAssertTrue(start.waitForExistence(timeout: 8))
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'low contrast'")).firstMatch.waitForExistence(
                timeout: 6))
        XCTAssertFalse(app.buttons["Stop recording"].exists)
    }

    private func importMovie(_ app: XCUIApplication) {
        app.buttons["Import Video"].tap()
        app.buttons["Calibration fixture"].tap()
        XCTAssertTrue(app.navigationBars["Place regions"].waitForExistence(timeout: 8))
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

    func testLiveAutoDetect() {
        let app = launch()
        app.buttons["New Live Run"].tap()
        XCTAssertTrue(app.buttons["Auto-detect"].waitForExistence(timeout: 6))
        detectCalibration(app)
        let input = app.descendants(matching: .any)["Move Input"]
        XCTAssertEqual(input.value as? String, "32,120,192,48")
        XCTAssertTrue(app.buttons["Fill screen"].exists)
        app.buttons["Undo"].tap()
        XCTAssertNotEqual(input.value as? String, "32,120,192,48")
        XCTAssertTrue(app.buttons["Lock"].isEnabled)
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

    // The test display has its two targets side by side, unlike the default phone setup.
    private func placeCalibrationRegions(_ app: XCUIApplication) {
        let input = app.descendants(matching: .any)["Move Input"]
        let response = app.descendants(matching: .any)["Move Response"]
        XCTAssertGreaterThan(input.frame.minY, response.frame.maxY)
        let dx = input.frame.width * 2 / 3
        let dy = (input.frame.midY - response.frame.midY) / 2
        for (box, sign) in [(input, CGFloat(-1)), (response, CGFloat(1))] {
            let center = box.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.press(forDuration: 0.15, thenDragTo: center.withOffset(CGVector(dx: sign * dx, dy: sign * dy)))
        }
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

    private func analyzeFixture(_ app: XCUIApplication, mechanical: Bool) {
        importMovie(app)
        placeCalibrationRegions(app)
        if mechanical { chooseKey(app) }
        app.buttons["Analyze"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
    }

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

    private func selectableRuns(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'Run row '"))
    }

    func testDeleteMultipleRuns() {
        let app = launch()
        for _ in 0..<7 {
            importMovie(app)
            XCTAssertTrue(app.buttons["Analyze"].waitForExistence(timeout: 8))
            app.buttons["Analyze"].tap()
            XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
            app.navigationBars.buttons.firstMatch.tap()
        }
        let select = app.buttons["Select"]
        select.tap()
        let compare = app.buttons["Compare"]
        let delete = app.buttons["Delete"]
        XCTAssertFalse(compare.isEnabled)
        XCTAssertFalse(delete.isEnabled)
        app.buttons["Select All"].tap()
        XCTAssertTrue(app.navigationBars["7 Selected"].exists)
        XCTAssertFalse(compare.isEnabled)
        XCTAssertTrue(delete.isEnabled)
        let rows = selectableRuns(app)
        XCTAssertFalse(rows.element(boundBy: 0).label.contains("Comparison baseline"))
        app.buttons["Deselect All"].tap()
        XCTAssertFalse(delete.isEnabled)
        let first = rows.element(boundBy: 0)
        let second = rows.element(boundBy: 1)
        first.tap()
        XCTAssertTrue(delete.isEnabled)
        XCTAssertFalse(compare.isEnabled)
        let firstHeight = first.frame.height
        let secondTop = second.frame.minY
        second.tap()
        XCTAssertTrue(compare.isEnabled)
        XCTAssertTrue(first.label.contains("Comparison baseline"))
        XCTAssertFalse(second.label.contains("Comparison baseline"))
        XCTAssertEqual(first.frame.height, firstHeight, accuracy: 1)
        XCTAssertEqual(second.frame.minY, secondTop, accuracy: 1)
        rows.element(boundBy: 2).tap()
        first.tap()
        XCTAssertTrue(second.label.contains("Comparison baseline"))
        XCTAssertFalse(first.label.contains("Comparison baseline"))
        XCTAssertEqual(second.frame.minY, secondTop, accuracy: 1)
        delete.tap()
        let confirm = app.alerts.buttons["Delete 2 Runs"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.navigationBars["2 Selected"].exists)
        delete.tap()
        confirm.tap()
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        app.launch()
        XCTAssertTrue(select.waitForExistence(timeout: 6))
        select.tap()
        app.buttons["Select All"].tap()
        XCTAssertTrue(app.navigationBars["5 Selected"].exists)
        app.navigationBars.buttons["Cancel"].tap()
        select.tap()
        XCTAssertFalse(delete.isEnabled)
        app.buttons["Select All"].tap()
        delete.tap()
        app.alerts.buttons["Delete 5 Runs"].tap()
        XCTAssertTrue(app.staticTexts["No runs yet"].waitForExistence(timeout: 6))
        XCTAssertFalse(select.exists)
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

    func testCompareAndShareInSelectionOrder() {
        let app = launch()
        app.openDemo("Standard")
        app.analyzeDemo()
        app.buttons["Edit"].tap()
        let title = app.textFields["Title"]
        title.tap()
        title.typeText(" First")
        app.buttons["Save"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        analyzeFixture(app, mechanical: false)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Select"].tap()
        let rows = selectableRuns(app)
        guard rows.count == 2 else { return XCTFail(app.debugDescription) }
        rows.element(boundBy: 1).tap()
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Comparison baseline"))
        XCTAssertFalse(rows.element(boundBy: 0).label.contains("Comparison baseline"))
        app.buttons["Compare"].tap()
        let first = app.descendants(matching: .any)["Comparison run 1"]
        guard first.waitForExistence(timeout: 5) else { return XCTFail(app.debugDescription) }
        XCTAssertTrue(first.label.contains("First"))
        XCTAssertTrue(first.label.contains("Simulated recording"))
        XCTAssertFalse(app.descendants(matching: .any)["Comparison run 2"].label.contains("Simulated recording"))
        app.buttons["Export"].tap()
        XCTAssertTrue(app.buttons["Share original videos"].waitForExistence(timeout: 4))
        app.buttons["Export CSV"].tap()
        XCTAssertTrue(
            app.otherElements["ActivityListView"].waitForExistence(timeout: 5) || app.buttons["Copy"].exists,
            app.debugDescription)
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
