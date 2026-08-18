import Foundation
import XCTest
@testable import GraciaMap

final class AgendaStoreTests: XCTestCase {
    func testExactCommittedManifestIsAcceptedByAppContract() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = repository.appending(path: "deployment/agenda/manifest.json")
        let manifest = try AgendaManifest.decode(Data(contentsOf: url))
        let payloadURL = try manifest.payloadURL(relativeTo: AgendaClient.productionManifestURL)
        XCTAssertEqual(payloadURL.absoluteString, "https://data.denyamsk.ru/gracia2026/agenda/datasets/1.json")
        XCTAssertEqual(manifest.sha256, "2d8d65b5a451707322a13b20b5e30313bf6362df8c6b4b826263137a7bf9aa36")
        XCTAssertEqual(manifest.size, 570_531)
        XCTAssertEqual(manifest.payloadSchemaVersion, AgendaCatalog.supportedSchemaVersion)
        XCTAssertEqual(manifest.minimumSupportedSchemaVersion, AgendaCatalog.supportedSchemaVersion)
        XCTAssertNotNil(AgendaTime.parseInstant(manifest.publishedAt))
        XCTAssertNil(AgendaTime.parse(manifest.publishedAt), "manifest UTC is not an event-local Madrid timestamp")
    }

    func testForwardManifestRequiresMatchingMinimumReaderSchema() throws {
        let payload = try bundledData()
        let incompatible = AgendaManifest(
            schemaVersion: 1,
            dataVersion: 2,
            payload: "datasets/2.json",
            sha256: AgendaStore.sha256(payload),
            size: payload.count,
            payloadSchemaVersion: AgendaCatalog.forwardSchemaVersion,
            minimumSupportedSchemaVersion: AgendaCatalog.supportedSchemaVersion,
            publishedAt: "2026-08-18T02:00:00Z"
        )
        XCTAssertThrowsError(try incompatible.payloadURL(relativeTo: AgendaClient.productionManifestURL))

        let compatible = AgendaManifest(
            schemaVersion: 1,
            dataVersion: 2,
            payload: "datasets/2.json",
            sha256: AgendaStore.sha256(payload),
            size: payload.count,
            payloadSchemaVersion: AgendaCatalog.forwardSchemaVersion,
            minimumSupportedSchemaVersion: AgendaCatalog.forwardSchemaVersion,
            publishedAt: "2026-08-18T02:00:00Z"
        )
        XCTAssertEqual(
            try compatible.payloadURL(relativeTo: AgendaClient.productionManifestURL).lastPathComponent,
            "2.json"
        )
    }

    @MainActor
    func testSuccessfulUpdateAtomicCacheRelaunchAndLastKnownGood() async throws {
        let cache = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let transport = AgendaTestTransport()
        let payload = try bundledData()
        let manifest = manifestData(version: 2, payload: payload)
        transport.install { request in
            request.url?.lastPathComponent == "manifest.json" ? .http(200, manifest) : .http(200, payload)
        }
        let store = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.dataVersion, 2)
        XCTAssertEqual(store.catalog.events.count, 300)
        XCTAssertEqual(store.source, .downloaded)
        XCTAssertEqual(store.status, .upToDate)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.path))

        transport.install { _ in .failure(.notConnectedToInternet) }
        let relaunched = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
        XCTAssertEqual(relaunched.dataVersion, 2)
        XCTAssertEqual(relaunched.source, .downloaded)
        await relaunched.checkForUpdates(force: true)
        XCTAssertEqual(relaunched.status, .failed)
        XCTAssertEqual(relaunched.dataVersion, 2)
    }

    @MainActor
    func testPointerRollbackCannotDowngradeCachedClientAndForwardCorrectionRecovers() async throws {
        let cache = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let payload = try bundledData()
        let transport = AgendaTestTransport()
        var manifestVersion = 2
        transport.install { request in
            request.url?.lastPathComponent == "manifest.json"
                ? .http(200, self.manifestData(version: manifestVersion, payload: payload))
                : .http(200, payload)
        }
        let store = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.dataVersion, 2)

        manifestVersion = 1
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.dataVersion, 2, "a pointer rollback protects only clients that did not cache v2")

        manifestVersion = 3
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.dataVersion, 3, "affected clients recover only through a reviewed forward version")
    }

    @MainActor
    func testCorruptCacheFallsBackAndCanRecover() async throws {
        let cache = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let transport = AgendaTestTransport()
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("corrupt".utf8).write(to: cache)
        let payload = try bundledData()
        transport.install { request in
            request.url?.lastPathComponent == "manifest.json"
                ? .http(200, self.manifestData(version: 2, payload: payload))
                : .http(200, payload)
        }
        let store = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
        XCTAssertEqual(store.source, .bundled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        await store.checkForUpdates(force: true)
        XCTAssertEqual(store.dataVersion, 2)
    }

    @MainActor
    func testMalformedOfflineTimeout404500DigestSizeAndPartialFailureNeverReplaceGoodData() async throws {
        let valid = try bundledData()
        let malformed = Data(valid.prefix(valid.count / 2))
        let cases: [(String, AgendaMockURLProtocol.Stub, AgendaMockURLProtocol.Stub)] = [
            ("offline", .failure(.notConnectedToInternet), .http(200, valid)),
            ("timeout", .failure(.timedOut), .http(200, valid)),
            ("manifest 404", .http(404), .http(200, valid)),
            ("manifest 500", .http(500), .http(200, valid)),
            ("malformed", .http(200, manifestData(version: 2, payload: malformed)), .http(200, malformed)),
            ("digest mismatch", .http(200, manifestData(version: 2, payload: valid, digest: String(repeating: "0", count: 64))), .http(200, valid)),
            ("size mismatch", .http(200, manifestData(version: 2, payload: valid, size: valid.count + 1)), .http(200, valid)),
            ("mid-download termination", .http(200, manifestData(version: 2, payload: valid)), .partialFailure(Data(valid.prefix(100)), .networkConnectionLost))
        ]
        for (name, manifest, payload) in cases {
            let cache = temporaryCacheURL()
            let transport = AgendaTestTransport()
            defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
            transport.install { request in
                request.url?.lastPathComponent == "manifest.json" ? manifest : payload
            }
            let store = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
            await store.checkForUpdates(force: true)
            XCTAssertEqual(store.dataVersion, 1, name)
            XCTAssertEqual(store.source, .bundled, name)
            XCTAssertEqual(store.status, .failed, name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path), name)
        }
    }

    @MainActor
    func test304RequiresETagAndSkipsPayload() async throws {
        let cache = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let transport = AgendaTestTransport()
        let payload = try bundledData()
        let manifest = manifestData(version: 1, payload: payload)
        var request = 0
        transport.install { urlRequest in
            request += 1
            if request == 1 {
                XCTAssertNil(urlRequest.value(forHTTPHeaderField: "If-None-Match"))
                return .http(200, manifest, headers: ["ETag": "\"agenda-v1\""])
            }
            XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "If-None-Match"), "\"agenda-v1\"")
            return .http(304)
        }
        let store = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
        await store.checkForUpdates(force: true)
        await store.checkForUpdates(force: true)
        XCTAssertEqual(transport.requestCount, 2)
        XCTAssertEqual(store.status, .upToDate)

        let coldTransport = AgendaTestTransport()
        coldTransport.install { _ in .http(304) }
        let cold = try AgendaStore(enabled: true, client: coldTransport.client, cacheURL: temporaryCacheURL())
        await cold.checkForUpdates(force: true)
        XCTAssertEqual(cold.status, .failed)
    }

    @MainActor
    func testConcurrentChecksCoalesceAndEightHourThrottleManualBypasses() async throws {
        let cache = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let suite = "AgendaStoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let payload = try bundledData()
        let manifest = manifestData(version: 1, payload: payload)
        let transport = AgendaTestTransport()
        transport.install { _ in .http(200, manifest, delay: 0.1, headers: ["ETag": "\"agenda-v1\""]) }
        let store = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache, defaults: defaults)

        let checks = (0..<12).map { _ in Task { await store.checkForUpdates(force: true) } }
        for check in checks { await check.value }
        XCTAssertEqual(transport.requestCount, 1)

        transport.install { _ in .http(200, manifest) }
        let start = Date(timeIntervalSince1970: 1_787_000_000)
        await store.checkForUpdates(now: start)
        await store.checkForUpdates(now: start.addingTimeInterval(60 * 60))
        XCTAssertEqual(transport.requestCount, 1)
        await store.checkForUpdates(force: true, now: start.addingTimeInterval(2 * 60 * 60))
        XCTAssertEqual(transport.requestCount, 2)
        await store.checkForUpdates(now: start.addingTimeInterval(AgendaStore.automaticCheckInterval))
        XCTAssertEqual(transport.requestCount, 3)
    }

    func testManifestTrustAndDeclaredStreamedSizeLimits() async throws {
        let payload = try bundledData()
        let valid = manifestData(version: 1, payload: payload)
        let transport = AgendaTestTransport()
        let client = transport.client

        transport.install { _ in
            .http(200, valid, headers: ["Content-Length": "\(AgendaClient.maximumManifestBytes + 1)"])
        }
        do {
            _ = try await client.manifest(ifNoneMatch: nil)
            XCTFail("declared oversized manifest must fail")
        } catch AgendaError.bodyTooLarge {
        }

        transport.install { _ in
            .http(200, Data(repeating: 0x20, count: AgendaClient.maximumPayloadBytes + 1))
        }
        do {
            _ = try await client.payload(from: transport.url("datasets/2.json"))
            XCTFail("streamed oversized payload must fail")
        } catch AgendaError.bodyTooLarge {
        }

        let unsafe = AgendaManifest(
            schemaVersion: 1,
            dataVersion: 2,
            payload: "https://evil.example/2.json",
            sha256: AgendaStore.sha256(payload),
            size: payload.count,
            payloadSchemaVersion: "1.0.0",
            minimumSupportedSchemaVersion: "1.0.0",
            publishedAt: "2026-08-18T02:00:00+02:00"
        )
        XCTAssertThrowsError(try unsafe.payloadURL(relativeTo: URL(string: "https://updates.example/gracia2026/agenda/manifest.json")!))
    }

    func testCrossOriginFinalResponsesAreRejected() async throws {
        let payload = try bundledData()
        let transport = AgendaTestTransport()
        let client = transport.client
        transport.install { _ in
            .http(
                200,
                self.manifestData(version: 1, payload: payload),
                responseURL: URL(string: "https://evil.example/manifest.json")!
            )
        }
        do {
            _ = try await client.manifest(ifNoneMatch: nil)
            XCTFail("cross-origin manifest response must fail")
        } catch AgendaError.unsafeRedirect {
        }

        transport.install { _ in
            .http(
                200,
                payload,
                responseURL: URL(string: "https://evil.example/datasets/1.json")!
            )
        }
        do {
            _ = try await client.payload(from: transport.url("datasets/1.json"))
            XCTFail("cross-origin payload response must fail")
        } catch AgendaError.unsafeRedirect {
        }
    }

    func testCrossOriginRedirectIsRefusedBeforeEvilOriginRequest() async throws {
        let transport = AgendaTestTransport()
        let evilManifest = URL(string: "https://evil.example/manifest.json")!
        let clock = ContinuousClock()
        let started = clock.now
        transport.install { _ in
            .redirect(evilManifest)
        }
        do {
            _ = try await transport.client.manifest(ifNoneMatch: nil)
            XCTFail("cross-origin redirect must fail")
        } catch AgendaError.unsafeRedirect {
        }
        XCTAssertEqual(AgendaMockURLProtocol.requestCount(for: "evil.example"), 0)

        let evilPayload = URL(string: "https://evil.example/datasets/1.json")!
        transport.install { _ in
            .redirect(evilPayload)
        }
        do {
            _ = try await transport.client.payload(from: transport.url("datasets/1.json"))
            XCTFail("cross-origin redirect must fail")
        } catch AgendaError.unsafeRedirect {
        }
        XCTAssertEqual(AgendaMockURLProtocol.requestCount(for: "evil.example"), 0)
        XCTAssertLessThan(started.duration(to: clock.now), .seconds(2))
    }

    @MainActor
    func testCancelAfterAtomicWritePromotesOnlyOnRelaunch() async throws {
        let cache = temporaryCacheURL()
        defer { try? FileManager.default.removeItem(at: cache.deletingLastPathComponent()) }
        let payload = try bundledData()
        let manifest = manifestData(version: 2, payload: payload)
        let wrote = expectation(description: "atomic agenda write")
        let transport = AgendaTestTransport()
        transport.install { request in
            request.url?.lastPathComponent == "manifest.json" ? .http(200, manifest) : .http(200, payload)
        }
        let store = try AgendaStore(
            enabled: true,
            client: transport.client,
            cacheURL: cache,
            afterWrite: {
                wrote.fulfill()
                try await Task.sleep(for: .seconds(5))
            }
        )
        let check = Task { await store.checkForUpdates(force: true) }
        await fulfillment(of: [wrote], timeout: 2)
        store.cancelCheck()
        await check.value
        XCTAssertEqual(store.dataVersion, 1)
        let relaunched = try AgendaStore(enabled: true, client: transport.client, cacheURL: cache)
        XCTAssertEqual(relaunched.dataVersion, 2)
    }

    private func bundledData() throws -> Data {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    private func manifestData(
        version: Int,
        payload: Data,
        digest: String? = nil,
        size: Int? = nil
    ) -> Data {
        try! JSONEncoder().encode(AgendaManifest(
            schemaVersion: 1,
            dataVersion: version,
            payload: "datasets/\(version).json",
            sha256: digest ?? AgendaStore.sha256(payload),
            size: size ?? payload.count,
            payloadSchemaVersion: "1.0.0",
            minimumSupportedSchemaVersion: "1.0.0",
            publishedAt: "2026-08-18T02:00:00+02:00"
        ))
    }

    private func temporaryCacheURL() -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: "AgendaStoreTests-\(UUID().uuidString)")
            .appending(path: "AgendaData.json")
    }
}

