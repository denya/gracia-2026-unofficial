import Foundation

#if AGENDA_DESTINATION && AGENDA_PLANNER
struct FoundationModelsPlannerAdapter {
    var enabled: Bool
    var interpretText: @Sendable (String, AgendaCatalog, Locale) async -> PlannerInterpretation?

    init(
        enabled: Bool = AgendaFeatures.foundationModels,
        interpretText: @escaping @Sendable (String, AgendaCatalog, Locale) async -> PlannerInterpretation?
    ) {
        self.enabled = enabled
        self.interpretText = interpretText
    }

    func interpret(
        _ query: String,
        catalog: AgendaCatalog,
        locale: Locale = .current,
        now: Date = .now,
        submissionID: UUID = UUID(),
        isCurrent: @escaping @Sendable (UUID) -> Bool = { _ in true }
    ) async -> PlannerInterpretation? {
        guard enabled,
              !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let raw = await interpretText(query, catalog, locale),
              !Task.isCancelled,
              isCurrent(submissionID) else { return nil }
        return raw.grounded(query: query, in: catalog, now: now)
    }

    static let live = FoundationModelsPlannerAdapter { query, catalog, locale in
        #if AGENDA_FOUNDATION_MODELS && canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return await FoundationModelsInterpreter.interpret(query, catalog: catalog, locale: locale)
        }
        #endif
        return nil
    }

    #if DEBUG
    static var configured: FoundationModelsPlannerAdapter {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-agenda-model-fixture"),
              arguments.indices.contains(index + 1) else { return .live }
        return .debugFixture(arguments[index + 1])
    }

    static func debugFixture(_ name: String) -> FoundationModelsPlannerAdapter {
        FoundationModelsPlannerAdapter(enabled: true) { _, catalog, _ in
            switch name {
            case "valid":
                return PlannerInterpretation(
                    localDay: catalog.festivalDays().first,
                    earliestMinute: 20 * 60,
                    latestMinute: nil,
                    spansNextDay: false,
                    categoryTerms: [AgendaEventType.music.rawValue],
                    venueTerms: [],
                    searchTerms: [],
                    favoritesOnly: false,
                    maxDistanceMeters: nil,
                    orderedSequence: false
                )
            case "delay":
                try? await Task.sleep(for: .seconds(5))
                return .empty
            case "malformed":
                var invalid = PlannerInterpretation.empty
                invalid.localDay = "2099-01-01"
                return invalid
            default:
                return nil
            }
        }
    }
    #endif
}

#if AGENDA_FOUNDATION_MODELS && canImport(FoundationModels)
import FoundationModels

@available(iOS 26.0, *)
@Generable
private struct FoundationPlannerOutput {
    @Guide(description: "Festival day as YYYY-MM-DD, or empty", .anyOf([
        "", "2026-08-14", "2026-08-15", "2026-08-16", "2026-08-17",
        "2026-08-18", "2026-08-19", "2026-08-20", "2026-08-21"
    ]))
    var localDay: String

    @Guide(description: "First minute after local midnight, or -1", .range(-1...1_439))
    var earliestMinute: Int

    @Guide(description: "Last minute after local midnight, or -1", .range(-1...1_439))
    var latestMinute: Int

    var spansNextDay: Bool

    @Guide(description: "Only allowed category or genre tokens", .maximumCount(8))
    var categoryTerms: [String]

    @Guide(description: "Venue names copied only from the request", .maximumCount(8))
    var venueTerms: [String]

    @Guide(description: "Unconsumed ordinary search words", .maximumCount(8))
    var searchTerms: [String]

    var favoritesOnly: Bool

    @Guide(description: "Maximum distance in metres, or -1", .range(-1...5_000))
    var maxDistanceMeters: Int

    var orderedSequence: Bool

    var interpretation: PlannerInterpretation {
        PlannerInterpretation(
            localDay: localDay.isEmpty ? nil : localDay,
            earliestMinute: earliestMinute < 0 ? nil : earliestMinute,
            latestMinute: latestMinute < 0 ? nil : latestMinute,
            spansNextDay: spansNextDay,
            categoryTerms: categoryTerms,
            venueTerms: venueTerms,
            searchTerms: searchTerms,
            favoritesOnly: favoritesOnly,
            maxDistanceMeters: maxDistanceMeters < 0 ? nil : Double(maxDistanceMeters),
            orderedSequence: orderedSequence
        )
    }
}

@available(iOS 26.0, *)
private enum FoundationModelsInterpreter {
    static func interpret(_ query: String, catalog: AgendaCatalog, locale: Locale) async -> PlannerInterpretation? {
        let model = SystemLanguageModel.default
        guard model.availability == .available, model.supportsLocale(locale) else { return nil }
        let allowedCategories = (AgendaEventType.allCases.map(\.rawValue) + AgendaCatalog.allowedTags).sorted()
        let session = LanguageModelSession(model: model, tools: [], instructions: """
            Extract only agenda constraints from Catalan, Spanish, or English text.
            Allowed days: \(catalog.festivalDays().joined(separator: ", ")).
            Allowed category and genre tokens: \(allowedCategories.joined(separator: ", ")).
            Use -1 when a numeric constraint is absent. Never output event IDs, facts, titles, explanations, or recommendations.
            """)
        do {
            let response = try await session.respond(to: query, generating: FoundationPlannerOutput.self)
            return response.content.interpretation.validated(in: catalog)
        } catch {
            return nil
        }
    }
}
#endif
#endif
