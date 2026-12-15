import XCTest

@MainActor
final class StoreScreenshots: XCTestCase {
    func testStoreScreenshots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let names = environment["LAGCAPTURE_SHOTS"]?.split(separator: " ")
        else { throw XCTSkip("Run make screenshots to select the views to capture.") }
        continueAfterFailure = false
        let app = XCUIApplication.isolated()
        app.launchEnvironment["TZ"] = "UTC"

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        func tap(_ button: XCUIElement, line: UInt = #line) {
            XCTAssertTrue(button.waitForExistence(timeout: 15), app.debugDescription, line: line)
            button.tap()
        }

        app.launch()
        if XCUIDevice.shared.orientation != .portrait { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.staticTexts["No runs yet"].waitForExistence(timeout: 15), app.debugDescription)
        if names.contains("3Compare") {
            tap(app.buttons["Import Video"])
            tap(app.buttons["Comparison fixture"])
            XCTAssertTrue(app.buttons["Analyze"].wait(for: \.isEnabled, toEqual: true, timeout: 15))
            app.analyzeDemo()
            tap(app.navigationBars.buttons.firstMatch)
        }
        app.openDemo()
        if names.contains("4Regions") {
            capture("4Regions")
            if names.count == 1 { return }
        }
        app.analyzeDemo()
        if names.contains("2Results") { capture("2Results") }
        if names.contains("1Frame") {
            tap(app.buttons["Frame review"])
            let chart = app.descendants(matching: .any)["Signal timeline"]
            XCTAssertTrue(chart.waitForExistence(timeout: 90), app.debugDescription)
            tap(app.buttons["Next Press"])
            for _ in 0..<3 { chart.pinch(withScale: 4, velocity: 5) }
            XCTAssertTrue(app.buttons["Add Response"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
            XCTAssertTrue(app.staticTexts["Input"].exists)
            capture("1Frame")
            if names.contains("3Compare") { tap(app.navigationBars.buttons.firstMatch) }
        }
        if names.contains("3Compare") {
            tap(app.navigationBars.buttons.firstMatch)
            tap(app.buttons["Select"])
            let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'Run row '"))
            XCTAssertEqual(rows.count, 2)
            tap(rows.element(boundBy: 1))
            tap(rows.element(boundBy: 0))
            tap(app.buttons["Compare"])
            let first = app.descendants(matching: .any)["Comparison run 1"]
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            XCTAssertTrue(first.label.contains("Standard"))
            capture("3Compare")
        }
    }
}
