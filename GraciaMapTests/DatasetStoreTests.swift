import Foundation
import XCTest
@testable import GraciaMap

final class DatasetStoreTests: XCTestCase {
    @MainActor
    func testSuccessfulUpdateColdRelaunchAndLastKnownGoodRollback() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let payload = try catalogData(version: 2)
        let manifest = manifestData(version: 2, payload: payload)

        MockURLProtocol.install { request in
            request.url?.lastPathComponent == "manifest.json"
                ? .http(200, manifest)
                : .http(200, payload)
        }
        let store = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
        XCTAssertEqual(store.catalog.dataVersion, 1)
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.catalog.dataVersion, 2)
        XCTAssertEqual(store.source, .downloaded)
        XCTAssertEqual(store.status, .upToDate)
        XCTAssertEqual(try Data(contentsOf: cacheURL), payload)

        MockURLProtocol.install { _ in .failure(.notConnectedToInternet) }
        let relaunched = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
        XCTAssertEqual(relaunched.catalog.dataVersion, 2)
        XCTAssertEqual(relaunched.source, .downloaded)
        await relaunched.checkForUpdates(force: true)
        XCTAssertEqual(relaunched.status, .failed)
        XCTAssertEqual(relaunched.catalog.dataVersion, 2, "network failure must retain last-known-good")

        MockURLProtocol.install { _ in .http(500) }
        await relaunched.checkForUpdates(force: true)
        XCTAssertEqual(relaunched.catalog.dataVersion, 2, "server failure must retain last-known-good")
    }

    @MainActor
    func testCorruptCacheFallsBackToBundleAndCanRecover() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: cacheURL)

        let payload = try catalogData(version: 2)
        let manifest = manifestData(version: 2, payload: payload)
        MockURLProtocol.install { request in
            request.url?.lastPathComponent == "manifest.json"
                ? .http(200, manifest)
                : .http(200, payload)
        }
        let store = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
        XCTAssertEqual(store.catalog.dataVersion, 1)
        XCTAssertEqual(store.source, .bundled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path))
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.catalog.dataVersion, 2)
    }

    @MainActor
    func testChaosNeverReplacesBundledData() async throws {
        let validV2 = try catalogData(version: 2)
        let unknownSchema = try catalogData(version: 2, schemaVersion: 2)
        let partialCatalog = try catalogData(version: 2) { json in
            var places = json["places"] as! [[String: Any]]
            places.removeLast()
            json["places"] = places
        }
        let truncated = Data(validV2.prefix(validV2.count / 2))

        let cases: [(String, MockURLProtocol.Stub, MockURLProtocol.Stub)] = [
            ("offline", .failure(.notConnectedToInternet), .http(200, validV2)),
            ("timeout", .failure(.timedOut), .http(200, validV2)),
            ("manifest 404", .http(404), .http(200, validV2)),
            ("manifest 500", .http(500), .http(200, validV2)),
            ("truncated payload", .http(200, manifestData(version: 2, payload: truncated)), .http(200, truncated)),
            ("partial payload", .http(200, manifestData(version: 2, payload: partialCatalog)), .http(200, partialCatalog)),
            ("unknown payload schema", .http(200, manifestData(version: 2, payload: unknownSchema)), .http(200, unknownSchema)),
            ("digest mismatch", .http(200, manifestData(version: 2, payload: validV2, digest: String(repeating: "0", count: 64))), .http(200, validV2)),
            ("mid-download termination", .http(200, manifestData(version: 2, payload: validV2)), .partialFailure(Data(validV2.prefix(100)), .networkConnectionLost))
        ]

        for (name, manifest, payload) in cases {
            let cacheURL = temporaryCacheURL()
            defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
            MockURLProtocol.install { request in
                request.url?.lastPathComponent == "manifest.json" ? manifest : payload
            }
            let store = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
            await store.checkForUpdates(force: true)
            XCTAssertEqual(store.catalog.dataVersion, 1, name)
            XCTAssertEqual(store.source, .bundled, name)
            XCTAssertEqual(store.status, .failed, name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cacheURL.path), name)
        }
    }

    @MainActor
    func testUnchangedDowngradeUnknownManifestAnd304SkipPayload() async throws {
        let manifestCases: [(String, MockURLProtocol.Stub, DatasetUpdateStatus)] = [
            ("unchanged", .http(200, manifestData(version: 1, payload: try catalogData(version: 1))), .upToDate),
            ("unknown schema", .http(200, manifestData(version: 2, schemaVersion: 2, payload: try catalogData(version: 2))), .failed),
            ("unsolicited not modified", .http(304), .failed)
        ]

        for (name, manifest, expectedStatus) in manifestCases {
            let cacheURL = temporaryCacheURL()
            defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
            var payloadRequests = 0
            MockURLProtocol.install { request in
                if request.url?.lastPathComponent == "manifest.json" { return manifest }
                payloadRequests += 1
                return .http(500)
            }
            let store = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
            await store.checkForUpdates(force: true)
            XCTAssertEqual(store.catalog.dataVersion, 1, name)
            XCTAssertEqual(store.status, expectedStatus, name)
            XCTAssertEqual(payloadRequests, 0, name)
        }

        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let v2 = try catalogData(version: 2)
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try v2.write(to: cacheURL)
        var payloadRequests = 0
        MockURLProtocol.install { request in
            if request.url?.lastPathComponent == "manifest.json" {
                let v1 = try! self.catalogData(version: 1)
                return .http(200, self.manifestData(version: 1, payload: v1))
            }
            payloadRequests += 1
            return .http(500)
        }
        let downloaded = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
        await downloaded.checkForUpdates(force: true)
        XCTAssertEqual(downloaded.catalog.dataVersion, 2, "downgrade must retain last-known-good")
        XCTAssertEqual(downloaded.status, .upToDate)
        XCTAssertEqual(payloadRequests, 0)
    }

    @MainActor
    func testETagIsSentAnd304IsOnlyUsedAfterA200Manifest() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let payload = try catalogData(version: 1)
        let manifest = manifestData(version: 1, payload: payload)
        var requests = 0
        MockURLProtocol.install { request in
            requests += 1
            if requests == 1 {
                XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
                return .http(200, manifest, headers: ["ETag": "\"manifest-v1\""])
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"manifest-v1\"")
            return .http(304)
        }
        let store = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
        await store.checkForUpdates(force: true)
        await store.checkForUpdates(force: true)
        XCTAssertEqual(requests, 2)
        XCTAssertEqual(store.status, .upToDate)
    }

    @MainActor
    func testCancellationAfterAtomicWritePromotesOnlyOnNextLaunch() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let payload = try catalogData(version: 2)
        let manifest = manifestData(version: 2, payload: payload)
        let wrote = expectation(description: "atomic write finished")
        MockURLProtocol.install { request in
            request.url?.lastPathComponent == "manifest.json"
                ? .http(200, manifest)
                : .http(200, payload)
        }
        let store = try DatasetStore(
            enabled: true,
            client: testClient(),
            cacheURL: cacheURL,
            afterWrite: {
                wrote.fulfill()
                try await Task.sleep(nanoseconds: 5_000_000_000)
            }
        )
        let check = Task { await store.checkForUpdates(force: true) }
        await fulfillment(of: [wrote], timeout: 2)
        store.cancelCheck()
        await check.value

        XCTAssertEqual(store.catalog.dataVersion, 1)
        XCTAssertEqual(try FestivalCatalog.decode(Data(contentsOf: cacheURL)).dataVersion, 2)
        let relaunched = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)
        XCTAssertEqual(relaunched.catalog.dataVersion, 2)
        XCTAssertEqual(relaunched.source, .downloaded)
    }

    func testRemoteTrustBoundaryRejectsUnsafeCatalogs() throws {
        let mutations: [(String, (inout [String: Any]) -> Void)] = [
            ("out-of-Gràcia geometry", { json in
                var places = json["places"] as! [[String: Any]]
                var entrance = places[0]["entrance"] as! [String: Any]
                entrance["latitude"] = 0
                places[0]["entrance"] = entrance
                json["places"] = places
            }),
            ("unsafe source URL", { $0["sourceURL"] = "http://example.com/catalog" }),
            ("unsafe place URL", { json in
                var places = json["places"] as! [[String: Any]]
                places[0]["officialURL"] = "javascript:alert(1)"
                json["places"] = places
            }),
            ("entrance-count drift", { json in
                var places = json["places"] as! [[String: Any]]
                let index = places.firstIndex { ($0["hasOfficialEntrance"] as? Bool) == true }!
                places[index]["hasOfficialEntrance"] = false
                json["places"] = places
            })
        ]

        for (name, mutation) in mutations {
            let data = try catalogData(version: 2, mutate: mutation)
            XCTAssertThrowsError(try FestivalCatalog.decode(data), name)
        }
    }

    func testRemoteTrustBoundaryRejectsReferenceAndAttributionRewrites() throws {
        let bundled = try FestivalCatalog.load(bundle: .main)
        let mutations: [(String, (inout [String: Any]) -> Void)] = [
            ("catalog coverage host", { $0["sourceURL"] = "https://example.com/not-beteve" }),
            ("official page host", { json in
                var places = json["places"] as! [[String: Any]]
                places[0]["officialURL"] = "https://example.com/not-official"
                json["places"] = places
            }),
            ("community page host", { json in
                var places = json["places"] as! [[String: Any]]
                let index = places.firstIndex { $0["communityURL"] != nil }!
                places[index]["communityURL"] = "https://example.com/not-reddit"
                json["places"] = places
            }),
            ("bundled photo attribution", { json in
                var places = json["places"] as! [[String: Any]]
                let index = places.firstIndex { $0["photos"] != nil }!
                var photos = places[index]["photos"] as! [[String: Any]]
                photos[0]["author"] = "Someone else"
                photos[0]["licenseURL"] = "https://example.com/fake-license"
                places[index]["photos"] = photos
                json["places"] = places
            })
        ]

        for (name, mutation) in mutations {
            let candidate = try FestivalCatalog.decode(catalogData(version: 2, mutate: mutation))
            XCTAssertFalse(candidate.hasTrustedReferences(matching: bundled), name)
        }
    }

    func testResponseSizeCeilingsRejectDeclaredAndStreamingBodies() async throws {
        let client = testClient()
        let validManifest = manifestData(version: 1, payload: try catalogData(version: 1))

        MockURLProtocol.install { _ in
            .http(
                200,
                validManifest,
                headers: ["Content-Length": "\(DatasetClient.maximumManifestBytes + 1)"]
            )
        }
        do {
            _ = try await client.manifest(ifNoneMatch: nil)
            XCTFail("declared oversized manifest must fail")
        } catch DatasetError.bodyTooLarge {
        }

        let oversizedPayload = Data(repeating: 0x20, count: DatasetClient.maximumPayloadBytes + 1)
        MockURLProtocol.install { _ in .http(200, oversizedPayload) }
        do {
            _ = try await client.payload(from: URL(string: "https://updates.example/gracia2026/datasets/2.json")!)
            XCTFail("streaming oversized payload must fail")
        } catch DatasetError.bodyTooLarge {
        }
    }

    @MainActor
    func testConcurrentChecksAndRepeatedForegroundingCoalesce() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let payload = try catalogData(version: 1)
        let manifest = manifestData(version: 1, payload: payload)
        MockURLProtocol.install { _ in
            .http(200, manifest, delay: 0.15, headers: ["ETag": "\"manifest-v1\""])
        }
        let store = try DatasetStore(enabled: true, client: testClient(), cacheURL: cacheURL)

        let checks = (0..<12).map { _ in Task { await store.checkForUpdates(force: true) } }
        for check in checks { await check.value }

        XCTAssertEqual(MockURLProtocol.requestCount, 1)
        XCTAssertEqual(store.status, .upToDate)
        XCTAssertEqual(store.catalog.dataVersion, 1)
    }

    @MainActor
    func testCancelThenImmediateRestartCannotClobberNewCheck() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let payload = try catalogData(version: 2)
        let manifest = manifestData(version: 2, payload: payload)
        let firstWrite = expectation(description: "first atomic write")
        var writeCount = 0

        MockURLProtocol.install { request in
            request.url?.lastPathComponent == "manifest.json"
                ? .http(200, manifest)
                : .http(200, payload)
        }
        let store = try DatasetStore(
            enabled: true,
            client: testClient(),
            cacheURL: cacheURL,
            afterWrite: {
                writeCount += 1
                if writeCount == 1 {
                    firstWrite.fulfill()
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
        )

        let oldCheck = Task { await store.checkForUpdates(force: true) }
        await fulfillment(of: [firstWrite], timeout: 2)
        store.cancelCheck()
        let newCheck = Task { await store.checkForUpdates(force: true) }
        await newCheck.value
        await oldCheck.value

        XCTAssertEqual(store.catalog.dataVersion, 2)
        XCTAssertEqual(store.source, .downloaded)
        XCTAssertEqual(store.status, .upToDate)
        XCTAssertEqual(writeCount, 2)
    }

    @MainActor
    func testAutomaticChecksThrottleForEightHoursAndManualBypasses() async throws {
        let cacheURL = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cacheURL.deletingLastPathComponent()) }
        let suiteName = "DatasetStoreTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let payload = try catalogData(version: 1)
        let manifest = manifestData(version: 1, payload: payload)
        MockURLProtocol.install { _ in
            .http(200, manifest, headers: ["ETag": "\"manifest-v1\""])
        }
        let store = try DatasetStore(
            enabled: true,
            client: testClient(),
            cacheURL: cacheURL,
            defaults: defaults
        )
        let start = Date(timeIntervalSince1970: 1_787_000_000)

        await store.checkForUpdates(now: start)
        await store.checkForUpdates(now: start.addingTimeInterval(60 * 60))
        XCTAssertEqual(MockURLProtocol.requestCount, 1)

        await store.checkForUpdates(force: true, now: start.addingTimeInterval(2 * 60 * 60))
        XCTAssertEqual(MockURLProtocol.requestCount, 2)

        await store.checkForUpdates(now: start.addingTimeInterval(DatasetStore.automaticCheckInterval))
        XCTAssertEqual(MockURLProtocol.requestCount, 3)
    }

    private func testClient() -> DatasetClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return DatasetClient(
            manifestURL: URL(string: "https://updates.example/gracia2026/manifest.json")!,
            session: URLSession(configuration: configuration)
        )
    }

    private func temporaryCacheURL() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "GraciaMapTests-\(UUID().uuidString)")
            .appending(path: "FestivalData.json")
    }

    private func catalogData(
        version: Int,
        schemaVersion: Int = 1,
        mutate: ((inout [String: Any]) -> Void)? = nil
    ) throws -> Data {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "FestivalData", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["schemaVersion"] = schemaVersion
        json["dataVersion"] = version
        mutate?(&json)
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
    }

    private func manifestData(
        version: Int,
        schemaVersion: Int = 1,
        payload: Data,
        digest: String? = nil
    ) -> Data {
        try! JSONEncoder().encode(DatasetManifest(
            schemaVersion: schemaVersion,
            dataVersion: version,
            payload: "datasets/\(version).json",
            sha256: digest ?? DatasetStore.sha256(payload)
        ))
    }
}

