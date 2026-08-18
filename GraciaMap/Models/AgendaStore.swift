import CryptoKit
import Foundation
import Observation

#if AGENDA_DESTINATION
struct AgendaManifest: Codable, Equatable {
    static let supportedSchemaVersion = 1

    let schemaVersion: Int
    let dataVersion: Int
    let payload: String
    let sha256: String
    let size: Int
    let payloadSchemaVersion: String
    let minimumSupportedSchemaVersion: String
    let publishedAt: String

    static func decode(_ data: Data) throws -> AgendaManifest {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(json.keys) == ["schemaVersion", "dataVersion", "payload", "sha256", "size", "payloadSchemaVersion", "minimumSupportedSchemaVersion", "publishedAt"] else {
            throw AgendaError.invalidManifest
        }
        return try JSONDecoder().decode(AgendaManifest.self, from: data)
    }

    func payloadURL(relativeTo manifestURL: URL) throws -> URL {
        guard schemaVersion == Self.supportedSchemaVersion,
              dataVersion > 0,
              payload == "datasets/\(dataVersion).json",
              sha256.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil,
              size > 0,
              size <= AgendaClient.maximumPayloadBytes,
              AgendaCatalog.supportedSchemaVersions.contains(payloadSchemaVersion),
              minimumSupportedSchemaVersion == payloadSchemaVersion,
              AgendaTime.parseInstant(publishedAt) != nil,
              let url = URL(string: payload, relativeTo: manifestURL.deletingLastPathComponent())?.absoluteURL,
              url.scheme?.lowercased() == "https",
              url.scheme == manifestURL.scheme,
              url.host == manifestURL.host else {
            throw AgendaError.invalidManifest
        }
        return url
    }
}

enum AgendaUpdateStatus: Equatable {
    case idle
    case checking
    case installing
    case upToDate
    case failed

    var message: String {
        switch self {
        case .idle: "Not checked yet"
        case .checking: "Checking…"
        case .installing: "Installing update…"
        case .upToDate: "Up to date"
        case .failed: "Couldn't update. The last validated agenda is still active."
        }
    }
}

enum AgendaDatasetSource: String {
    case bundled = "Bundled"
    case downloaded = "Downloaded"
}

final class AgendaRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var blockedURLs: Set<String> = []

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let original = task.originalRequest?.url,
              AgendaOrigin.matches(request.url, original) else {
            if let original = task.originalRequest?.url {
                lock.lock()
                blockedURLs.insert(original.absoluteString)
                lock.unlock()
            }
            task.cancel()
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func consumeBlockedRedirect(for url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return blockedURLs.remove(url.absoluteString) != nil
    }
}

private enum AgendaOrigin {
    static func matches(_ candidate: URL?, _ expected: URL) -> Bool {
        candidate?.scheme?.lowercased() == expected.scheme?.lowercased()
            && candidate?.host?.lowercased() == expected.host?.lowercased()
            && candidate?.port == expected.port
    }
}

struct AgendaClient {
    static let productionManifestURL = URL(string: "https://data.denyamsk.ru/gracia2026/agenda/manifest.json")!
    static let maximumManifestBytes = 16 * 1_024
    static let maximumPayloadBytes = 8 * 1_024 * 1_024

    let manifestURL: URL
    let session: URLSession

