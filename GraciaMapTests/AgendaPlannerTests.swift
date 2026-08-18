import CoreLocation
import XCTest
@testable import GraciaMap

final class AgendaPlannerTests: XCTestCase {
    func testCatalanSpanishEnglishGoldensProduceSameGroundedPlan() throws {
        let catalog = try AgendaCatalog.load().0
        let planner = DeterministicAgendaPlanner(catalog: catalog)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        let sol = try XCTUnwrap(catalog.venueByID.values.first { $0.name == "Plaça del Sol" })
        let context = context(location: sol.coordinate.location)
        let queries = [
            "18 agost després de 20:00 música a prop de Plaça del Sol",
            "18 agosto después de 20:00 música cerca de Plaça del Sol",
            "18 August after 20:00 music near Plaça del Sol"
        ]
        let plans = queries.map { planner.plan(query: $0, context: context, now: now) }

        XCTAssertTrue(plans.allSatisfy { !$0.eventIDs.isEmpty })
        XCTAssertEqual(Set(plans.map(\.eventIDs)), Set([plans[0].eventIDs]))
        for plan in plans {
            XCTAssertEqual(plan.interpretation.localDay, "2026-08-18")
            XCTAssertEqual(plan.interpretation.earliestMinute, 20 * 60)
            XCTAssertEqual(plan.interpretation.categoryTerms, ["music"])
            XCTAssertEqual(plan.interpretation.venueTerms, ["placa del sol"])
            XCTAssertEqual(plan.interpretation.maxDistanceMeters, 1_000)
            XCTAssertEqual(plan.parser, .standard)
            XCTAssertTrue(Set(plan.eventIDs).isSubset(of: Set(catalog.events.map(\.id))))
        }
    }

