import XCTest

final class GraciaMapUITests: XCTestCase {
    func testSearchFavoriteVisitedAndRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-reset-state", "-disable-network"]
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

        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(search.waitForExistence(timeout: 10))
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
        app.launchArguments = ["-disable-network"]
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
        let legalList = app.descendants(matching: .any)["legal.list"]
        XCTAssertTrue(legalList.waitForExistence(timeout: 5))
        let frontWindow = app.windows.firstMatch
        XCTAssertTrue(frontWindow.waitForExistence(timeout: 5))
        reveal(app.staticTexts["Rights & terms"], in: frontWindow)
        let osmAttribution = app.descendants(matching: .any)["legal.osm"]
        reveal(osmAttribution, in: frontWindow)

        let checkUpdates = app.buttons["dataUpdates.check"]
        reveal(checkUpdates, in: frontWindow, requireHittable: true)
        XCTAssertTrue(app.staticTexts["Data updates"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["dataUpdates.bundledVersion"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["dataUpdates.currentVersion"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["dataUpdates.status"].exists)
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: checkUpdates)
        waitForExpectations(timeout: 15)
        checkUpdates.tap()
        XCTAssertTrue(app.descendants(matching: .any)["dataUpdates.status"].exists)
        let versionsScreenshot = XCTAttachment(screenshot: app.screenshot())
        versionsScreenshot.name = "data-updates-versions"
        versionsScreenshot.lifetime = .keepAlways
        add(versionsScreenshot)

        reveal(app.descendants(matching: .any)["dataUpdates.footer"], in: frontWindow)
        reveal(app.descendants(matching: .any)["legal.github"], in: frontWindow)
        let footerScreenshot = XCTAttachment(screenshot: app.screenshot())
        footerScreenshot.name = "data-updates-footer"
        footerScreenshot.lifetime = .keepAlways
        add(footerScreenshot)

        app.buttons["Done"].tap()
        let photoSearch = app.textFields["festival.search"]
        XCTAssertTrue(photoSearch.waitForExistence(timeout: 5))
        photoSearch.tap()
        photoSearch.typeText("berga")
        let photoResult = app.buttons["result.berga"]
        XCTAssertTrue(photoResult.waitForExistence(timeout: 5))
        photoResult.tap()
        XCTAssertTrue(app.descendants(matching: .any)["licensed-photo.berga.jpg"].waitForExistence(timeout: 5))
        let photoScroll = app.descendants(matching: .any)["streetDetail.scroll"]
        XCTAssertTrue(photoScroll.waitForExistence(timeout: 5))
        reveal(app.descendants(matching: .any)["photo.author.berga.jpg"], in: frontWindow)
        reveal(app.descendants(matching: .any)["photo.license.berga.jpg"], in: frontWindow)
    }

    func testAgendaRailSearchFavoritePresentationsDeniedLocationAndRelaunch() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-reset-state",
            "-disable-network",
            "-location-denied",
            "-agenda-now", "2026-08-18T20:00:00+02:00"
        ]
        app.launch()

        let agendaTab = app.tabBars.buttons["Agenda"]
        XCTAssertTrue(agendaTab.waitForExistence(timeout: 10))
        agendaTab.tap()
        XCTAssertTrue(app.navigationBars["Agenda"].waitForExistence(timeout: 10))
        assertCoverage(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["agenda.list"].exists)
        let railScreenshot = XCTAttachment(screenshot: app.screenshot())
        railScreenshot.name = "agenda-rail-list"
        railScreenshot.lifetime = .keepAlways
        add(railScreenshot)
        let coverageButton = app.buttons["Agenda data warning: partial or stale coverage"]
        if coverageButton.exists {
            coverageButton.tap()
            XCTAssertTrue(app.navigationBars["Agenda data"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Coverage"].exists)
            let coverageCopy = app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "All explicitly timed District event-grain items")
            ).firstMatch
            reveal(coverageCopy, in: app.windows.firstMatch)
            guard dismissSheet(app.navigationBars["Agenda data"], in: app) else { return }
        }
        let initialPresentation = app.segmentedControls["agenda.presentation"]
        let grouping = app.descendants(matching: .any)["agenda.grouping"]
        let filters = app.buttons["agenda.filters"]
        XCTAssertTrue(initialPresentation.waitForExistence(timeout: 5))
        XCTAssertTrue(filters.waitForExistence(timeout: 5))
        XCTAssertTrue(filters.isHittable)
        XCTAssertFalse(initialPresentation.frame.intersects(filters.frame))
        if grouping.exists {
            XCTAssertTrue(grouping.isHittable)
            XCTAssertFalse(initialPresentation.frame.intersects(grouping.frame))
            XCTAssertFalse(grouping.frame.intersects(filters.frame))
        }

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("rock")
        dismissSearchKeyboard(app)

