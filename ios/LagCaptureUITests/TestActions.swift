import XCTest

@MainActor
extension XCUIApplication {
    static func isolated() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-LAGCAPTURE_UI_TEST_ID", UUID().uuidString,
        ]
        return app
    }
}

@MainActor
class LagCaptureTestCase: XCTestCase {
    // Reading the whole HEVC fixture can take longer on a shared simulator host.
    let movieTimeout: TimeInterval = 45

    enum CameraOption: String {
        case formats = "LAGCAPTURE_UI_TEST_FORMATS"
        case slowLock = "LAGCAPTURE_UI_TEST_SLOW_LOCK"
        case failedLock = "LAGCAPTURE_UI_TEST_FAIL_LOCK"
    }

    func launch(camera: CameraOption? = nil) -> XCUIApplication {
        let app = XCUIApplication.isolated()
        if let camera { app.launchArguments += ["-\(camera.rawValue)", "YES"] }
        app.launch()
        XCTAssertTrue(app.navigationBars["Runs"].waitForExistence(timeout: 10))
        return app
    }

    func chooseKey(_ app: XCUIApplication, verifyOnly: Bool = false) {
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

    func detectCalibration(_ app: XCUIApplication) {
        app.buttons["Auto-detect"].tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: movieTimeout))
    }

    func importMovie(_ app: XCUIApplication) {
        app.buttons["Import Video"].tap()
        app.buttons["Calibration fixture"].tap()
        XCTAssertTrue(app.navigationBars["Place regions"].waitForExistence(timeout: 8))
    }

    // The test display has its two targets side by side, unlike the default phone setup.
    func placeCalibrationRegions(_ app: XCUIApplication) {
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

    func analyzeFixture(_ app: XCUIApplication, mechanical: Bool) {
        importMovie(app)
        placeCalibrationRegions(app)
        if mechanical { chooseKey(app) }
        app.buttons["Analyze"].tap()
        XCTAssertTrue(app.navigationBars["Review"].waitForExistence(timeout: movieTimeout))
    }
}