private final class MockURLProtocol: URLProtocol {
    struct Stub {
        let status: Int?
        let data: Data
        let error: URLError?
        let partial: Bool
        let delay: TimeInterval

        let headers: [String: String]

        static func http(
            _ status: Int,
            _ data: Data = Data(),
            delay: TimeInterval = 0,
            headers: [String: String] = [:]
        ) -> Stub {
            Stub(status: status, data: data, error: nil, partial: false, delay: delay, headers: headers)
        }

        static func failure(_ code: URLError.Code) -> Stub {
            Stub(status: nil, data: Data(), error: URLError(code), partial: false, delay: 0, headers: [:])
        }

        static func partialFailure(_ data: Data, _ code: URLError.Code) -> Stub {
            Stub(status: 200, data: data, error: URLError(code), partial: true, delay: 0, headers: [:])
        }
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> Stub)?
    private(set) static var requestCount = 0
    private var workItem: DispatchWorkItem?

    static func install(_ handler: @escaping (URLRequest) -> Stub) {
        lock.lock()
        self.handler = handler
        requestCount = 0
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handler
        Self.requestCount += 1
        Self.lock.unlock()
        guard let stub = handler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let status = stub.status,
               let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: stub.headers) {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if !stub.data.isEmpty { client?.urlProtocol(self, didLoad: stub.data) }
            if let error = stub.error {
                client?.urlProtocol(self, didFailWithError: error)
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        }
        workItem = work
        if stub.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + stub.delay, execute: work)
        } else {
            work.perform()
        }
    }

    override func stopLoading() {
        workItem?.cancel()
    }
}
