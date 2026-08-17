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
    case bodyTooLarge
    case digestMismatch
    case versionMismatch
    case missingCacheDirectory

    var errorDescription: String? {
        switch self {
        case .invalidManifest: "The update manifest is invalid."
        case .invalidResponse(let status): "The update server returned HTTP \(status)."
        case .bodyTooLarge: "The update server returned more data than this app accepts."
        case .digestMismatch: "The downloaded data did not match its published digest."
        case .versionMismatch: "The downloaded data version did not match its manifest."
        case .missingCacheDirectory: "The app's data directory is unavailable."
        }
    }
}

struct DatasetClient {
    static let productionManifestURL = URL(string: "https://data.denyamsk.ru/gracia2026/manifest.json")!
    static let maximumManifestBytes = 16 * 1_024
    static let maximumPayloadBytes = 1_024 * 1_024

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
        let (data, response) = try await data(for: request, maximumBytes: Self.maximumManifestBytes)
        let status = response.statusCode
        if status == 304 {
            guard etag != nil else { throw DatasetError.invalidResponse(status) }
            return .notModified
        }
        guard status == 200 else { throw DatasetError.invalidResponse(status) }
        return .modified(
            try JSONDecoder().decode(DatasetManifest.self, from: data),
            etag: response.value(forHTTPHeaderField: "ETag")
        )
    }

    func payload(from url: URL) async throws -> Data {
        let request = URLRequest(url: url)
        let (data, response) = try await data(for: request, maximumBytes: Self.maximumPayloadBytes)
        let status = response.statusCode
        guard status == 200 else { throw DatasetError.invalidResponse(status) }
        return data
    }

    private func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw DatasetError.invalidResponse(0)
        }
        if response.expectedContentLength > maximumBytes {
            throw DatasetError.bodyTooLarge
        }

        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), maximumBytes))
        }
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw DatasetError.bodyTooLarge }
            data.append(byte)
        }
        return (data, response)
    }
}

@MainActor
@Observable
final class DatasetStore {
    nonisolated static let automaticCheckInterval: TimeInterval = 8 * 60 * 60
    private nonisolated static let lastAutomaticCheckKey = "gracia.dataset.lastAutomaticCheck"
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
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private let allowedPhotoNames: Set<String>
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let afterWrite: () async throws -> Void
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var checkID: UUID?
    @ObservationIgnored private var manifestETag: String?

    init(
        bundle: Bundle = .main,
        enabled: Bool = DatasetStore.featureEnabled,
        client: DatasetClient = .live(),
        cacheURL: URL? = nil,
        defaults: UserDefaults = .standard,
        afterWrite: @escaping () async throws -> Void = {}
    ) throws {
        let bundledCatalog = try FestivalCatalog.load(bundle: bundle)
        self.bundledCatalog = bundledCatalog
        catalog = bundledCatalog
        self.enabled = enabled
        self.client = client
        self.cacheURL = enabled ? try cacheURL ?? Self.defaultCacheURL() : nil
        self.defaults = defaults
        self.afterWrite = afterWrite
        allowedPhotoNames = Set(bundledCatalog.places.flatMap(\.licensedPhotos).map(\.fileName))

        guard enabled, let cacheURL = self.cacheURL, let cachedData = try? Data(contentsOf: cacheURL) else { return }
        if let cached = try? FestivalCatalog.decode(cachedData, allowedPhotoNames: allowedPhotoNames),
           cached.dataVersion >= bundledCatalog.dataVersion {
            catalog = cached
            source = .downloaded
        } else {
            try? FileManager.default.removeItem(at: cacheURL)
        }
    }

    var isChecking: Bool {
        status == .checking || status == .updateAvailable
    }

    func checkForUpdates(force: Bool = false, now: Date = .now) async {
        guard enabled else { return }
        if let checkTask {
            await checkTask.value
            return
        }
        if !force,
           let lastCheck = defaults.object(forKey: Self.lastAutomaticCheckKey) as? Date {
            let elapsed = now.timeIntervalSince(lastCheck)
            if elapsed >= 0 && elapsed < Self.automaticCheckInterval { return }
        }
        if !force { defaults.set(now, forKey: Self.lastAutomaticCheckKey) }

        let id = UUID()
        checkID = id
        let task = Task { [weak self] in
            guard let self else { return }
            await self.performCheck(id: id)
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

    private func performCheck(id: UUID) async {
        setStatus(.checking, for: id)
        do {
            let response = try await client.manifest(ifNoneMatch: manifestETag)
            guard case .modified(let manifest, let etag) = response else {
                setStatus(.upToDate, for: id)
                return
            }
            let payloadURL = try manifest.payloadURL(relativeTo: client.manifestURL)
            guard manifest.dataVersion > catalog.dataVersion else {
                manifestETag = etag
                setStatus(.upToDate, for: id)
                return
            }

            setStatus(.updateAvailable, for: id)
            let data = try await client.payload(from: payloadURL)
            try Task.checkCancellation()
            guard Self.sha256(data) == manifest.sha256 else {
                throw DatasetError.digestMismatch
            }
            let candidate = try FestivalCatalog.decode(data, allowedPhotoNames: allowedPhotoNames)
            guard candidate.schemaVersion == manifest.schemaVersion,
                  candidate.dataVersion == manifest.dataVersion,
                  candidate.hasTrustedReferences(matching: bundledCatalog) else {
                throw DatasetError.versionMismatch
            }

            guard let cacheURL else { throw DatasetError.missingCacheDirectory }
            try FileManager.default.createDirectory(
                at: cacheURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: cacheURL, options: .atomic)
            try await afterWrite()
            try Task.checkCancellation()
            guard checkID == id else { throw CancellationError() }
            catalog = candidate
            source = .downloaded
            manifestETag = etag
            setStatus(.upToDate, for: id)
        } catch is CancellationError {
            setStatus(.idle, for: id)
        } catch {
            setStatus(.failed, for: id)
        }
    }

    private func setStatus(_ newStatus: DatasetUpdateStatus, for id: UUID) {
        guard checkID == id else { return }
        status = newStatus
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
