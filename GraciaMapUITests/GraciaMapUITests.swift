import XCTest

final class GraciaMapUITests: XCTestCase {
    func testSearchFavoriteVisitedAndRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-reset-state"]
        app.launch()

        let search = app.textFields["festival.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))

        let labels = app.buttons["festival.labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 5))
        labels.tap()
        XCTAssertTrue(app.descendants(matching: .any)["festival.visibleLegend"].waitForExistence(timeout: 5))

        search.tap()
        search.typeText("anells")

        let result = app.buttons["result.fraternitat-baix"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        result.tap()

        let favorite = app.buttons["detail.favorite"]
        let visited = app.buttons["detail.visited"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        favorite.tap()
        visited.tap()
        XCTAssertEqual(favorite.value as? String, "On")
        XCTAssertEqual(visited.value as? String, "On")

        app.terminate()
        app.launchArguments = []
        app.launch()

        XCTAssertTrue(app.buttons["detail.favorite"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["detail.favorite"].value as? String, "On")
        XCTAssertEqual(app.buttons["detail.visited"].value as? String, "On")

        app.buttons["Done"].tap()
        let clearAll = app.buttons["festival.clearFilters"]
        XCTAssertTrue(clearAll.waitForExistence(timeout: 5))
        clearAll.tap()
        XCTAssertFalse(app.buttons["festival.clearFilters"].waitForExistence(timeout: 2))
    }
}
