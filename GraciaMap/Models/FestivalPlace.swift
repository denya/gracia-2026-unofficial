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

    var isInGracia: Bool {
        (41.39...41.42).contains(latitude) && (2.14...2.18).contains(longitude)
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
            && URL(fileURLWithPath: fileName).lastPathComponent == fileName
            && sourceURL.scheme?.lowercased() == "https"
            && licenseURL.scheme?.lowercased() == "https"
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
        !id.isEmpty && id.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
            && (1...23).contains(number) && !name.isEmpty && !shortName.isEmpty && !theme.isEmpty
            && !entranceNote.isEmpty
            && path.count >= 2 && path.allSatisfy { $0.isValid && $0.isInGracia }
            && (area == nil || (area?.count ?? 0) >= 4 && area?.allSatisfy { $0.isValid && $0.isInGracia } == true)
            && labelCoordinate.isValid && labelCoordinate.isInGracia
            && entrance.isValid && entrance.isInGracia
            && entranceBearing.isFinite && (0..<360).contains(entranceBearing)
            && officialURL?.scheme?.lowercased() == "https"
            && (communityURL == nil || communityURL?.scheme?.lowercased() == "https")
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
    static let supportedSchemaVersion = 1

    let schemaVersion: Int
    let dataVersion: Int
    let edition: String
    let sourceURL: URL
    let places: [FestivalPlace]

    static func load(bundle: Bundle = .main) throws -> FestivalCatalog {
        guard let url = bundle.url(forResource: "FestivalData", withExtension: "json") else {
            throw CatalogError.missingResource
        }
        return try decode(Data(contentsOf: url))
    }

    static func decode(_ data: Data, allowedPhotoNames: Set<String>? = nil) throws -> FestivalCatalog {
        let catalog = try JSONDecoder().decode(FestivalCatalog.self, from: data)
        guard catalog.schemaVersion == supportedSchemaVersion,
              catalog.dataVersion > 0,
              !catalog.edition.isEmpty,
              catalog.sourceURL.scheme?.lowercased() == "https",
              catalog.places.count == 23,
              Set(catalog.places.map(\.id)).count == catalog.places.count,
              Set(catalog.places.map(\.number)) == Set(1...23),
              catalog.places.filter(\.hasOfficialEntrance).count == 18,
              allowedPhotoNames.map({ allowed in
                  catalog.places.flatMap(\.licensedPhotos).allSatisfy { allowed.contains($0.fileName) }
              }) ?? true,
              catalog.places.allSatisfy(\.isValid) else {
            throw CatalogError.invalidData
        }
        return catalog
    }

    func hasTrustedReferences(matching bundled: FestivalCatalog) -> Bool {
        guard sourceURL == bundled.sourceURL else { return false }
        let trustedPlaces = Dictionary(uniqueKeysWithValues: bundled.places.map { ($0.id, $0) })
        return places.allSatisfy { place in
            guard let trusted = trustedPlaces[place.id] else { return false }
            return place.officialURL == trusted.officialURL
                && place.communityURL == trusted.communityURL
                && place.licensedPhotos == trusted.licensedPhotos
        }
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