private final class AgendaTestTransport {
    let host = "agenda-\(UUID().uuidString.lowercased()).example"

    var client: AgendaClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AgendaMockURLProtocol.self]
        return AgendaClient(
            manifestURL: url("manifest.json"),
            session: URLSession(configuration: configuration, delegate: AgendaRedirectDelegate(), delegateQueue: nil)
        )
    }

    var requestCount: Int { AgendaMockURLProtocol.requestCount(for: host) }

    func install(_ handler: @escaping (URLRequest) -> AgendaMockURLProtocol.Stub) {
        AgendaMockURLProtocol.install(host: host, handler)
    }

    func url(_ path: String) -> URL {
        URL(string: "https://\(host)/gracia2026/agenda/\(path)")!
    }
}

private final class AgendaMockURLProtocol: URLProtocol {
    struct Stub {
        let status: Int?
        let data: Data
        let error: URLError?
        let delay: TimeInterval
        let headers: [String: String]
        let responseURL: URL?
        let redirectURL: URL?

        static func http(
            _ status: Int,
            _ data: Data = Data(),
            delay: TimeInterval = 0,
            headers: [String: String] = [:],
            responseURL: URL? = nil
        ) -> Stub {
            Stub(status: status, data: data, error: nil, delay: delay, headers: headers, responseURL: responseURL, redirectURL: nil)
        }

