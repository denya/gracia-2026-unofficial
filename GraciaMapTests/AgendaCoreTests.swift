import CryptoKit
import CoreLocation
import XCTest
@testable import GraciaMap

final class AgendaCoreTests: XCTestCase {
    func testBundledCatalogCountsDigestSourcesAndEnums() throws {
        let (catalog, data) = try AgendaCatalog.load()
        XCTAssertEqual(catalog.events.count, 300)
        XCTAssertEqual(catalog.sources.count, 38)
        XCTAssertEqual(catalog.events.filter { $0.verification.status == .verified }.count, 34)
        XCTAssertEqual(catalog.events.filter { $0.verification.status == .provisional }.count, 266)
        XCTAssertEqual(catalog.events.filter { $0.venue.placeId != nil }.count, 98)
        XCTAssertEqual(
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            "2d8d65b5a451707322a13b20b5e30313bf6362df8c6b4b826263137a7bf9aa36"
        )
        XCTAssertTrue(catalog.events.allSatisfy { !$0.sourceIds.isEmpty })
        XCTAssertTrue(catalog.sources.allSatisfy { $0.url.scheme == "https" })
        XCTAssertEqual(catalog.venueByID.count, Set(catalog.events.map(\.venue.id)).count)
    }

    func testPhaseBoundariesAndExactHonestCopy() throws {
        let catalog = try AgendaCatalog.load().0
        let known = try XCTUnwrap(catalog.events.first {
            $0.schedule.endDate != nil && $0.verification.status == .provisional
        })
        let start = try XCTUnwrap(known.schedule.startDate)
        let end = try XCTUnwrap(known.schedule.endDate)
        XCTAssertEqual(known.phase(at: start.addingTimeInterval(-1)), .upcoming)
        XCTAssertEqual(known.phase(at: start), .happening)
        XCTAssertEqual(known.phaseTitle(at: start), "Scheduled now · provisional")
        XCTAssertEqual(known.phase(at: end.addingTimeInterval(-1)), .happening)
        XCTAssertEqual(known.phase(at: end), .passed)

        let unknown = try XCTUnwrap(catalog.events.first {
            $0.schedule.endStatus == .unknown && $0.verification.status == .provisional
        })
        let unknownStart = try XCTUnwrap(unknown.schedule.startDate)
        XCTAssertEqual(unknown.phase(at: unknownStart), .started)
        XCTAssertEqual(unknown.phaseTitle(at: unknownStart), "Started at \(AgendaTime.time(unknownStart))")
        let cutoff = AgendaTime.unknownEndCutoff(after: unknownStart)
        XCTAssertEqual(unknown.phase(at: cutoff.addingTimeInterval(-1)), .started)
        XCTAssertEqual(unknown.phase(at: cutoff), .passed)

        let soumeya = try XCTUnwrap(catalog.events.first { $0.id.contains("soumeya") })
        XCTAssertEqual(
            soumeya.phase(at: try XCTUnwrap(AgendaTime.parse("2026-08-19T05:59:59+02:00"))),
            .started
        )
        XCTAssertEqual(
            soumeya.phase(at: try XCTUnwrap(AgendaTime.parse("2026-08-19T06:00:00+02:00"))),
            .passed
        )
    }

    func testSixAMFestivalDayAndDSTValidation() throws {
        let midnight = try XCTUnwrap(AgendaTime.parse("2026-08-19T00:00:00+02:00"))
        XCTAssertEqual(AgendaTime.festivalDayString(for: midnight), "2026-08-18")
        let before = try XCTUnwrap(AgendaTime.parse("2026-08-19T05:59:59+02:00"))
        let at = try XCTUnwrap(AgendaTime.parse("2026-08-19T06:00:00+02:00"))
        XCTAssertEqual(AgendaTime.festivalDayString(for: before), "2026-08-18")
        XCTAssertEqual(AgendaTime.festivalDayString(for: at), "2026-08-19")

        XCTAssertNil(AgendaTime.parse("2026-03-29T02:30:00+01:00"), "nonexistent Madrid wall time must fail")
        XCTAssertNotNil(AgendaTime.parse("2026-10-25T02:30:00+02:00"))
        XCTAssertNotNil(AgendaTime.parse("2026-10-25T02:30:00+01:00"))
        XCTAssertNil(AgendaTime.parse("2026-08-18T12:00:00+00:00"), "wrong summer offset must fail")
    }

