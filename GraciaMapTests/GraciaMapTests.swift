import CoreLocation
import MapKit
import XCTest
@testable import GraciaMap

final class GraciaMapTests: XCTestCase {
    @MainActor
    func testCatalogSearchAndPersistence() throws {
        let catalog = try FestivalCatalog.load()
        XCTAssertEqual(catalog.places.count, 23)
        let arrows = catalog.places.filter(\.hasOfficialEntrance)
        XCTAssertEqual(arrows.count, 18)
        XCTAssertEqual(
            Set(catalog.places.filter { !$0.hasOfficialEntrance }.map(\.id)),
            ["poble-gitano", "placa-vila", "placa-nord", "rovira-trias", "progres"]
        )
        for place in arrows {
            let firstGap = meters(place.entrance, place.path.first!)
            let lastGap = meters(place.entrance, place.path.last!)
            XCTAssertLessThanOrEqual(min(firstGap, lastGap), 0.75, place.id)
            let inward = firstGap <= lastGap ? place.path : Array(place.path.reversed())
            let target = inward.dropFirst().first { meters(place.entrance, $0) >= 15 } ?? inward.last!
            XCTAssertLessThan(
                angularDifference(place.entranceBearing, initialBearing(from: place.entrance, to: target)),
                1,
                place.id
            )
        }
        XCTAssertEqual(catalog.places.filter { $0.group == "El Senyor dels Anells" }.count, 5)
        XCTAssertEqual(Set(catalog.places.map(\.number)), Set(1...23))
        XCTAssertTrue(catalog.places.allSatisfy { $0.description?.isEmpty == false })
        XCTAssertTrue(catalog.places.allSatisfy { $0.officialURL != nil })
        XCTAssertTrue(catalog.places.allSatisfy(\.isValid))
        let photoPlaces = catalog.places.filter { !$0.licensedPhotos.isEmpty }
        XCTAssertEqual(Set(photoPlaces.map(\.id)), [
            "berga", "joan-blanques-baix-tot", "lluis-vives", "poble-gitano", "placa-nord",
            "providencia", "sant-miquel", "travessia-sant-antoni", "verdi"
        ])
        for photo in photoPlaces.flatMap(\.licensedPhotos) {
            XCTAssertEqual(photo.author, "KRLS")
            XCTAssertEqual(photo.licenseName, "CC BY 4.0")
            XCTAssertNotNil(Bundle.main.url(forResource: photo.fileName, withExtension: nil), photo.fileName)
        }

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

private func initialBearing(from a: GeoPoint, to b: GeoPoint) -> Double {
    let latitude1 = a.latitude * .pi / 180
    let latitude2 = b.latitude * .pi / 180
    let longitudeDelta = (b.longitude - a.longitude) * .pi / 180
    let y = sin(longitudeDelta) * cos(latitude2)
    let x = cos(latitude1) * sin(latitude2)
        - sin(latitude1) * cos(latitude2) * cos(longitudeDelta)
    return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
}

private func meters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
    CLLocation(latitude: a.latitude, longitude: a.longitude)
        .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
}

private func angularDifference(_ a: Double, _ b: Double) -> Double {
    abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180)
}