    func testRelativeDaySemanticWindowsAmbiguityAndExplicitCrossMidnight() throws {
        let catalog = try AgendaCatalog.load().0
        let planner = DeterministicAgendaPlanner(catalog: catalog)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))

        let tomorrow = planner.plan(query: "mañana música", context: context(), now: now)
        XCTAssertEqual(tomorrow.interpretation.localDay, "2026-08-18")
        XCTAssertNil(tomorrow.interpretation.earliestMinute)

        let morning = planner.plan(query: "por la mañana música", context: context(), now: now)
        XCTAssertNil(morning.interpretation.localDay)
        XCTAssertEqual(morning.interpretation.earliestMinute, 6 * 60)
        XCTAssertEqual(morning.interpretation.latestMinute, 12 * 60)

        let tomorrowMorning = planner.plan(query: "mañana por la mañana música", context: context(), now: now)
        XCTAssertEqual(tomorrowMorning.interpretation.localDay, "2026-08-18")
        XCTAssertEqual(tomorrowMorning.interpretation.earliestMinute, 6 * 60)
        XCTAssertEqual(tomorrowMorning.interpretation.latestMinute, 12 * 60)

        let ambiguousFriday = planner.plan(query: "Friday music", context: context(), now: now)
        XCTAssertNil(ambiguousFriday.interpretation.localDay, "two festival Fridays must stay ambiguous")

        let night = planner.plan(query: "18 August night music", context: context(), now: now)
        XCTAssertEqual(night.interpretation.earliestMinute, 22 * 60)
        XCTAssertEqual(night.interpretation.latestMinute, 6 * 60)
        XCTAssertTrue(night.interpretation.spansNextDay)

        let crossMidnight = [
            "18 August 23:00-02:00 next day music",
            "18 agosto 23:00-02:00 día siguiente música",
            "18 agost 23:00-02:00 l'endemà música"
        ].map { planner.plan(query: $0, context: context(), now: now) }
        for explicit in crossMidnight {
            XCTAssertEqual(explicit.interpretation.earliestMinute, 23 * 60)
            XCTAssertEqual(explicit.interpretation.latestMinute, 2 * 60)
            XCTAssertTrue(explicit.interpretation.spansNextDay)
            XCTAssertTrue(explicit.interpretation.searchTerms.isEmpty)
        }
    }

    func testCanonicalHyphenCategoriesAndInvalidDistance() throws {
        let planner = DeterministicAgendaPlanner(catalog: try AgendaCatalog.load().0)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        let food = planner.plan(query: "18 August food community", context: context(), now: now)
        XCTAssertEqual(food.interpretation.categoryTerms, [AgendaEventType.foodCommunity.rawValue])

        let fabrication = planner.plan(query: "18 August digital fabrication", context: context(), now: now)
        XCTAssertEqual(fabrication.interpretation.categoryTerms, ["digital-fabrication"])
        XCTAssertTrue(fabrication.eventIDs.allSatisfy { id in
            planner.catalog.events.first(where: { $0.id == id })?.tags.contains("digital-fabrication") == true
        })

        let invalidDistance = planner.plan(query: "18 August within 20 km music", context: context(), now: now)
        XCTAssertNil(invalidDistance.interpretation.maxDistanceMeters)
        XCTAssertTrue(invalidDistance.rejectedConstraints.contains { $0.contains("between 50 m and 5 km") })
        XCTAssertFalse(invalidDistance.explanation.contains("verified programme"))
    }

    func testReversedExplicitRangeIsRejectedWithoutDroppingOtherConstraints() throws {
        let planner = DeterministicAgendaPlanner(catalog: try AgendaCatalog.load().0)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        let result = planner.plan(
            query: "18 August after 23:00 before 20:00 music",
            context: context(),
            now: now
        )
        XCTAssertNil(result.interpretation.earliestMinute)
        XCTAssertNil(result.interpretation.latestMinute)
        XCTAssertEqual(result.interpretation.categoryTerms, ["music"])
        XCTAssertEqual(result.interpretation.localDay, "2026-08-18")
        XCTAssertEqual(result.rejectedConstraints.count, 1)
    }

    func testRejectedDayNeverFallsBackToCarriedContext() throws {
        let catalog = try AgendaCatalog.load().0
        let planner = DeterministicAgendaPlanner(catalog: catalog)
        var carried = context()
        carried.selectedDay = "2026-08-18"
        let friday = planner.plan(
            query: "Friday music",
            context: carried,
            now: try XCTUnwrap(AgendaTime.parse("2026-08-18T12:00:00+02:00"))
        )
        XCTAssertTrue(friday.rejectedConstraints.contains { $0.contains("ambiguous") })
        XCTAssertFalse(friday.constraints.contains { $0.kind == .day })

        let outside = planner.plan(
            query: "tomorrow music",
            context: carried,
            now: try XCTUnwrap(AgendaTime.parse("2026-08-21T12:00:00+02:00"))
        )
        XCTAssertTrue(outside.rejectedConstraints.contains { $0.contains("outside") })
        XCTAssertFalse(outside.constraints.contains { $0.kind == .day })
    }

    func testFestivalDayTimeWindowsIncludeAfterMidnightEvents() throws {
        let catalog = try AgendaCatalog.load().0
        let planner = DeterministicAgendaPlanner(catalog: catalog)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-18T12:00:00+02:00"))
        let after = planner.plan(query: "18 August after 20:00 music", context: context(), now: now)
        XCTAssertTrue(after.eventIDs.contains { $0.contains("soumeya") })
        XCTAssertTrue(after.constraints.contains { $0.kind == .time && $0.title == "20:00–06:00 next day" })

        let exact = planner.plan(query: "18 August at 23:30 music", context: context(), now: now)
        XCTAssertTrue(exact.interpretation.spansNextDay)
        XCTAssertEqual(exact.interpretation.latestMinute, 30)
        XCTAssertTrue(exact.eventIDs.contains { $0.contains("20260818-2345") })

        for query in [
            "18 August at 00:00 music Plaça del Sol",
            "18 August 00:00-01:00 music Plaça del Sol",
            "18 August after 00:00 music Plaça del Sol",
            "18 August before 01:00 music Plaça del Sol"
        ] {
            let result = planner.plan(query: query, context: context(), now: now)
            XCTAssertTrue(result.eventIDs.contains { $0.contains("soumeya") }, query)
        }
        let nextFestivalMorning = planner.plan(
            query: "18 August at 06:00 music Plaça del Sol",
            context: context(),
            now: now
        )
        XCTAssertFalse(nextFestivalMorning.eventIDs.contains { $0.contains("soumeya") })
    }

    func testOverlapBoundariesAreHalfOpenAndSourceBacked() throws {
        let catalog = try AgendaCatalog.load().0
        let result = DeterministicAgendaPlanner(catalog: catalog).plan(
            query: "18 August 19:00-20:00 culture Plaça del Diamant",
            context: context(),
            now: try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        )
        XCTAssertTrue(result.eventIDs.contains { $0.contains("20260818-1900-placa-diamant") })
        XCTAssertFalse(result.eventIDs.contains { $0.contains("20260818-1800-placa-diamant") })
        XCTAssertFalse(result.eventIDs.contains { $0.contains("20260818-2000-placa-diamant") })
    }

    @MainActor
    func testContextFiltersFavoritesDistanceAndSequenceRemainExplicit() throws {
        let catalog = try AgendaCatalog.load().0
        let favorite = try XCTUnwrap(catalog.events.first {
            $0.type == .music && $0.schedule.startDate.map(AgendaTime.festivalDayString) == "2026-08-18"
        })
        let context = PlannerContext(
            selectedDay: "2026-08-18",
            selectedTypes: [.music],
            scope: .favorites,
            searchText: "",
            favoriteIDs: [favorite.id],
            location: PlannerLocation(
                latitude: favorite.venue.coordinate.latitude,
                longitude: favorite.venue.coordinate.longitude
            )
        )
        let result = DeterministicAgendaPlanner(catalog: catalog).plan(
            query: "near then",
            context: context,
            now: try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        )
        XCTAssertEqual(result.eventIDs, [favorite.id])
        XCTAssertTrue(result.constraints.contains { $0.kind == .favorites })
        XCTAssertTrue(result.constraints.contains { $0.kind == .distance })
        XCTAssertTrue(result.constraints.contains { $0.kind == .sequence })
        XCTAssertTrue(result.constraints.contains { $0.kind == .category })
    }

    func testRankingIsStableUnderCatalogPermutation() throws {
        let catalog = try AgendaCatalog.load().0
        let reversed = try reversedCatalog()
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        let query = "18 August after 19:00 music"
        let original = DeterministicAgendaPlanner(catalog: catalog).plan(query: query, context: context(), now: now)
        let permuted = DeterministicAgendaPlanner(catalog: reversed).plan(query: query, context: context(), now: now)
        XCTAssertEqual(original.eventIDs, permuted.eventIDs)
    }

    func testTenThousandFuzzedParserAndInterpretationCasesNeverReturnUnknownIDs() throws {
        let catalog = try smallCatalog()
        let planner = DeterministicAgendaPlanner(catalog: catalog)
        let validIDs = Set(catalog.events.map(\.id))
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        let tokens = [
            "today", "tomorrow", "avui", "mañana", "Friday", "18 August", "nit", "night",
            "after 20:00", "before 23:00", "23:00-02:00", "music", "cultura", "rock", "rumba",
            "near", "500 m", "2 km", "Plaça del Sol", "favorites only", "then", "unknown"
        ]
        let totalCases = 10_000
        let parserCases = 1_000
        var executed = 0
        var random = LCG(seed: 0xC0FFEE)
        for index in 0..<totalCases {
            executed += 1
            if index < parserCases {
                let count = Int(random.next() % 5)
                let query = (0...count).map { _ in tokens[Int(random.next() % UInt64(tokens.count))] }.joined(separator: " ")
                let result = planner.plan(query: query, context: context(), now: now)
                XCTAssertTrue(Set(result.eventIDs).isSubset(of: validIDs), "parser fuzz case \(index): \(query)")
                XCTAssertEqual(result.eventIDs.count, Set(result.eventIDs).count)
            } else {
                var interpretation = PlannerInterpretation.empty
                interpretation.localDay = catalog.festivalDays()[Int(random.next() % UInt64(catalog.festivalDays().count))]
                interpretation.categoryTerms = [AgendaEventType.allCases[Int(random.next() % UInt64(AgendaEventType.allCases.count))].rawValue]
                if random.next().isMultiple(of: 2) {
                    interpretation.earliestMinute = Int(random.next() % 1_440)
                }
                let result = planner.plan(interpretation: interpretation, context: context(), parser: .standard)
                XCTAssertTrue(Set(result?.eventIDs ?? []).isSubset(of: validIDs), "interpretation fuzz case \(index)")
                let starts = (result?.eventIDs ?? []).compactMap { id in
                    catalog.events.first(where: { $0.id == id })?.schedule.startDate
                }
                XCTAssertEqual(starts, starts.sorted(), "equal-score deterministic results stay chronological")
            }
        }
        XCTAssertEqual(executed, totalCases)
    }

    func testMalformedAndSupersededModelOutputsAreDiscarded() async throws {
        let catalog = try AgendaCatalog.load().0
        let malformed = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in
            var value = PlannerInterpretation.empty
            value.localDay = "2099-01-01"
            value.searchTerms = [catalog.events[0].id]
            return value
        }
        let malformedResult = await malformed.interpret("anything", catalog: catalog)
        XCTAssertNil(malformedResult)

        let oldID = UUID()
        let newID = UUID()
        let delayed = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in
            try? await Task.sleep(for: .milliseconds(50))
            return .empty
        }
        let delayedResult = await delayed.interpret(
            "anything",
            catalog: catalog,
            submissionID: oldID,
            isCurrent: { $0 == newID }
        )
        XCTAssertNil(delayedResult)
    }

    func testAllowedButUnmentionedModelConstraintsAreRejected() async throws {
        let catalog = try AgendaCatalog.load().0
        let venue = try XCTUnwrap(catalog.venueByID.values.first)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        var values: [PlannerInterpretation] = []
        var day = PlannerInterpretation.empty
        day.localDay = "2026-08-18"
        values.append(day)
        var time = PlannerInterpretation.empty
        time.earliestMinute = 20 * 60
        values.append(time)
        var category = PlannerInterpretation.empty
        category.categoryTerms = [AgendaEventType.music.rawValue]
        values.append(category)
        var place = PlannerInterpretation.empty
        place.venueTerms = [venue.name]
        values.append(place)
        var distance = PlannerInterpretation.empty
        distance.maxDistanceMeters = 1_000
        values.append(distance)
        var favorites = PlannerInterpretation.empty
        favorites.favoritesOnly = true
        values.append(favorites)
        var sequence = PlannerInterpretation.empty
        sequence.orderedSequence = true
        values.append(sequence)
        var search = PlannerInterpretation.empty
        search.searchTerms = ["rock"]
        values.append(search)

        for value in values {
            let adapter = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in value }
            let result = await adapter.interpret("something fun", catalog: catalog, now: now)
            XCTAssertNil(result, "allowlisted model output still requires query evidence: \(value)")
        }

        var mentioned = PlannerInterpretation.empty
        mentioned.localDay = "2026-08-18"
        mentioned.earliestMinute = 20 * 60
        mentioned.categoryTerms = [AgendaEventType.music.rawValue]
        let valid = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in mentioned }
        let validResult = await valid.interpret("18 August after 20:00 music", catalog: catalog, now: now)
        XCTAssertNotNil(validResult)

        let empty = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in .empty }
        let emptyResult = await empty.interpret("18 August after 20:00 music", catalog: catalog, now: now)
        XCTAssertNil(
            emptyResult,
            "the model may not omit constraints recognized by standard parsing"
        )

        var omittedCategory = mentioned
        omittedCategory.categoryTerms = []
        let incomplete = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in omittedCategory }
        let incompleteResult = await incomplete.interpret("18 August after 20:00 music", catalog: catalog, now: now)
        XCTAssertNil(incompleteResult)

        var substring = PlannerInterpretation.empty
        substring.searchTerms = ["rock"]
        let substringAdapter = FoundationModelsPlannerAdapter(enabled: true) { _, _, _ in substring }
        let substringResult = await substringAdapter.interpret("rockabilly", catalog: catalog, now: now)
        XCTAssertNil(
            substringResult,
            "search terms must match standard-parser tokens, not substrings"
        )
    }

    private func context(location: CLLocation? = nil) -> PlannerContext {
        PlannerContext(
            selectedDay: nil,
            selectedTypes: [],
            scope: .all,
            searchText: "",
            favoriteIDs: [],
            location: location.map { PlannerLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        )
    }

    private func reversedCatalog() throws -> AgendaCatalog {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["events"] = Array((json["events"] as! [[String: Any]]).reversed())
        return try AgendaCatalog.decode(JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }

    private func smallCatalog() throws -> AgendaCatalog {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["events"] = Array((json["events"] as! [[String: Any]]).prefix(12))
        return try AgendaCatalog.decode(JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }
}

private struct LCG {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return state
    }
}
