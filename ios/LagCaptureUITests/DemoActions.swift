import XCTest

@MainActor
extension XCUIApplication {
    func openDemo(_ name: String = "Demo") {
        let menu = buttons["Import Video"]
        XCTAssertTrue(menu.wait(for: \.isHittable, toEqual: true, timeout: 15), debugDescription)
        menu.tap()
        let example = buttons[name]
        XCTAssertTrue(example.wait(for: \.isHittable, toEqual: true, timeout: 10), debugDescription)
        example.tap()
        // The editor disables Analyze until the movie's first frame has loaded.
        XCTAssertTrue(buttons["Analyze"].wait(for: \.isEnabled, toEqual: true, timeout: 15), debugDescription)
    }

    func analyzeDemo() {
        buttons["Analyze"].tap()
        XCTAssertTrue(staticTexts["Median latency"].waitForExistence(timeout: 90), debugDescription)
    }
}