    static func live(manifestURL: URL = productionManifestURL) -> AgendaClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 25
        configuration.waitsForConnectivity = false
        return AgendaClient(
            manifestURL: manifestURL,
            session: URLSession(configuration: configuration, delegate: AgendaRedirectDelegate(), delegateQueue: nil)
        )
    }

    enum ManifestResponse {
        case modified(AgendaManifest, etag: String?)
        case notModified
    }

    func manifest(ifNoneMatch etag: String?) async throws -> ManifestResponse {
        var request = URLRequest(url: manifestURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await self.data(for: request, maximumBytes: Self.maximumManifestBytes)
        } catch {
            if (session.delegate as? AgendaRedirectDelegate)?.consumeBlockedRedirect(for: manifestURL) == true {
                throw AgendaError.unsafeRedirect
            }
            throw error
        }
        guard AgendaOrigin.matches(response.url, manifestURL) else { throw AgendaError.unsafeRedirect }
        if response.statusCode != 304 && (300..<400).contains(response.statusCode) { throw AgendaError.unsafeRedirect }
        if response.statusCode == 304 {
            guard etag != nil else { throw AgendaError.invalidResponse(304) }
            return .notModified
        }
        guard response.statusCode == 200 else { throw AgendaError.invalidResponse(response.statusCode) }
        return .modified(try AgendaManifest.decode(data), etag: response.value(forHTTPHeaderField: "ETag"))
    }

    func payload(from url: URL) async throws -> Data {
        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await self.data(for: URLRequest(url: url), maximumBytes: Self.maximumPayloadBytes)
        } catch {
            if (session.delegate as? AgendaRedirectDelegate)?.consumeBlockedRedirect(for: url) == true {
                throw AgendaError.unsafeRedirect
            }
            throw error
        }
        guard AgendaOrigin.matches(response.url, url) else { throw AgendaError.unsafeRedirect }
        if (300..<400).contains(response.statusCode) { throw AgendaError.unsafeRedirect }
        guard response.statusCode == 200 else { throw AgendaError.invalidResponse(response.statusCode) }
        return data
    }

    private func data(for request: URLRequest, maximumBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw AgendaError.invalidResponse(0) }
        if response.expectedContentLength > maximumBytes { throw AgendaError.bodyTooLarge }
        var data = Data()
        if response.expectedContentLength > 0 {
            data.reserveCapacity(min(Int(response.expectedContentLength), maximumBytes))
        }
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw AgendaError.bodyTooLarge }
            data.append(byte)
        }
        return (data, response)
    }
}

private struct AgendaCacheEnvelope: Codable {
    let dataVersion: Int
    let sha256: String
    let payload: Data
}

@MainActor
@Observable
final class AgendaStore {
    nonisolated static let automaticCheckInterval: TimeInterval = 8 * 60 * 60
    nonisolated static let featureEnabled: Bool = {
        #if AGENDA_REMOTE_UPDATES
        true
        #else
        false
        #endif
    }()

    let bundledCatalog: AgendaCatalog
    let bundledData: Data
    let bundledVersion: Int
    private(set) var catalog: AgendaCatalog
    private(set) var dataVersion = 1
    private(set) var source: AgendaDatasetSource = .bundled
    private(set) var status: AgendaUpdateStatus = .idle

    @ObservationIgnored private let enabled: Bool
    @ObservationIgnored private let client: AgendaClient
    @ObservationIgnored private let cacheURL: URL?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let afterWrite: () async throws -> Void
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var checkID: UUID?
    @ObservationIgnored private var manifestETag: String?

    init(
        bundle: Bundle = .main,
        bundledVersion: Int = 1,
        enabled: Bool = AgendaStore.featureEnabled,
        client: AgendaClient = .live(),
        cacheURL: URL? = nil,
        defaults: UserDefaults = .standard,
        afterWrite: @escaping () async throws -> Void = {}
    ) throws {
        let (bundledCatalog, bundledData) = try AgendaCatalog.load(bundle: bundle)
        self.bundledCatalog = bundledCatalog
        self.bundledData = bundledData
        self.bundledVersion = bundledVersion
        catalog = bundledCatalog
        dataVersion = bundledVersion
        self.enabled = enabled
        self.client = client
        self.cacheURL = enabled ? try cacheURL ?? Self.defaultCacheURL() : nil
        self.defaults = defaults
        self.afterWrite = afterWrite

        guard enabled, let cacheURL = self.cacheURL, let cache = try? Data(contentsOf: cacheURL) else { return }
        do {
            let envelope = try JSONDecoder().decode(AgendaCacheEnvelope.self, from: cache)
            guard envelope.dataVersion >= dataVersion,
                  Self.sha256(envelope.payload) == envelope.sha256 else { throw AgendaError.invalidData }
            let cached = try AgendaCatalog.decode(envelope.payload)
            try Self.validateDelta(from: bundledCatalog, to: cached)
            guard cached.hasTrustedSources(matching: bundledCatalog) else { throw AgendaError.invalidData }
            catalog = cached
            dataVersion = envelope.dataVersion
            source = .downloaded
        } catch {
            try? FileManager.default.removeItem(at: cacheURL)
        }
    }

    var isChecking: Bool { status == .checking || status == .installing }