        let eventID = "fmg26-20260818-2100-placa-raspall-viii-sorollada-de-gracia"
        let event = app.descendants(matching: .any)["agenda.event.\(eventID)"]
        let agendaWindow = app.windows.firstMatch
        XCTAssertTrue(agendaWindow.waitForExistence(timeout: 5))
        reveal(event, in: agendaWindow, requireHittable: true)
        let eventScreenshot = XCTAttachment(screenshot: app.screenshot())
        eventScreenshot.name = "agenda-rail-searched-event"
        eventScreenshot.lifetime = .keepAlways
        add(eventScreenshot)
        event.tap()

        guard app.navigationBars["VIII Sorollada de Gràcia"].waitForExistence(timeout: 5) else {
            return XCTFail("Event detail did not open")
        }
        let detailFavorite = app.buttons["agenda.detail.favorite"]
        XCTAssertTrue(detailFavorite.waitForExistence(timeout: 5))
        XCTAssertTrue(detailFavorite.isHittable)
        detailFavorite.tap()
        XCTAssertTrue(app.staticTexts["Provisional"].exists)
        for _ in 0..<10 where !app.staticTexts["Sources"].exists { app.swipeUp() }
        guard app.staticTexts["Sources"].waitForExistence(timeout: 5) else {
            return XCTFail("Sources section was not reachable")
        }
        guard dismissSheet(app.navigationBars["VIII Sorollada de Gràcia"], in: app) else { return }

