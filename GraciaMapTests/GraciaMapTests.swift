import MapKit
import XCTest
@testable import GraciaMap

final class GraciaMapTests: XCTestCase {
    @MainActor
    func testCatalogSearchAndPersistence() throws {
        let catalog = try FestivalCatalog.load()
        XCTAssertEqual(catalog.places.count, 23)
        XCTAssertEqual(catalog.places.filter(\.hasOfficialEntrance).count, 18)
        XCTAssertEqual(catalog.places.filter { $0.group == "El Senyor dels Anells" }.count, 5)
        XCTAssertEqual(Set(catalog.places.map(\.number)), Set(1...23))
        XCTAssertTrue(catalog.places.allSatisfy { $0.description?.isEmpty == false })
        XCTAssertTrue(catalog.places.allSatisfy { $0.officialURL != nil })
        XCTAssertTrue(catalog.places.allSatisfy(\.isValid))

        let dataURL = try XCTUnwrap(Bundle.main.url(forResource: "FestivalData", withExtension: "json"))
        let bundledJSON = try String(contentsOf: dataURL, encoding: .utf8)
        XCTAssertFalse(bundledJSON.contains("\"officialDescription\""))
        XCTAssertFalse(bundledJSON.contains("\"photoURL\""))
        XCTAssertFalse(bundledJSON.contains("\"additionalPhotoURLs\""))

        let suiteName = "GraciaMapTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let state = FestivalAppState(defaults: defaults)

        state.searchText = "lluis"
        XCTAssertEqual(state.filteredPlaces(catalog.places).map(\.id), ["lluis-vives"])

        state.searchText = ""
        state.filter = .lordOfTheRings
        XCTAssertEqual(state.filteredPlaces(catalog.places).count, 5)

        state.toggleFavorite("llibertat")
        state.toggleVisited("llibertat")
        state.showLabels = true
        state.selectedPlaceID = "llibertat"
        defaults.set(Double.nan, forKey: "festival.camera.latitude")
        defaults.set(Double.nan, forKey: "festival.camera.distance")
        let restored = FestivalAppState(defaults: defaults)
        XCTAssertEqual(restored.favoriteIDs, ["llibertat"])
        XCTAssertEqual(restored.visitedIDs, ["llibertat"])
        XCTAssertTrue(restored.showLabels)
        XCTAssertEqual(restored.selectedPlaceID, "llibertat")
        XCTAssertEqual(restored.filter, .lordOfTheRings)
        let camera = try XCTUnwrap(restored.mapPosition.camera)
        XCTAssertTrue(camera.centerCoordinate.latitude.isFinite)
        XCTAssertTrue(camera.distance.isFinite)

        let region = MKCoordinateRegion(
            center: catalog.places[0].labelCoordinate.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.001, longitudeDelta: 0.001)
        )
        XCTAssertTrue(region.contains(catalog.places[0].labelCoordinate.coordinate))
        XCTAssertFalse(region.contains(CLLocationCoordinate2D(latitude: 0, longitude: 0)))
    }
}
