import XCTest
@testable import GraciaMap

final class AgendaTombstoneTests: XCTestCase {
    func testOneDotZeroStillRejectsDeletionAndOneDotOneEmptyMigrationIsSafe() throws {
        let old = try AgendaCatalog.load().0
        let emptyForward = try forwardCatalog(removeEvent: false, includeTombstone: false)
        XCTAssertEqual(emptyForward.schemaVersion, AgendaCatalog.forwardSchemaVersion)
        XCTAssertEqual(emptyForward.tombstones, [])
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: old, to: emptyForward))

        let deletedWithoutTombstone = try catalog { json in
            var events = json["events"] as! [[String: Any]]
            events.removeFirst()
            json["events"] = events
        }
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: deletedWithoutTombstone))

        let forwardWithoutTombstone = try forwardCatalog(removeEvent: true, includeTombstone: false)
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: forwardWithoutTombstone))
    }

    func testBoundControllingTombstoneAllowsRemovalWithoutReassignment() throws {
        let old = try AgendaCatalog.load().0
        let forward = try forwardCatalog(removeEvent: true)
        let tombstone = try XCTUnwrap(forward.tombstones?.first)
        let former = try XCTUnwrap(old.events.first { $0.id == tombstone.id })

        XCTAssertEqual(tombstone.formerTitle, former.title)
        XCTAssertEqual(tombstone.formerStart, former.schedule.start)
        XCTAssertEqual(tombstone.formerVenueId, former.venue.id)
        XCTAssertNil(forward.events.first { $0.id == tombstone.id })
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: old, to: forward))
    }

    func testRemovalRequiresFreshChangedControllingEvidence() throws {
        let old = try AgendaCatalog.load().0
        XCTAssertThrowsError(try AgendaStore.validateDelta(
            from: old,
            to: forwardCatalog(removeEvent: true, freshEvidence: false)
        ))
        XCTAssertThrowsError(try AgendaStore.validateDelta(
            from: old,
            to: forwardCatalog(removeEvent: true, evidenceChanged: false)
        ))
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: old, to: forwardCatalog(removeEvent: true)))
    }

    func testRemovalCountUsesPriorCatalogRelativeLimit() throws {
        let old = try AgendaCatalog.load().0
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: old, to: forwardCatalog(removalCount: 1)))
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: old, to: forwardCatalog(removalCount: 25)))
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: forwardCatalog(removalCount: 26)))
    }

    func testSupersededTombstoneRequiresRescheduledClaimAndReciprocalReplacement() throws {
        let old = try AgendaCatalog.load().0
        let valid = try supersededCatalog(reciprocal: .correct)
        let tombstone = try XCTUnwrap(valid.tombstones?.first)
        let replacement = try XCTUnwrap(valid.events.first { $0.id == tombstone.replacementEventId })
        XCTAssertEqual(tombstone.claims.first?.observed.status, AgendaEventStatus.rescheduled.rawValue)
        XCTAssertEqual(replacement.supersedesEventId, tombstone.id)
        XCTAssertNoThrow(try AgendaStore.validateDelta(from: old, to: valid))

        XCTAssertThrowsError(try supersededCatalog(reciprocal: .missing))
        XCTAssertThrowsError(try supersededCatalog(reciprocal: .wrong))

        let scheduledReplacement = try supersededCatalog(reciprocal: .scheduled)
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: scheduledReplacement))

        let existingReplacement = try supersededCatalog(reciprocal: .existing)
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: existingReplacement))
    }

    func testPriorTombstonesAreImmutable() throws {
        let old = try forwardCatalog(removeEvent: true)
        let mutated = try forwardCatalog(removeEvent: true) { tombstone in
            tombstone["reason"] = "Mutated after promotion."
        }
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: mutated))
    }

    @MainActor
    func testStateKeepsTombstonedFavoriteIntentAndOpensFormerDay() throws {
        let catalog = try forwardCatalog(removeEvent: true)
        let tombstone = try XCTUnwrap(catalog.tombstones?.first)
        let suite = "AgendaTombstoneState.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AgendaState(defaults: defaults)
        state.toggleFavorite(tombstone.id)
        state.selectedEventID = tombstone.id
        state.reconcile(in: catalog)

        XCTAssertTrue(state.favoriteIDs.contains(tombstone.id))
        XCTAssertTrue(state.missingFavoriteIDs.contains(tombstone.id))
        XCTAssertNil(state.selectedEventID)
        XCTAssertEqual(state.selectedDay, tombstone.festivalDay)
        XCTAssertEqual(state.removedEventNotice?.reason, tombstone.reason)

        state.removedEventNotice = nil
        state.open(eventID: tombstone.id, festivalDay: tombstone.festivalDay, in: catalog)
        XCTAssertEqual(state.removedEventNotice?.festivalDay, tombstone.festivalDay)
        XCTAssertNil(state.selectedEventID)

        let live = try XCTUnwrap(catalog.events.first)
        state.open(
            eventID: live.id,
            festivalDay: AgendaTime.festivalDayString(for: try XCTUnwrap(live.schedule.startDate)),
            in: catalog
        )
        XCTAssertNil(state.removedEventNotice)
        XCTAssertEqual(state.selectedEventID, live.id)

        state.removedEventNotice = AgendaRemovedEventNotice(
            festivalDay: tombstone.festivalDay,
            reason: tombstone.reason,
            replacementEventID: nil
        )
        state.selectedEventID = live.id
        state.reconcile(in: catalog)
        XCTAssertNil(state.removedEventNotice)

        state.selectedEventID = nil
        state.removedEventNotice = AgendaRemovedEventNotice(
            festivalDay: tombstone.festivalDay,
            reason: tombstone.reason,
            replacementEventID: nil
        )
        state.reconcile(in: catalog)
        XCTAssertNotNil(state.removedEventNotice, "external missing-event notice survives background reconciliation until dismissed")
    }

    func testTombstonesFailClosedOnBindingClaimRevisionReplacementAndCap() throws {
        let old = try AgendaCatalog.load().0

        let wrongBinding = try forwardCatalog(removeEvent: true) { tombstone in
            tombstone["formerTitle"] = "Different event"
            var claims = tombstone["claims"] as! [[String: Any]]
            var observed = claims[0]["observed"] as! [String: Any]
            observed["title"] = "Different event"
            claims[0]["observed"] = observed
            tombstone["claims"] = claims
        }
        XCTAssertThrowsError(try AgendaStore.validateDelta(from: old, to: wrongBinding))

        XCTAssertThrowsError(try forwardCatalog(removeEvent: true) { tombstone in
            var claims = tombstone["claims"] as! [[String: Any]]
            var observed = claims[0]["observed"] as! [String: Any]
            observed["status"] = "scheduled"
            claims[0]["observed"] = observed
            tombstone["claims"] = claims
        })

        XCTAssertThrowsError(try catalog { json in
            json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
            let tombstone = self.tombstone(in: json)
            var events = json["events"] as! [[String: Any]]
            let tombstoneID = tombstone["id"] as! String
            events.removeAll { $0["id"] as? String == tombstoneID }
            events[0]["revision"] = (events[0]["revision"] as! Int) + 1
            events[0]["supersedesEventId"] = tombstoneID
            json["events"] = events
            json["tombstones"] = [tombstone]
            self.advanceEvidence(for: [tombstone], in: &json, changed: true)
        })

        XCTAssertThrowsError(try forwardCatalog(removeEvent: true) { tombstone in
            var claims = tombstone["claims"] as! [[String: Any]]
            var garbage = claims[0]
            garbage["outcome"] = "invented"
            claims.append(garbage)
            tombstone["claims"] = claims
        })

        XCTAssertThrowsError(try forwardCatalog(removeEvent: true) { tombstone in
            tombstone["revision"] = 1
        })

        XCTAssertThrowsError(try forwardCatalog(removeEvent: true) { tombstone in
            tombstone["status"] = "superseded"
            var claims = tombstone["claims"] as! [[String: Any]]
            var observed = claims[0]["observed"] as! [String: Any]
            observed["status"] = "superseded"
            claims[0]["observed"] = observed
            tombstone["claims"] = claims
        })

        XCTAssertNoThrow(try catalog { json in
            json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
            let seed = self.tombstone(in: json)
            json["tombstones"] = (0..<AgendaCatalog.maximumTombstones).map { index in
                var item = seed
                item["id"] = "fmg26-20260818-1200-bounded-removal-\(index)"
                return item
            }
        })
        XCTAssertThrowsError(try catalog { json in
            json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
            let seed = self.tombstone(in: json)
            json["tombstones"] = (0...AgendaCatalog.maximumTombstones).map { index in
                var item = seed
                item["id"] = "fmg26-20260818-1200-over-cap-removal-\(index)"
                return item
            }
        })
    }

    private enum ReciprocalFixture { case correct, missing, wrong, scheduled, existing }

    private func supersededCatalog(reciprocal: ReciprocalFixture) throws -> AgendaCatalog {
        try catalog { json in
            json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
            let sources = self.sources(in: json)
            var events = json["events"] as! [[String: Any]]
            let removedIndex = events.firstIndex { self.controllingClaim(in: $0, sources: sources) != nil }!
            let removed = events.remove(at: removedIndex)
            let removedID = removed["id"] as! String
            var replacement = reciprocal == .existing ? events.removeFirst() : removed
            let replacementID = reciprocal == .existing
                ? replacement["id"] as! String
                : removedID + "-replacement"
            replacement["id"] = replacementID
            replacement["revision"] = reciprocal == .existing ? (replacement["revision"] as! Int) + 1 : 1
            let replacementStatus = reciprocal == .scheduled
                ? AgendaEventStatus.scheduled.rawValue
                : AgendaEventStatus.rescheduled.rawValue
            replacement["status"] = replacementStatus
            replacement["statusNote"] = "Replacement published by the controlling source."
            var replacementClaims = replacement["claims"] as! [[String: Any]]
            for index in replacementClaims.indices where replacementClaims[index]["outcome"] as? String != "rejected" {
                var replacementObserved = replacementClaims[index]["observed"] as! [String: Any]
                replacementObserved["title"] = replacement["title"]!
                replacementObserved["start"] = (replacement["schedule"] as! [String: Any])["start"]!
                replacementObserved["venueName"] = (replacement["venue"] as! [String: Any])["name"]!
                replacementObserved["status"] = replacementStatus
                replacementClaims[index]["observed"] = replacementObserved
            }
            replacement["claims"] = replacementClaims
            var tombstone = self.tombstone(for: removed, sources: sources)
            tombstone["status"] = "superseded"
            tombstone["replacementEventId"] = replacementID
            var claims = tombstone["claims"] as! [[String: Any]]
            var observed = claims[0]["observed"] as! [String: Any]
            observed["status"] = AgendaEventStatus.rescheduled.rawValue
            claims[0]["observed"] = observed
            tombstone["claims"] = claims

            replacement["supersedesEventId"] = switch reciprocal {
            case .correct, .scheduled, .existing: removedID
            case .missing: NSNull()
            case .wrong: events[1]["id"]!
            }
            events.append(replacement)
            json["events"] = events
            json["tombstones"] = [tombstone]
            self.advanceEvidence(for: [tombstone], in: &json, changed: true)
        }
    }

    private func forwardCatalog(
        removeEvent: Bool,
        includeTombstone: Bool = true,
        freshEvidence: Bool = true,
        evidenceChanged: Bool = true,
        mutate: ((inout [String: Any]) -> Void)? = nil
    ) throws -> AgendaCatalog {
        try catalog { json in
            json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
            var tombstone = self.tombstone(in: json)
            mutate?(&tombstone)
            json["tombstones"] = includeTombstone ? [tombstone] : []
            if includeTombstone, freshEvidence {
                self.advanceEvidence(for: [tombstone], in: &json, changed: evidenceChanged)
            }
            if removeEvent {
                let id = tombstone["id"] as! String
                json["events"] = (json["events"] as! [[String: Any]]).filter { $0["id"] as? String != id }
            }
        }
    }

    private func forwardCatalog(removalCount: Int) throws -> AgendaCatalog {
        try catalog { json in
            json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
            let sources = self.sources(in: json)
            let removed = (json["events"] as! [[String: Any]])
                .filter { self.controllingClaim(in: $0, sources: sources) != nil }
                .prefix(removalCount)
            precondition(removed.count == removalCount)
            let removedIDs = Set(removed.map { $0["id"] as! String })
            let tombstones = removed.map { self.tombstone(for: $0, sources: sources) }
            json["tombstones"] = tombstones
            self.advanceEvidence(for: Array(tombstones), in: &json, changed: true)
            json["events"] = (json["events"] as! [[String: Any]]).filter { !removedIDs.contains($0["id"] as! String) }
        }
    }

    private func advanceEvidence(
        for tombstones: [[String: Any]],
        in json: inout [String: Any],
        changed: Bool
    ) {
        let ids = Set(tombstones.flatMap { $0["sourceIds"] as! [String] })
        var sources = json["sources"] as! [[String: Any]]
        for index in sources.indices where ids.contains(sources[index]["id"] as! String) {
            sources[index]["retrievedAt"] = "2026-08-18T03:12:00+02:00"
            if changed { sources[index]["contentSha256"] = String(repeating: "a", count: 64) }
        }
        json["sources"] = sources
    }

    private func tombstone(in json: [String: Any]) -> [String: Any] {
        let sources = sources(in: json)
        let event = (json["events"] as! [[String: Any]]).first { event in
            controllingClaim(in: event, sources: sources) != nil
        }!
        return tombstone(for: event, sources: sources)
    }

    private func tombstone(for event: [String: Any], sources: [String: [String: Any]]) -> [String: Any] {
        let schedule = event["schedule"] as! [String: Any]
        let venue = event["venue"] as! [String: Any]
        var claim = controllingClaim(in: event, sources: sources)!
        var observed = claim["observed"] as! [String: Any]
        observed["title"] = event["title"]!
        observed["start"] = schedule["start"]!
        observed["venueName"] = venue["name"]!
        observed["status"] = "cancelled"
        claim["observed"] = observed
        return [
            "id": event["id"]!,
            "revision": (event["revision"] as! Int) + 1,
            "festivalDay": AgendaTime.festivalDayString(for: AgendaTime.parse(schedule["start"] as! String)!),
            "formerTitle": event["title"]!,
            "formerStart": schedule["start"]!,
            "formerVenueId": venue["id"]!,
            "formerVenueName": venue["name"]!,
            "status": "cancelled",
            "reason": "Removed after a controlling source published a cancellation.",
            "replacementEventId": NSNull(),
            "sourceIds": [claim["sourceId"]!],
            "claims": [claim]
        ]
    }

    private func sources(in json: [String: Any]) -> [String: [String: Any]] {
        Dictionary(uniqueKeysWithValues: (json["sources"] as! [[String: Any]]).map {
            ($0["id"] as! String, $0)
        })
    }

    private func controllingClaim(
        in event: [String: Any],
        sources: [String: [String: Any]]
    ) -> [String: Any]? {
        (event["claims"] as! [[String: Any]]).first { claim in
            let source = sources[claim["sourceId"] as! String]
            return claim["outcome"] as? String == "accepted"
                && (source?["authorityRank"] as? Int ?? 99) <= 2
                && source?["kind"] as? String != "map-data"
        }
    }

    private func catalog(_ mutate: (inout [String: Any]) -> Void) throws -> AgendaCatalog {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        mutate(&json)
        return try AgendaCatalog.decode(JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }

}