        static func redirect(_ url: URL) -> Stub {
            Stub(status: nil, data: Data(), error: nil, delay: 0, headers: [:], responseURL: nil, redirectURL: url)
        }

        static func failure(_ code: URLError.Code) -> Stub {
            Stub(status: nil, data: Data(), error: URLError(code), delay: 0, headers: [:], responseURL: nil, redirectURL: nil)
        }

        static func partialFailure(_ data: Data, _ code: URLError.Code) -> Stub {
            Stub(status: 200, data: data, error: URLError(code), delay: 0, headers: [:], responseURL: nil, redirectURL: nil)
        }
    }

    private static let lock = NSLock()
    private static var handlers: [String: (URLRequest) -> Stub] = [:]
    private static var requestCounts: [String: Int] = [:]
    private var work: DispatchWorkItem?

    static func install(host: String, _ handler: @escaping (URLRequest) -> Stub) {
        lock.lock()
        handlers[host] = handler
        requestCounts[host] = 0
        lock.unlock()
    }

    static func requestCount(for host: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return requestCounts[host, default: 0]
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        let host = request.url?.host ?? ""
        let handler = Self.handlers[host]
        Self.requestCounts[host, default: 0] += 1
        Self.lock.unlock()
        guard let stub = handler?(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        if let redirectURL = stub.redirectURL {
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 302,
                httpVersion: "HTTP/1.1",
                headerFields: ["Location": redirectURL.absoluteString]
            )!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: redirectURL), redirectResponse: response)
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let status = stub.status,
               let response = HTTPURLResponse(url: stub.responseURL ?? request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: stub.headers) {
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if !stub.data.isEmpty { client?.urlProtocol(self, didLoad: stub.data) }
            if let error = stub.error {
                client?.urlProtocol(self, didFailWithError: error)
            } else {
                client?.urlProtocolDidFinishLoading(self)
            }
        }
        work = item
        if stub.delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + stub.delay, execute: item)
        } else {
            item.perform()
        }
    }

    override func stopLoading() {
        work?.cancel()
    }
}