    @MainActor
    func testAccentTagSearchANDFiltersAndPresentationEquivalence() throws {
        let catalog = try AgendaCatalog.load().0
        XCTAssertTrue(catalog.events.contains { $0.matches("gracia") && $0.title.contains("Gràcia") })
        XCTAssertTrue(catalog.events.contains { $0.matches("rock") && $0.tags.contains("rock") })
        XCTAssertFalse(catalog.events.contains { $0.matches("jazz") }, "no jazz taxonomy may be invented without source-backed text")

        let defaults = try testDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuite(defaults)) }
        let state = AgendaState(defaults: defaults)
        state.selectDay("2026-08-18")
        state.searchText = "rumba"
        state.toggleType(.music)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-18T20:00:00+02:00"))
        let all = state.filteredEvents(in: catalog, now: now, location: nil)
        XCTAssertFalse(all.isEmpty)
        XCTAssertTrue(all.allSatisfy { $0.type == .music && $0.matches("rumba") })

        state.toggleFavorite(all[0].id)
        state.scope = .favorites
        let favorites = state.filteredEvents(in: catalog, now: now, location: nil)
        XCTAssertEqual(favorites.map(\.id), [all[0].id])
        for presentation in AgendaPresentation.allCases {
            state.presentation = presentation
            XCTAssertEqual(state.filteredEvents(in: catalog, now: now, location: nil).map(\.id), favorites.map(\.id))
        }
        state.scope = .nearby
        XCTAssertTrue(state.filteredEvents(in: catalog, now: now, location: nil).isEmpty)
    }

    @MainActor
    func testRestorationFavoritesTombstoneReconciliationAndSelectedTab() throws {
        let suite = "AgendaCoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = try AgendaCatalog.load().0
        let id = try XCTUnwrap(catalog.events.first?.id)

        var state = AgendaState(defaults: defaults)
        state.selectDay("2026-08-18")
        state.presentation = .calendar
        state.grouping = .location
        state.searchText = "rock"
        state.scope = .favorites
        state.toggleType(.music)
        state.toggleFavorite(id)
        state.toggleFavorite("fmg26-20260818-1200-missing-tombstone")
        state.selectedEventID = id
        state.listAnchorEventID = id
        let festival = FestivalAppState(defaults: defaults)
        festival.selectedDestination = .agenda

        state = AgendaState(defaults: defaults)
        XCTAssertEqual(state.selectedDay, "2026-08-18")
        XCTAssertFalse(state.autoDay)
        XCTAssertEqual(state.presentation, .calendar)
        XCTAssertEqual(state.grouping, .location)
        XCTAssertEqual(state.searchText, "rock")
        XCTAssertEqual(state.scope, .favorites)
        XCTAssertEqual(state.selectedTypes, [.music])
        XCTAssertTrue(state.favoriteIDs.contains(id))
        XCTAssertEqual(FestivalAppState(defaults: defaults).selectedDestination, .agenda)

        state.selectedEventID = "fmg26-20260818-1200-invalid-selection"
        state.listAnchorEventID = "fmg26-20260818-1200-invalid-anchor"
        state.reconcile(validIDs: Set(catalog.events.map(\.id)))
        XCTAssertNil(state.selectedEventID)
        XCTAssertNil(state.listAnchorEventID)
        XCTAssertTrue(state.missingFavoriteIDs.contains("fmg26-20260818-1200-missing-tombstone"))
        XCTAssertTrue(state.favoriteIDs.contains("fmg26-20260818-1200-missing-tombstone"), "missing favorite remains a tombstone, never reassigns")
    }

    @MainActor
    func testValidLateAnchorSurvivesFilterAndColdRestoration() throws {
        let suite = "AgendaAnchorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = try AgendaCatalog.load().0
        let late = try XCTUnwrap(catalog.events.first { $0.id.contains("sorollada") })
        var state = AgendaState(defaults: defaults)
        state.selectDay(AgendaTime.festivalDayString(for: try XCTUnwrap(late.schedule.startDate)))
        state.searchText = "rock"
        state.listAnchorEventID = late.id
        XCTAssertTrue(state.filteredEvents(in: catalog, now: .distantPast, location: nil).contains { $0.id == late.id })

        state = AgendaState(defaults: defaults)
        XCTAssertEqual(state.listAnchorEventID, late.id)
        XCTAssertTrue(state.filteredEvents(in: catalog, now: .distantPast, location: nil).contains { $0.id == late.id })
    }

    func testCancellationRescheduleRevisionAndUnsafeDelta() throws {
        let original = try AgendaCatalog.load().0
        let cancelled = try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            let index = events.firstIndex {
                (($0["verification"] as? [String: Any])?["status"] as? String) == "verified"
            }!
            events[index]["revision"] = 2
            events[index]["status"] = "cancelled"
            events[index]["statusNote"] = "Cancelled by the controlling organizer."
            var verification = events[index]["verification"] as! [String: Any]
            verification["status"] = "provisional"
            verification["note"] = "Synthetic cancellation fixture with controlling status evidence."
            events[index]["verification"] = verification
            var claims = events[index]["claims"] as! [[String: Any]]
            for claimIndex in claims.indices where claims[claimIndex]["outcome"] as? String != "rejected" {
                var observed = claims[claimIndex]["observed"] as! [String: Any]
                observed["status"] = "cancelled"
                claims[claimIndex]["observed"] = observed
            }
            events[index]["claims"] = claims
            json["events"] = events
        }
        XCTAssertEqual(cancelled.events.first(where: { $0.status == .cancelled })?.phase(at: .distantPast), .cancelled)
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: original, to: cancelled))

        let noRevision = try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            events[0]["summaryOriginal"] = "Changed source-backed summary without revision."
            json["events"] = events
        }
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: original, to: noRevision))
    }

    func testDuplicateConflictMalformedEndAndEnumMutationsFailClosed() throws {
        XCTAssertThrowsError(try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            events.append(events[0])
            json["events"] = events
        })
        XCTAssertThrowsError(try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            var schedule = events[0]["schedule"] as! [String: Any]
            schedule["end"] = "2026-08-14T10:00:00+02:00"
            schedule["endStatus"] = "source-provided"
            events[0]["schedule"] = schedule
            json["events"] = events
        }, "reversed explicit range must fail; real night events carry a next-day ISO date")
        XCTAssertThrowsError(try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            var schedule = events[0]["schedule"] as! [String: Any]
            schedule["end"] = "not-a-date"
            schedule["endStatus"] = "source-provided"
            events[0]["schedule"] = schedule
            json["events"] = events
        })

        let enumMutations: [(inout [String: Any]) -> Void] = [
            { json in
                var sources = json["sources"] as! [[String: Any]]
                sources[0]["kind"] = "invented"
                json["sources"] = sources
            },
            { json in
                var sources = json["sources"] as! [[String: Any]]
                var rights = sources[0]["rights"] as! [String: Any]
                rights["basis"] = "invented"
                sources[0]["rights"] = rights
                json["sources"] = sources
            },
            { json in
                var events = json["events"] as! [[String: Any]]
                var claims = events[0]["claims"] as! [[String: Any]]
                claims[0]["outcome"] = "invented"
                events[0]["claims"] = claims
                json["events"] = events
            },
            { json in
                var events = json["events"] as! [[String: Any]]
                var venue = events[0]["venue"] as! [String: Any]
                venue["kind"] = "invented"
                events[0]["venue"] = venue
                json["events"] = events
            }
        ]
        for mutation in enumMutations {
            XCTAssertThrowsError(try mutatedCatalog(mutation))
        }
    }

    func testRankOneTwoConflictRequiresDisputed() throws {
        XCTAssertThrowsError(try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            var event = events[0]
            event["sourceIds"] = ["cat-folk-15", "heliogabal-festigabal"]
            let canonical = event["schedule"] as! [String: Any]
            event["claims"] = [
                claim(source: "cat-folk-15", start: canonical["start"] as! String, event: event),
                claim(source: "heliogabal-festigabal", start: "2026-08-14T19:00:00+02:00", event: event, outcome: "conflicting")
            ]
            var coordinate = (event["venue"] as! [String: Any])["coordinate"] as! [String: Any]
            coordinate["sourceId"] = "cat-folk-15"
            var venue = event["venue"] as! [String: Any]
            venue["coordinate"] = coordinate
            event["venue"] = venue
            events[0] = event
            json["events"] = events
        })
    }

    func testSourceTrustAllowsEvidenceRefreshButRejectsIdentityRightsAndUnknownHost() throws {
        let bundled = try AgendaCatalog.load().0
        let refreshed = try mutatedCatalog { json in
            var sources = json["sources"] as! [[String: Any]]
            sources[0]["retrievedAt"] = "2026-08-18T01:24:00+02:00"
            sources[0]["contentSha256"] = String(repeating: "a", count: 64)
            sources[0]["etag"] = "\"new\""
            sources[0]["locator"] = "Refreshed event locator"
            json["sources"] = sources
        }
        XCTAssertTrue(refreshed.hasTrustedSources(matching: bundled))

        for field in ["publisher", "url"] {
            let rewritten = try mutatedCatalog { json in
                var sources = json["sources"] as! [[String: Any]]
                sources[0][field] = field == "url" ? "https://example.com/hijack" : "Hijacked publisher"
                json["sources"] = sources
            }
            XCTAssertFalse(rewritten.hasTrustedSources(matching: bundled), field)
        }
        let rightsRewrite = try mutatedCatalog { json in
            var sources = json["sources"] as! [[String: Any]]
            var rights = sources[0]["rights"] as! [String: Any]
            rights["note"] = "Rewritten rights"
            sources[0]["rights"] = rights
            json["sources"] = sources
        }
        XCTAssertFalse(rightsRewrite.hasTrustedSources(matching: bundled))

        let newUnknownHost = try mutatedCatalog { json in
            var sources = json["sources"] as! [[String: Any]]
            var added = sources[0]
            added["id"] = "new-unapproved-source"
            added["url"] = "https://unapproved.example/events"
            sources.append(added)
            json["sources"] = sources
        }
        XCTAssertFalse(newUnknownHost.hasTrustedSources(matching: bundled))

        let spoofedApprovedHost = try mutatedCatalog { json in
            var sources = json["sources"] as! [[String: Any]]
            var added = sources[0]
            added["id"] = "spoofed-beteve-rank-one"
            added["url"] = "https://beteve.cat/new-event"
            added["publisher"] = "Spoofed publisher"
            added["authorityRank"] = 1
            sources.append(added)
            json["sources"] = sources
        }
        XCTAssertFalse(spoofedApprovedHost.hasTrustedSources(matching: bundled))
    }

    func testVerifiedRequiresOneControllingClaimForAllMaterialFields() throws {
        XCTAssertThrowsError(try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            var event = events[0]
            var sourceIDs = event["sourceIds"] as! [String]
            sourceIDs.append("cat-folk-15")
            event["sourceIds"] = sourceIDs
            var claims = event["claims"] as! [[String: Any]]
            let schedule = event["schedule"] as! [String: Any]
            let venue = event["venue"] as! [String: Any]
            claims.append([
                "sourceId": "cat-folk-15",
                "outcome": "accepted",
                "observed": [
                    "title": "Unrelated event",
                    "start": schedule["start"]!,
                    "end": schedule["end"]!,
                    "venueName": venue["name"]!,
                    "status": event["status"]!
                ],
                "note": "Unrelated rank-two claim must not confer verification."
            ])
            event["claims"] = claims
            var verification = event["verification"] as! [String: Any]
            verification["status"] = "verified"
            event["verification"] = verification
            events[0] = event
            json["events"] = events
        })
    }

    func testGenericSharedTokenAndUnrelatedArtistCannotConferVerification() throws {
        XCTAssertThrowsError(try spoofVerifiedTitle(
            canonical: "Ràdio Gràcia: cobertura especial",
            controlling: "Unrelated Gràcia"
        ))
        XCTAssertThrowsError(try spoofVerifiedTitle(
            canonical: "Concert amb Real Artist",
            controlling: "Concert amb Unrelated Artist",
            performers: ["Real Artist"]
        ))
        XCTAssertThrowsError(try spoofVerifiedTitle(canonical: "A", controlling: "A"))
        XCTAssertThrowsError(try spoofVerifiedTitle(canonical: "Real title", controlling: "   "))
    }

    func testVenueIdentityIsCanonicalAcrossEvents() throws {
        XCTAssertThrowsError(try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            let grouped = Dictionary(grouping: events.indices, by: {
                (events[$0]["venue"] as! [String: Any])["id"] as! String
            })
            let indices = grouped.values.first { $0.count > 1 }!
            let index = indices[1]
            var venue = events[index]["venue"] as! [String: Any]
            venue["name"] = "Conflicting venue identity"
            events[index]["venue"] = venue
            var claims = events[index]["claims"] as! [[String: Any]]
            for claimIndex in claims.indices where claims[claimIndex]["outcome"] as? String == "accepted" {
                var observed = claims[claimIndex]["observed"] as! [String: Any]
                observed["venueName"] = "Conflicting venue identity"
                claims[claimIndex]["observed"] = observed
            }
            events[index]["claims"] = claims
            json["events"] = events
        })
    }

    func testEverySemanticAndProvenanceMutationRequiresRevision() throws {
        let original = try AgendaCatalog.load().0
        let mutations: [(inout [String: Any], [[String: Any]]) -> Void] = [
            { event, _ in event["summaryOriginal"] = "Changed source-backed summary." },
            { event, _ in event["tags"] = ["rock"] },
            { event, _ in event["performers"] = ["Changed performer"] },
            { event, _ in
                var ids = event["sourceIds"] as! [String]
                ids.append("cat-folk-15")
                event["sourceIds"] = ids
            },
            { event, _ in
                var claims = event["claims"] as! [[String: Any]]
                claims[0]["note"] = "Changed claim note"
                event["claims"] = claims
            },
            { event, _ in
                var verification = event["verification"] as! [String: Any]
                verification["note"] = "Changed verification note"
                event["verification"] = verification
            },
            { event, _ in event["statusNote"] = "Additional status context" },
            { event, events in event["supersedesEventId"] = events[1]["id"]! }
        ]
        for mutation in mutations {
            let candidate = try mutatedCatalog { json in
                var events = json["events"] as! [[String: Any]]
                var event = events[0]
                mutation(&event, events)
                events[0] = event
                json["events"] = events
            }
            XCTAssertThrowsError(try AgendaStore.validateDelta(from: original, to: candidate))
        }
    }

    @MainActor
    func testAutoDayUsesChronologicalMinimumFromUnorderedPayload() throws {
        let unordered = try mutatedCatalog { json in
            json["events"] = Array((json["events"] as! [[String: Any]]).reversed())
        }
        let defaults = try testDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuite(defaults)) }
        let state = AgendaState(defaults: defaults)
        state.resolveDay(
            in: unordered,
            now: try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))
        )
        XCTAssertEqual(state.selectedDay, "2026-08-14")
    }

    @MainActor
    func testLocationFreshnessReducedAccuracyDenialAndFailure() throws {
        let controller = LocationController()
        let now = Date(timeIntervalSince1970: 1_787_000_000)
        let reduced = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 41.4026, longitude: 2.1575),
            altitude: 0,
            horizontalAccuracy: 500,
            verticalAccuracy: -1,
            timestamp: now
        )
        controller.accept(reduced, at: now)
        XCTAssertNotNil(controller.currentLocation(at: now))
        XCTAssertNil(controller.currentLocation(at: now.addingTimeInterval(30)))
        controller.accept(reduced, at: now)
        controller.updateAuthorization(.denied)
        XCTAssertNil(controller.latestLocation)

        controller.updateAuthorization(.authorizedWhenInUse)
        controller.accept(reduced, at: now)
        controller.locationManager(
            CLLocationManager(),
            didFailWithError: NSError(domain: kCLErrorDomain, code: CLError.denied.rawValue)
        )
        XCTAssertNil(controller.latestLocation)
        XCTAssertNotNil(controller.errorMessage)
    }

    @MainActor
    func testFiveThousandEventsAndRapidFilters() throws {
        let large = try mutatedCatalog { json in
            let base = (json["events"] as! [[String: Any]])[0]
            json["events"] = (0..<5_000).map { index -> [String: Any] in
                var event = base
                event["id"] = "fmg26-20260818-1200-load-event-\(index)"
                event["title"] = "Load event \(index)"
                event["summaryOriginal"] = "Load event \(index) at the test venue."
                var claims = event["claims"] as! [[String: Any]]
                var observed = claims[0]["observed"] as! [String: Any]
                observed["title"] = "Load event \(index)"
                claims[0]["observed"] = observed
                event["claims"] = claims
                return event
            }
        }
        let defaults = try testDefaults()
        defer { defaults.removePersistentDomain(forName: defaultsSuite(defaults)) }
        let state = AgendaState(defaults: defaults)
        state.selectDay(try XCTUnwrap(large.festivalDays().first))
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-18T12:00:00+02:00"))
        let clock = ContinuousClock()
        let start = clock.now
        XCTAssertEqual(state.filteredEvents(in: large, now: now, location: nil).count, 5_000)
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(2))
        for index in 0..<50 {
            state.searchText = "Load event \(index)"
            state.scope = index.isMultiple(of: 2) ? .all : .favorites
            state.presentation = AgendaPresentation.allCases[index % AgendaPresentation.allCases.count]
            state.grouping = AgendaGrouping.allCases[index % AgendaGrouping.allCases.count]
        }
        state.scope = .all
        state.searchText = "Load event 49"
        XCTAssertFalse(state.filteredEvents(in: large, now: now, location: nil).isEmpty)
    }

    private func mutatedCatalog(_ mutate: (inout [String: Any]) -> Void) throws -> AgendaCatalog {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        mutate(&json)
        return try AgendaCatalog.decode(JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }

    private func spoofVerifiedTitle(
        canonical: String,
        controlling: String,
        performers: [String] = []
    ) throws -> AgendaCatalog {
        try mutatedCatalog { json in
            var events = json["events"] as! [[String: Any]]
            var event = events[0]
            event["title"] = canonical
            event["performers"] = performers
            var claims = event["claims"] as! [[String: Any]]
            var canonicalObserved = claims[0]["observed"] as! [String: Any]
            canonicalObserved["title"] = canonical
            claims[0]["observed"] = canonicalObserved
            let schedule = event["schedule"] as! [String: Any]
            let venue = event["venue"] as! [String: Any]
            claims.append([
                "sourceId": "cat-folk-15",
                "outcome": "accepted",
                "observed": [
                    "title": controlling,
                    "start": schedule["start"]!,
                    "end": schedule["end"]!,
                    "venueName": venue["name"]!,
                    "status": event["status"]!
                ],
                "note": "Unrelated rank-two title spoof."
            ])
            event["claims"] = claims
            var sourceIDs = event["sourceIds"] as! [String]
            sourceIDs.append("cat-folk-15")
            event["sourceIds"] = sourceIDs
            var verification = event["verification"] as! [String: Any]
            verification["status"] = "verified"
            event["verification"] = verification
            events[0] = event
            json["events"] = events
        }
    }

    private func claim(source: String, start: String, event: [String: Any], outcome: String = "accepted") -> [String: Any] {
        let schedule = event["schedule"] as! [String: Any]
        let venue = event["venue"] as! [String: Any]
        return [
            "sourceId": source,
            "outcome": outcome,
            "observed": [
                "title": event["title"]!,
                "start": start,
                "end": schedule["end"]!,
                "venueName": venue["name"]!,
                "status": event["status"]!
            ],
            "note": "Deterministic conflict fixture"
        ]
    }

    private func testDefaults() throws -> UserDefaults {
        let suite = "AgendaCoreTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(suite, forKey: "test.suite")
        return defaults
    }

    private func defaultsSuite(_ defaults: UserDefaults) -> String {
        defaults.string(forKey: "test.suite")!
    }
}
