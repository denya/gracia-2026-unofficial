import Foundation
import MapKit
import Observation
import SwiftUI

enum AppDestination: String, CaseIterable, Identifiable {
    case map
    #if AGENDA_DESTINATION
    case agenda
    #endif

    var id: Self { self }
}

enum FestivalFilter: String, CaseIterable, Identifiable {
    case all
    case lordOfTheRings
    case favorites
    case unvisited

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "All streets"
        case .lordOfTheRings: "Lord of the Rings"
        case .favorites: "Favorites"
        case .unvisited: "Not visited"
        }
    }

    var icon: String {
        switch self {
        case .all: "map"
        case .lordOfTheRings: "circle.hexagongrid"
        case .favorites: "star"
        case .unvisited: "figure.walk"
        }
    }
}

@MainActor
@Observable
final class FestivalAppState {
    var selectedDestination: AppDestination { didSet { defaults.set(selectedDestination.rawValue, forKey: Keys.destination) } }
    var searchText: String { didSet { defaults.set(searchText, forKey: Keys.search) } }
    var filter: FestivalFilter { didSet { defaults.set(filter.rawValue, forKey: Keys.filter) } }
    var selectedPlaceID: String? { didSet { defaults.set(selectedPlaceID, forKey: Keys.selected) } }
    var showLabels: Bool { didSet { defaults.set(showLabels, forKey: Keys.showLabels) } }
    private(set) var favoriteIDs: Set<String>
    private(set) var visitedIDs: Set<String>
    var mapPosition: MapCameraPosition

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, reset: Bool = false) {
        self.defaults = defaults
        if reset { Self.clear(defaults) }

        selectedDestination = AppDestination(rawValue: defaults.string(forKey: Keys.destination) ?? "") ?? .map
        searchText = defaults.string(forKey: Keys.search) ?? ""
        filter = FestivalFilter(rawValue: defaults.string(forKey: Keys.filter) ?? "") ?? .all
        selectedPlaceID = defaults.string(forKey: Keys.selected)
        showLabels = defaults.bool(forKey: Keys.showLabels)
        favoriteIDs = Set(defaults.stringArray(forKey: Keys.favorites) ?? [])
        visitedIDs = Set(defaults.stringArray(forKey: Keys.visited) ?? [])

        let savedLatitude = defaults.object(forKey: Keys.latitude) as? Double ?? 41.4026
        let savedLongitude = defaults.object(forKey: Keys.longitude) as? Double ?? 2.1575
        let savedDistance = defaults.object(forKey: Keys.distance) as? Double ?? 1_600
        let latitude = savedLatitude.isFinite ? savedLatitude : 41.4026
        let longitude = savedLongitude.isFinite ? savedLongitude : 2.1575
        let distance = savedDistance.isFinite ? savedDistance : 1_600
        let center = CLLocationCoordinate2D(
            latitude: min(max(latitude, -90), 90),
            longitude: min(max(longitude, -180), 180)
        )
        mapPosition = .camera(MapCamera(
            centerCoordinate: center,
            distance: min(max(distance, 100), 20_000),
            heading: 0,
            pitch: 0
        ))
    }

    func filteredPlaces(_ places: [FestivalPlace]) -> [FestivalPlace] {
        places.filter { place in
            guard place.matches(searchText) else { return false }
            return switch filter {
            case .all: true
            case .lordOfTheRings: place.group == "El Senyor dels Anells"
            case .favorites: favoriteIDs.contains(place.id)
            case .unvisited: !visitedIDs.contains(place.id)
            }
        }
    }

    func toggleFavorite(_ id: String) {
        favoriteIDs.formSymmetricDifference([id])
        defaults.set(Array(favoriteIDs).sorted(), forKey: Keys.favorites)
    }

    func toggleVisited(_ id: String) {
        visitedIDs.formSymmetricDifference([id])
        defaults.set(Array(visitedIDs).sorted(), forKey: Keys.visited)
    }

    func saveCamera(_ camera: MapCamera) {
        guard camera.centerCoordinate.latitude.isFinite,
              camera.centerCoordinate.longitude.isFinite,
              camera.distance.isFinite else { return }
        defaults.set(camera.centerCoordinate.latitude, forKey: Keys.latitude)
        defaults.set(camera.centerCoordinate.longitude, forKey: Keys.longitude)
        defaults.set(camera.distance, forKey: Keys.distance)
    }

    func reconcile(validIDs: Set<String>) {
        favoriteIDs.formIntersection(validIDs)
        visitedIDs.formIntersection(validIDs)
        if let selectedPlaceID, !validIDs.contains(selectedPlaceID) { self.selectedPlaceID = nil }
        defaults.set(Array(favoriteIDs).sorted(), forKey: Keys.favorites)
        defaults.set(Array(visitedIDs).sorted(), forKey: Keys.visited)
    }

    func clearFilters() {
        searchText = ""
        filter = .all
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        Keys.all.forEach(defaults.removeObject(forKey:))
    }

    private enum Keys {
        static let destination = "festival.destination"
        static let search = "festival.search"
        static let filter = "festival.filter"
        static let selected = "festival.selected"
        static let favorites = "festival.favorites"
        static let visited = "festival.visited"
        static let showLabels = "festival.showLabels"
        static let latitude = "festival.camera.latitude"
        static let longitude = "festival.camera.longitude"
        static let distance = "festival.camera.distance"
        static let all = [destination, search, filter, selected, favorites, visited, showLabels, latitude, longitude, distance]
    }
}
