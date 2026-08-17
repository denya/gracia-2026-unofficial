import XCTest

final class GraciaMapUITests: XCTestCase {
    func testSearchFavoriteVisitedAndRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-reset-state"]
        app.launch()

        let search = app.textFields["festival.search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))

        let initialClear = app.buttons["festival.clearFilters"]
        if initialClear.exists { initialClear.tap() }

        let labels = app.buttons["festival.labels"]
        XCTAssertTrue(labels.waitForExistence(timeout: 5))
        let initialLabelsAction = labels.label
        labels.tap()
        XCTAssertNotEqual(labels.label, initialLabelsAction)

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
        let entrance = app.descendants(matching: .any)["entrance.fraternitat-baix"]
        XCTAssertTrue(entrance.waitForExistence(timeout: 5))
        XCTAssertTrue((entrance.value as? String)?.hasPrefix("Official entrance, ") == true)

        let clearAll = app.buttons["festival.clearFilters"]
        XCTAssertTrue(clearAll.waitForExistence(timeout: 5))
        clearAll.tap()
        XCTAssertFalse(app.buttons["festival.clearFilters"].waitForExistence(timeout: 2))

        app.buttons["festival.filter"].tap()
        let legal = app.buttons["Unofficial, privacy & terms"]
        XCTAssertTrue(legal.waitForExistence(timeout: 5))
        legal.tap()
        XCTAssertTrue(app.navigationBars["Gràcia 2026 Map"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Privacy"].exists)
        XCTAssertTrue(app.staticTexts["Rights & terms"].exists)
        XCTAssertTrue(app.links["© OpenStreetMap contributors · ODbL"].exists)

        app.buttons["Done"].tap()
        let photoSearch = app.textFields["festival.search"]
        XCTAssertTrue(photoSearch.waitForExistence(timeout: 5))
        photoSearch.tap()
        photoSearch.typeText("berga")
        let photoResult = app.buttons["result.berga"]
        XCTAssertTrue(photoResult.waitForExistence(timeout: 5))
        photoResult.tap()
        XCTAssertTrue(app.descendants(matching: .any)["licensed-photo.berga.jpg"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.links["KRLS"].exists)
        XCTAssertTrue(app.links["CC BY 4.0"].exists)
    }
}
