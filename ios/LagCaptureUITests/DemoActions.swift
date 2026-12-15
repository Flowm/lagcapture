import XCTest

@MainActor
extension XCUIApplication {
    func openDemo() {
        buttons["Support"].tap()
        buttons["Tutorial"].tap()
        segmentedControls.buttons["Screen flash"].tap()
        openDemoFromTutorial()
    }

    func openDemoFromTutorial() {
        let open = buttons["Open demo"]
        XCTAssertTrue(open.wait(for: \.isEnabled, toEqual: true, timeout: 10), debugDescription)
        open.tap()
        waitForDemoEditor()
    }

    func waitForDemoEditor() {
        // The editor disables Analyze until the movie's first frame has loaded.
        XCTAssertTrue(buttons["Analyze"].wait(for: \.isEnabled, toEqual: true, timeout: 15), debugDescription)
    }

    func analyzeDemo() {
        buttons["Analyze"].tap()
        XCTAssertTrue(staticTexts["Median latency"].waitForExistence(timeout: 90), debugDescription)
    }
}
