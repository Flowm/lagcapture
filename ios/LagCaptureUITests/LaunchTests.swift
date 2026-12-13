import XCTest

final class LaunchTests: XCTestCase {
    @MainActor
    func testDiagnosticsLaunchWithoutPermissions() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.navigationBars["LagCapture"].waitForExistence(timeout: 10))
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
}
