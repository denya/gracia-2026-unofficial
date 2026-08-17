import CoreLocation
import Foundation
import MapKit

struct GeoPoint: Codable, Hashable {
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude)
            && (-180...180).contains(longitude)
    }
}

struct LicensedPhoto: Codable, Hashable, Identifiable {
    let fileName: String
    let caption: String
    let author: String
    let sourceURL: URL
    let licenseName: String
    let licenseURL: URL
    let modification: String

    var id: String { fileName }

    var isValid: Bool {
        !fileName.isEmpty && !caption.isEmpty && !author.isEmpty
            && !licenseName.isEmpty && !modification.isEmpty
    }
}

struct FestivalPlace: Codable, Hashable, Identifiable {
    let id: String
    let number: Int
    let name: String
    let shortName: String
    let theme: String
    let group: String?
    let description: String?
    let photos: [LicensedPhoto]?
    let officialURL: URL?
    let communityURL: URL?
    let visitorNote: String?
    let path: [GeoPoint]
    let area: [GeoPoint]?
    let labelCoordinate: GeoPoint
    let entrance: GeoPoint
    let entranceBearing: Double
    let entranceNote: String
    let hasOfficialEntrance: Bool

    var groupingTitle: String { group ?? theme }
    var licensedPhotos: [LicensedPhoto] { photos ?? [] }

    var isValid: Bool {
        !id.isEmpty && (1...23).contains(number) && !shortName.isEmpty
            && path.count >= 2 && path.allSatisfy(\.isValid)
            && (area == nil || (area?.count ?? 0) >= 4 && area?.allSatisfy(\.isValid) == true)
            && labelCoordinate.isValid && entrance.isValid
            && entranceBearing.isFinite && (0..<360).contains(entranceBearing)
            && licensedPhotos.allSatisfy(\.isValid)
    }

    func matches(_ query: String) -> Bool {
        let needle = query.searchKey
        guard !needle.isEmpty else { return true }
        return [name, shortName, theme, group, description]
            .compactMap { $0?.searchKey }
            .contains { $0.contains(needle) }
    }
}

extension MKCoordinateRegion {
    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        abs(coordinate.latitude - center.latitude) <= span.latitudeDelta / 2
            && abs(coordinate.longitude - center.longitude) <= span.longitudeDelta / 2
    }
}

struct FestivalCatalog: Codable {
    let edition: String
    let sourceURL: URL
    let places: [FestivalPlace]

    static func load() throws -> FestivalCatalog {
        guard let url = Bundle.main.url(forResource: "FestivalData", withExtension: "json") else {
            throw CatalogError.missingResource
        }
        let catalog = try JSONDecoder().decode(FestivalCatalog.self, from: Data(contentsOf: url))
        guard catalog.places.count == 23,
              Set(catalog.places.map(\.id)).count == catalog.places.count,
              catalog.places.allSatisfy(\.isValid) else {
            throw CatalogError.invalidData
        }
        return catalog
    }

    enum CatalogError: LocalizedError {
        case missingResource, invalidData

        var errorDescription: String? {
            switch self {
            case .missingResource: "The festival map data is missing."
            case .invalidData: "The festival map data could not be validated."
            }
        }
    }
}

private extension String {
    var searchKey: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