    func checkForUpdates(force: Bool = false, now: Date = .now) async {
        guard enabled else { return }
        if let checkTask {
            await checkTask.value
            return
        }
        if !force,
           let previous = defaults.object(forKey: Self.lastAutomaticCheckKey) as? Date {
            let elapsed = now.timeIntervalSince(previous)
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
        setStatus(.checking, id: id)
        do {
            let response = try await client.manifest(ifNoneMatch: manifestETag)
            guard case .modified(let manifest, let etag) = response else {
                setStatus(.upToDate, id: id)
                return
            }
            let payloadURL = try manifest.payloadURL(relativeTo: client.manifestURL)
            guard manifest.dataVersion > dataVersion else {
                manifestETag = etag
                setStatus(.upToDate, id: id)
                return
            }
            setStatus(.installing, id: id)
            let data = try await client.payload(from: payloadURL)
            try Task.checkCancellation()
            guard data.count == manifest.size else { throw AgendaError.versionMismatch }
            let digest = Self.sha256(data)
            guard digest == manifest.sha256 else { throw AgendaError.digestMismatch }
            let candidate = try AgendaCatalog.decode(data)
            guard candidate.schemaVersion == manifest.payloadSchemaVersion,
                  candidate.hasTrustedSources(matching: bundledCatalog) else {
                throw AgendaError.versionMismatch
            }
            try Self.validateDelta(from: catalog, to: candidate)
            guard let cacheURL else { throw AgendaError.missingCacheDirectory }
            try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let envelope = AgendaCacheEnvelope(dataVersion: manifest.dataVersion, sha256: digest, payload: data)
            try JSONEncoder().encode(envelope).write(to: cacheURL, options: .atomic)
            try await afterWrite()
            try Task.checkCancellation()
            guard checkID == id else { throw CancellationError() }
            catalog = candidate
            dataVersion = manifest.dataVersion
            source = .downloaded
            manifestETag = etag
            setStatus(.upToDate, id: id)
        } catch is CancellationError {
            setStatus(.idle, id: id)
        } catch {
            setStatus(.failed, id: id)
        }
    }

    private func setStatus(_ newStatus: AgendaUpdateStatus, id: UUID) {
        guard checkID == id else { return }
        status = newStatus
    }

    nonisolated static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func validateDelta(from old: AgendaCatalog, to new: AgendaCatalog) throws {
        let oldEvents = Dictionary(uniqueKeysWithValues: old.events.map { ($0.id, $0) })
        let newEvents = Dictionary(uniqueKeysWithValues: new.events.map { ($0.id, $0) })
        let oldTombstones = Dictionary(uniqueKeysWithValues: (old.tombstones ?? []).map { ($0.id, $0) })
        let newTombstones = Dictionary(uniqueKeysWithValues: (new.tombstones ?? []).map { ($0.id, $0) })
        let missingIDs = Set(oldEvents.keys).subtracting(newEvents.keys)
        let removalLimit = min(25, max(1, oldEvents.count / 10))
        guard missingIDs.count <= removalLimit else { throw AgendaError.unsafeDelta }

        if old.schemaVersion == AgendaCatalog.forwardSchemaVersion {
            guard new.schemaVersion == AgendaCatalog.forwardSchemaVersion else { throw AgendaError.unsafeDelta }
        }
        if new.schemaVersion == AgendaCatalog.supportedSchemaVersion {
            guard missingIDs.isEmpty else { throw AgendaError.unsafeDelta }
        } else {
            guard Set(newTombstones.keys) == missingIDs.union(oldTombstones.keys) else { throw AgendaError.unsafeDelta }
        }
        for (id, prior) in oldTombstones {
            guard newTombstones[id] == prior else { throw AgendaError.unsafeDelta }
        }
        for id in missingIDs {
            let before = oldEvents[id]!
            guard let tombstone = newTombstones[id],
                  tombstone.revision > before.revision,
                  tombstone.formerTitle == before.title,
                  tombstone.formerStart == before.schedule.start,
                  tombstone.festivalDay == before.schedule.startDate.map(AgendaTime.festivalDayString),
                  tombstone.formerVenueId == before.venue.id,
                  tombstone.formerVenueName == before.venue.name else {
                throw AgendaError.unsafeDelta
            }
            let tombstoneSources = controllingSources(for: tombstone, in: new)
            guard !tombstoneSources.isEmpty,
                  tombstoneSources.contains(where: { sourceEvidenceAdvanced($0, from: old, to: new) }) else {
                throw AgendaError.unsafeDelta
            }
            if tombstone.status == .superseded {
                guard let replacementID = tombstone.replacementEventId,
                      oldEvents[replacementID] == nil,
                      let replacement = newEvents[replacementID],
                      replacement.status == .rescheduled,
                      replacement.supersedesEventId == tombstone.id,
                      !tombstoneSources.isDisjoint(with: controllingSources(for: replacement, in: new)) else {
                    throw AgendaError.unsafeDelta
                }
            }
        }
        for id in Set(oldEvents.keys).intersection(newEvents.keys) {
            let before = oldEvents[id]!
            let after = newEvents[id]!
            guard after.revision >= before.revision else { throw AgendaError.unsafeDelta }
            let changed = before.title != after.title
                || before.summaryOriginal != after.summaryOriginal
                || before.schedule != after.schedule
                || before.venue != after.venue
                || before.type != after.type
                || before.tags != after.tags
                || before.performers != after.performers
                || before.sourceIds != after.sourceIds
                || before.claims != after.claims
                || before.status != after.status
                || before.statusNote != after.statusNote
                || before.supersedesEventId != after.supersedesEventId
                || before.verification != after.verification
            if changed && after.revision <= before.revision { throw AgendaError.unsafeDelta }
            if let beforeStart = before.schedule.startDate,
               let afterStart = after.schedule.startDate,
               abs(afterStart.timeIntervalSince(beforeStart)) > 6 * 60 * 60 {
                throw AgendaError.unsafeDelta
            }
            if after.venue.coordinate.location.distance(from: before.venue.coordinate.location) > 500 {
                throw AgendaError.unsafeDelta
            }
        }
    }

    private nonisolated static let lastAutomaticCheckKey = "gracia.agenda.lastAutomaticCheck"

    private nonisolated static func controllingSources(
        for tombstone: AgendaTombstone,
        in catalog: AgendaCatalog
    ) -> Set<String> {
        let expectedStatus = tombstone.status == .superseded
            ? AgendaEventStatus.rescheduled.rawValue
            : tombstone.status.rawValue
        return Set(tombstone.claims.compactMap { claim in
            guard claim.outcome == "accepted",
                  let source = catalog.sourceByID[claim.sourceId],
                  source.authorityRank <= 2,
                  source.kind != "map-data",
                  claim.observed.title?.agendaSearchKey == tombstone.formerTitle.agendaSearchKey,
                  claim.observed.start == tombstone.formerStart,
                  claim.observed.venueName?.agendaSearchKey == tombstone.formerVenueName.agendaSearchKey,
                  claim.observed.status == expectedStatus else { return nil }
            return claim.sourceId
        })
    }

    private nonisolated static func controllingSources(
        for event: AgendaEvent,
        in catalog: AgendaCatalog
    ) -> Set<String> {
        Set(event.claims.compactMap { claim in
            guard claim.outcome == "accepted",
                  let source = catalog.sourceByID[claim.sourceId],
                  source.authorityRank <= 2,
                  source.kind != "map-data",
                  claim.observed.title?.agendaSearchKey == event.title.agendaSearchKey,
                  claim.observed.start == event.schedule.start,
                  claim.observed.venueName?.agendaSearchKey == event.venue.name.agendaSearchKey,
                  claim.observed.status == event.status.rawValue else { return nil }
            return claim.sourceId
        })
    }

    private nonisolated static func sourceEvidenceAdvanced(
        _ sourceID: String,
        from old: AgendaCatalog,
        to new: AgendaCatalog
    ) -> Bool {
        guard let before = old.sourceByID[sourceID],
              let after = new.sourceByID[sourceID],
              let beforeDate = AgendaTime.parseInstant(before.retrievedAt),
              let afterDate = AgendaTime.parseInstant(after.retrievedAt),
              afterDate > beforeDate else { return false }
        return before.contentSha256 != after.contentSha256 || before.etag != after.etag
    }

    private static func defaultCacheURL() throws -> URL {
        guard let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw AgendaError.missingCacheDirectory
        }
        return directory.appending(path: "GraciaMap/AgendaData.json")
    }
}
#endif
