import CryptoKit
import Foundation
import Observation

struct DatasetManifest: Codable, Equatable {
    let schemaVersion: Int
    let dataVersion: Int
    let payload: String
    let sha256: String

    func payloadURL(relativeTo manifestURL: URL) throws -> URL {
        guard schemaVersion == FestivalCatalog.supportedSchemaVersion,
              dataVersion > 0,
              payload == "datasets/\(dataVersion).json",
              sha256.count == 64,
              sha256.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
              let url = URL(string: payload, relativeTo: manifestURL.deletingLastPathComponent())?.absoluteURL,
              url.scheme == manifestURL.scheme,
              url.host == manifestURL.host else {
            throw DatasetError.invalidManifest
        }
        return url
    }
}

enum DatasetUpdateStatus: Equatable {
    case idle
    case checking
    case updateAvailable
    case upToDate
    case failed

    var message: String {
        switch self {
        case .idle: "Not checked yet"
        case .checking: "Checking…"
        case .updateAvailable: "Update available — installing…"
        case .upToDate: "Up to date"
        case .failed: "Couldn't check for updates. Your map is unchanged."
        }
    }
}

enum DatasetSource: String {
    case bundled = "Bundled"
    case downloaded = "Downloaded"
}

enum DatasetError: LocalizedError {
    case invalidManifest
    case invalidResponse(Int)
    case digestMismatch
    case versionMismatch
    case missingCacheDirectory

    var errorDescription: String? {
        switch self {
        case .invalidManifest: "The update manifest is invalid."
        case .invalidResponse(let status): "The update server returned HTTP \(status)."
        case .digestMismatch: "The downloaded data did not match its published digest."
        case .versionMismatch: "The downloaded data version did not match its manifest."
        case .missingCacheDirectory: "The app's data directory is unavailable."
        }
    }
}

struct DatasetClient {
    static let productionManifestURL = URL(string: "https://data.denyamsk.ru/gracia2026/manifest.json")!

    let manifestURL: URL
    let session: URLSession

    static func live(manifestURL: URL = productionManifestURL) -> DatasetClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        return DatasetClient(manifestURL: manifestURL, session: URLSession(configuration: configuration))
    }

    enum ManifestResponse {
        case modified(DatasetManifest, etag: String?)
        case notModified
    }

    func manifest(ifNoneMatch etag: String?) async throws -> ManifestResponse {
        var request = URLRequest(url: manifestURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await session.data(for: request)
        let status = try statusCode(response)
        if status == 304 {
            guard etag != nil else { throw DatasetError.invalidResponse(status) }
            return .notModified
        }
        guard status == 200 else { throw DatasetError.invalidResponse(status) }
        return .modified(
            try JSONDecoder().decode(DatasetManifest.self, from: data),
            etag: (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
        )
    }

    func payload(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        let status = try statusCode(response)
        guard status == 200 else { throw DatasetError.invalidResponse(status) }
        return data
    }

    private func statusCode(_ response: URLResponse) throws -> Int {
        guard let response = response as? HTTPURLResponse else {
            throw DatasetError.invalidResponse(0)
        }
        return response.statusCode
    }
}

@MainActor
@Observable
final class DatasetStore {
    nonisolated static let featureEnabled: Bool = {
        #if REMOTE_DATASET_UPDATES
        true
        #else
        false
        #endif
    }()

    let bundledCatalog: FestivalCatalog
    private(set) var catalog: FestivalCatalog
    private(set) var source: DatasetSource = .bundled
    private(set) var status: DatasetUpdateStatus = .idle

    @ObservationIgnored private let enabled: Bool
    @ObservationIgnored private let client: DatasetClient
    @ObservationIgnored private let cacheURL: URL
    @ObservationIgnored private let allowedPhotoNames: Set<String>
    @ObservationIgnored private let afterWrite: () async throws -> Void
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var checkID: UUID?
    @ObservationIgnored private var manifestETag: String?

    init(
        bundle: Bundle = .main,
        enabled: Bool = DatasetStore.featureEnabled,
        client: DatasetClient = .live(),
        cacheURL: URL? = nil,
        afterWrite: @escaping () async throws -> Void = {}
    ) throws {
        let bundledCatalog = try FestivalCatalog.load(bundle: bundle)
        self.bundledCatalog = bundledCatalog
        catalog = bundledCatalog
        self.enabled = enabled
        self.client = client
        self.cacheURL = try cacheURL ?? Self.defaultCacheURL()
        self.afterWrite = afterWrite
        allowedPhotoNames = Set(bundledCatalog.places.flatMap(\.licensedPhotos).map(\.fileName))

        guard enabled, let cachedData = try? Data(contentsOf: self.cacheURL) else { return }
        if let cached = try? FestivalCatalog.decode(cachedData, allowedPhotoNames: allowedPhotoNames),
           cached.dataVersion >= bundledCatalog.dataVersion {
            catalog = cached
            source = .downloaded
        } else {
            try? FileManager.default.removeItem(at: self.cacheURL)
        }
    }

    var isChecking: Bool {
        status == .checking || status == .updateAvailable
    }

    func checkForUpdates() async {
        guard enabled else { return }
        if let checkTask {
            await checkTask.value
            return
        }

        let id = UUID()
        checkID = id
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performCheck()
        }
        checkTask = task
        await task.value
        if checkID == id {
            checkTask = nil
            checkID = nil
        }
    }

    func cancelCheck() {
        checkTask?.cancel()
        checkTask = nil
        checkID = nil
        if isChecking { status = .idle }
    }

    private func performCheck() async {
        status = .checking
        do {
            let response = try await client.manifest(ifNoneMatch: manifestETag)
            guard case .modified(let manifest, let etag) = response else {
                status = .upToDate
                return
            }
            let payloadURL = try manifest.payloadURL(relativeTo: client.manifestURL)
            guard manifest.dataVersion > catalog.dataVersion else {
                manifestETag = etag
                status = .upToDate
                return
            }

            status = .updateAvailable
            let data = try await client.payload(from: payloadURL)
            try Task.checkCancellation()
            guard Self.sha256(data) == manifest.sha256 else {
                throw DatasetError.digestMismatch
            }
            let candidate = try FestivalCatalog.decode(data, allowedPhotoNames: allowedPhotoNames)
            guard candidate.schemaVersion == manifest.schemaVersion,
                  candidate.dataVersion == manifest.dataVersion else {
                throw DatasetError.versionMismatch
            }

            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: cacheURL, options: .atomic)
            try await afterWrite()
            try Task.checkCancellation()
            catalog = candidate
            source = .downloaded
            manifestETag = etag
            status = .upToDate
        } catch is CancellationError {
            status = .idle
        } catch {
            status = .failed
        }
    }

    nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func defaultCacheURL() throws -> URL {
        guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw DatasetError.missingCacheDirectory
        }
        return directory.appending(path: "GraciaMap/FestivalData.json")
    }
}