        search.tap()
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4))
        dismissSearchKeyboard(app)

        let presentation = app.segmentedControls["agenda.presentation"]
        XCTAssertTrue(presentation.waitForExistence(timeout: 5))
        guard selectPresentation(
            "Calendar",
            expected: app.descendants(matching: .any)["agenda.calendar"],
            in: app
        ) else { return }
        XCTAssertTrue(app.descendants(matching: .any)["agenda.calendar"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["agenda.grouping"].exists)
        assertCoverage(in: app)
        guard selectPresentation(
            "Map",
            expected: app.descendants(matching: .any)["agenda.map"],
            in: app
        ) else { return }
        XCTAssertTrue(app.descendants(matching: .any)["agenda.map"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["agenda.grouping"].exists)
        assertCoverage(in: app)

        app.buttons["agenda.filters"].tap()
        XCTAssertTrue(app.navigationBars["Filters"].waitForExistence(timeout: 5))
        app.buttons["Nearby"].tap()
        XCTAssertTrue(app.staticTexts["Nearby needs a fresh location from the last 30 seconds. All other agenda features remain available."].exists)
        reveal(app.buttons["Open Settings"], in: app.windows.firstMatch)
        let groupBy = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Group by")
        ).firstMatch
        reveal(groupBy, in: app.windows.firstMatch)
        let filterDone = app.buttons["Done"]
        XCTAssertTrue(filterDone.waitForExistence(timeout: 5))
        filterDone.tap()
        guard app.navigationBars["Filters"].waitForNonExistence(timeout: 5) else {
            return XCTFail("Filters did not finish dismissing")
        }
        let returnedPresentation = app.segmentedControls["agenda.presentation"]
        guard returnedPresentation.waitForExistence(timeout: 5), returnedPresentation.isHittable else {
            return XCTFail("Presentation control was not ready after closing Filters")
        }
        XCTAssertTrue(app.descendants(matching: .any)["agenda.noMatches.map"].waitForExistence(timeout: 5))
        guard selectPresentation("Calendar", expected: app.staticTexts["No matches"], in: app) else { return }
        reveal(app.staticTexts["No matches"], in: agendaWindow)
        XCTAssertTrue(app.staticTexts["No matches"].frame.intersects(agendaWindow.frame))
        assertCoverage(in: app)
        guard selectPresentation("List", expected: app.staticTexts["No matches"], in: app) else { return }
        reveal(app.staticTexts["No matches"], in: agendaWindow)
        XCTAssertTrue(app.staticTexts["No matches"].frame.intersects(agendaWindow.frame))
        assertCoverage(in: app)
        guard selectPresentation("Map", expected: app.descendants(matching: .any)["agenda.map"], in: app) else { return }
        XCTAssertTrue(app.descendants(matching: .any)["agenda.noMatches.map"].waitForExistence(timeout: 5))
        app.buttons["Clear search and filters"].tap()
        guard selectPresentation("List", expected: app.descendants(matching: .any)["agenda.list"], in: app) else { return }

        search.tap()
        search.typeText("no-such-agenda-event")
        submitSearchKeyboard(app)
        reveal(app.staticTexts["No matches"], in: agendaWindow)
        guard selectPresentation("Calendar", expected: app.staticTexts["No matches"], in: app) else { return }
        reveal(app.staticTexts["No matches"], in: agendaWindow)
        guard selectPresentation("Map", expected: app.descendants(matching: .any)["agenda.map"], in: app) else { return }
        XCTAssertTrue(app.descendants(matching: .any)["agenda.noMatches.map"].waitForExistence(timeout: 5))

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "agenda-rail-map-denied-location"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.terminate()
        app.launchArguments = [
            "-disable-network",
            "-location-denied",
            "-agenda-now", "2026-08-18T20:00:00+02:00"
        ]
        app.launch()
        XCTAssertTrue(app.navigationBars["Agenda"].waitForExistence(timeout: 10), "selected tab must restore")
        XCTAssertTrue(app.descendants(matching: .any)["agenda.map"].waitForExistence(timeout: 5), "presentation must restore")
    }

    func testAgendaCalendarAnchorRestores() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-reset-state",
            "-disable-network",
            "-agenda-now", "2026-08-18T20:00:00+02:00"
        ]
        app.launch()
        app.tabBars.buttons["Agenda"].tap()
        let presentation = app.segmentedControls["agenda.presentation"]
        XCTAssertTrue(presentation.waitForExistence(timeout: 10))
        presentation.buttons["Calendar"].tap()
        let targetID = "fmg26-20260818-2345-placa-sol-percussio-amb-tabalers-de-la-diabolica-de"
        let target = app.descendants(matching: .any)["agenda.event.\(targetID)"]
        let window = app.windows.firstMatch
        reveal(target, in: window, requireHittable: true)
        let calendar = app.descendants(matching: .any)["agenda.calendar"]
        let visibleBottom = min(window.frame.maxY, app.tabBars.firstMatch.frame.minY)
        let visibleCenterY = (calendar.frame.minY + visibleBottom) / 2
        for _ in 0..<6 where target.frame.midY > visibleCenterY + 24 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
                .press(
                    forDuration: 0.01,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.58))
                )
        }
        XCTAssertTrue(target.frame.intersects(window.frame))
        XCTAssertLessThanOrEqual(target.frame.maxY, visibleBottom)
        XCTAssertLessThan(abs(target.frame.midY - visibleCenterY), target.frame.height)
        let visitedScreenshot = XCTAttachment(screenshot: app.screenshot())
        visitedScreenshot.name = "agenda-calendar-visited-anchor"
        visitedScreenshot.lifetime = .keepAlways
        add(visitedScreenshot)

        app.terminate()
        app.launchArguments = [
            "-disable-network",
            "-agenda-now", "2026-08-18T20:00:00+02:00"
        ]
        app.launch()
        XCTAssertTrue(app.navigationBars["Agenda"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["agenda.calendar"].waitForExistence(timeout: 5))
        let restored = app.descendants(matching: .any)["agenda.event.\(targetID)"]
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"),
            object: restored
        )
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: 5), .completed)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "agenda-calendar-restored-anchor"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(restored.isHittable)
    }

    private func dismissSearchKeyboard(_ app: XCUIApplication) {
        let searchKey = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'search'")).firstMatch
        if searchKey.waitForExistence(timeout: 2) { searchKey.tap() }
        if app.buttons["Cancel"].waitForExistence(timeout: 1) { app.buttons["Cancel"].tap() }
    }

    private func submitSearchKeyboard(_ app: XCUIApplication) {
        let searchKey = app.keyboards.buttons.matching(NSPredicate(format: "label ==[c] 'search'")).firstMatch
        if searchKey.waitForExistence(timeout: 2) { searchKey.tap() }
    }

    private func selectPresentation(_ name: String, expected: XCUIElement, in app: XCUIApplication) -> Bool {
        let control = app.segmentedControls["agenda.presentation"]
        guard control.waitForExistence(timeout: 5), control.isHittable else {
            XCTFail("Presentation control unavailable for \(name)")
            return false
        }
        let button = control.buttons[name]
        guard button.waitForExistence(timeout: 5), button.isHittable else {
            XCTFail("Presentation button unavailable: \(name)")
            return false
        }
        let center = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.tap()
        if !expected.waitForExistence(timeout: 2) {
            center.tap()
        }
        guard expected.waitForExistence(timeout: 3) else {
            XCTFail("Presentation did not materialize: \(name)")
            return false
        }
        return true
    }

    private func assertCoverage(in app: XCUIApplication) {
        let banner = app.descendants(matching: .any)["agenda.coverage"]
        let warning = app.buttons["Agenda data warning: partial or stale coverage"]
        XCTAssertTrue(banner.waitForExistence(timeout: 2) || warning.waitForExistence(timeout: 3))
    }

    private func dismissSheet(_ navigationBar: XCUIElement, in app: XCUIApplication) -> Bool {
        let done = app.buttons["Done"].firstMatch
        guard done.waitForExistence(timeout: 5), done.isHittable else {
            XCTFail("Sheet Done button unavailable")
            return false
        }
        done.tap()
        guard navigationBar.waitForNonExistence(timeout: 5) else {
            XCTFail("Sheet did not finish dismissing: \(navigationBar.identifier)")
            return false
        }
        return true
    }

    private func reveal(
        _ element: XCUIElement,
        in container: XCUIElement,
        requireHittable: Bool = false
    ) {
        for _ in 0..<20 where !element.exists || (requireHittable && !element.isHittable) {
            container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
                .press(
                    forDuration: 0.01,
                    thenDragTo: container.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.48))
                )
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        if requireHittable { XCTAssertTrue(element.isHittable) }
    }

}
