import XCTest

@MainActor
final class RunLibraryTests: LagCaptureTestCase {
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
}
