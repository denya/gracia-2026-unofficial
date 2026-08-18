import CoreLocation
import Foundation

#if AGENDA_DESTINATION && AGENDA_PLANNER
enum ParserKind: String, Codable {
    case standard
    case onDeviceIntelligence

    var title: String {
        switch self {
        case .standard: "Standard search"
        case .onDeviceIntelligence: "On-device intelligence"
        }
    }
}

enum PlannerConstraintKind: String, Codable, CaseIterable {
    case day
    case time
    case category
    case venue
    case favorites
    case distance
    case sequence
    case search
}

struct PlannerConstraint: Equatable, Identifiable {
    let kind: PlannerConstraintKind
    let title: String
    var id: PlannerConstraintKind { kind }
}

struct PlannerLocation: Codable, Equatable {
    let latitude: Double
    let longitude: Double

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

struct PlannerContext: Equatable {
    var selectedDay: String?
    var selectedTypes: Set<AgendaEventType>
    var scope: AgendaScope
    var searchText: String
    var favoriteIDs: Set<String>
    var location: PlannerLocation?

    static let empty = PlannerContext(
        selectedDay: nil,
        selectedTypes: [],
        scope: .all,
        searchText: "",
        favoriteIDs: [],
        location: nil
    )
}

struct PlannerInterpretation: Codable, Equatable {
    var localDay: String?
    var earliestMinute: Int?
    var latestMinute: Int?
    var spansNextDay: Bool
    var categoryTerms: [String]
    var venueTerms: [String]
    var searchTerms: [String]
    var favoritesOnly: Bool
    var maxDistanceMeters: Double?
    var orderedSequence: Bool

    static let empty = PlannerInterpretation(
        localDay: nil,
        earliestMinute: nil,
        latestMinute: nil,
        spansNextDay: false,
        categoryTerms: [],
        venueTerms: [],
        searchTerms: [],
        favoritesOnly: false,
        maxDistanceMeters: nil,
        orderedSequence: false
    )

    mutating func remove(_ kind: PlannerConstraintKind) {
        switch kind {
        case .day: localDay = nil
        case .time:
            earliestMinute = nil
            latestMinute = nil
            spansNextDay = false
        case .category: categoryTerms = []
        case .venue: venueTerms = []
        case .favorites: favoritesOnly = false
        case .distance: maxDistanceMeters = nil
        case .sequence: orderedSequence = false
        case .search: searchTerms = []
        }
    }

    func validated(in catalog: AgendaCatalog) -> PlannerInterpretation? {
        guard localDay.map(Set(catalog.festivalDays()).contains) ?? true,
              earliestMinute.map({ (0...1_439).contains($0) }) ?? true,
              latestMinute.map({ (0...1_439).contains($0) }) ?? true,
              categoryTerms.count <= 8,
              venueTerms.count <= 8,
              searchTerms.count <= 8,
              maxDistanceMeters.map({ (50...5_000).contains($0) }) ?? true else { return nil }
        if spansNextDay {
            guard let earliestMinute, let latestMinute, earliestMinute > latestMinute else { return nil }
        } else if let earliestMinute, let latestMinute, earliestMinute > latestMinute {
            return nil
        }

        let allowedCategories = Dictionary(uniqueKeysWithValues:
            (AgendaEventType.allCases.map(\.rawValue) + AgendaCatalog.allowedTags).map { ($0.plannerTokenKey, $0) }
        )
        let normalizedCategories = categoryTerms.compactMap { allowedCategories[$0.plannerTokenKey] }
        guard normalizedCategories.count == categoryTerms.count else { return nil }

        let venues = Set(catalog.venueByID.values.map { $0.name.agendaSearchKey })
        let normalizedVenues = venueTerms.map(\.agendaSearchKey)
        guard normalizedVenues.allSatisfy(venues.contains) else { return nil }

        let terms = searchTerms.map { $0.agendaSearchKey }.filter { !$0.isEmpty }
        guard terms.count == searchTerms.count,
              terms.allSatisfy({ $0.count <= 80 && !$0.hasPrefix("fmg26-") }) else { return nil }

        var result = self
        result.categoryTerms = Array(Set(normalizedCategories)).sorted()
        result.venueTerms = Array(Set(normalizedVenues)).sorted()
        result.searchTerms = Array(Set(terms)).sorted()
        return result
    }

    func grounded(query: String, in catalog: AgendaCatalog, now: Date) -> PlannerInterpretation? {
        guard let value = validated(in: catalog) else { return nil }
        let standard = DeterministicAgendaPlanner(catalog: catalog).plan(
            query: query,
            context: .empty,
            now: now
        ).interpretation
        guard value.localDay == standard.localDay,
              value.earliestMinute == standard.earliestMinute,
              value.latestMinute == standard.latestMinute,
              value.spansNextDay == standard.spansNextDay,
              Set(value.categoryTerms) == Set(standard.categoryTerms),
              Set(value.venueTerms) == Set(standard.venueTerms),
              Set(value.searchTerms) == Set(standard.searchTerms),
              value.favoritesOnly == standard.favoritesOnly,
              value.maxDistanceMeters == standard.maxDistanceMeters,
              value.orderedSequence == standard.orderedSequence else { return nil }
        return value
    }
}

struct PlanResult: Equatable {
    let interpretation: PlannerInterpretation
    let eventIDs: [AgendaEvent.ID]
    let constraints: [PlannerConstraint]
    let explanation: String
    let rejectedConstraints: [String]
    let relaxations: [PlannerConstraintKind]
    let parser: ParserKind
}

struct DeterministicAgendaPlanner {
    let catalog: AgendaCatalog

    func plan(query: String, context: PlannerContext, now: Date) -> PlanResult {
        let parsed = parse(query: query, context: context, now: now)
        var effectiveContext = context
        if parsed.rejectedDay { effectiveContext.selectedDay = nil }
        return result(
            interpretation: parsed.interpretation,
            context: effectiveContext,
            parser: .standard,
            rejectedConstraints: parsed.rejected
        ) ?? PlanResult(
            interpretation: .empty,
            eventIDs: [],
            constraints: [],
            explanation: "The request could not be interpreted safely. Standard search used no inferred constraints.",
            rejectedConstraints: ["The request contained an invalid constraint."],
            relaxations: [],
            parser: .standard
        )
    }

    func plan(
        interpretation: PlannerInterpretation,
        context: PlannerContext,
        parser: ParserKind
    ) -> PlanResult? {
        guard let interpretation = interpretation.validated(in: catalog) else { return nil }
        return result(
            interpretation: interpretation,
            context: context,
            parser: parser,
            rejectedConstraints: []
        )
    }

    private func result(
        interpretation: PlannerInterpretation,
        context: PlannerContext,
        parser: ParserKind,
        rejectedConstraints: [String]
    ) -> PlanResult? {
        guard let interpretation = interpretation.validated(in: catalog) else { return nil }
        let values = catalog.events.filter { event in
            guard event.status != .cancelled,
                  event.status != .postponed,
                  matchesDay(event, interpretation: interpretation, context: context),
                  context.selectedTypes.isEmpty || context.selectedTypes.contains(event.type),
                  context.searchText.isEmpty || event.matches(context.searchText),
                  matchesScope(event, context: context),
                  matchesCategory(event, terms: interpretation.categoryTerms),
                  matchesVenue(event, terms: interpretation.venueTerms),
                  interpretation.searchTerms.allSatisfy(event.matches),
                  matchesDistance(event, interpretation: interpretation, context: context),
                  matchesTime(event, interpretation: interpretation) else { return false }
            return !interpretation.favoritesOnly || context.favoriteIDs.contains(event.id)
        }
        let sorted = values.sorted { left, right in
            rank(left, interpretation: interpretation, context: context)
                < rank(right, interpretation: interpretation, context: context)
        }
        let constraints = constraints(for: interpretation, context: context)
        let relaxations = sorted.isEmpty
            ? [.search, .distance, .venue, .category, .time, .day, .favorites].filter { kind in
                constraints.contains { $0.kind == kind }
            }
            : []
        let explanation = if rejectedConstraints.isEmpty {
            "Showing \(sorted.count) match\(sorted.count == 1 ? "" : "es") from the current sourced agenda."
        } else {
            rejectedConstraints.joined(separator: " ") + " Other constraints were applied."
        }
        return PlanResult(
            interpretation: interpretation,
            eventIDs: sorted.map(\.id),
            constraints: constraints,
            explanation: explanation,
            rejectedConstraints: rejectedConstraints,
            relaxations: relaxations,
            parser: parser
        )
    }

    private func parse(query: String, context: PlannerContext, now: Date) -> (
        interpretation: PlannerInterpretation,
        rejected: [String],
        rejectedDay: Bool
    ) {
        var value = PlannerInterpretation.empty
        var rejected: [String] = []
        var working = query.agendaSearchKey

        let parsedDay = parseDay(in: &working, now: now, rejected: &rejected)
        if let day = parsedDay.day { value.localDay = day }
        parseTime(in: &working, interpretation: &value, rejected: &rejected)
        parseDistance(in: &working, interpretation: &value, rejected: &rejected)
        parseFlags(in: &working, interpretation: &value)
        value.categoryTerms = parseCategories(in: &working)
        value.venueTerms = parseVenues(in: &working)
        value.searchTerms = remainingTerms(in: working)

        if value.localDay == nil, context.selectedDay == nil,
           let first = catalog.festivalDays().first, first >= AgendaTime.festivalDayString(for: now) {
            value.localDay = nil
        }
        return (value, rejected, parsedDay.rejected)
    }

    private func parseDay(
        in working: inout String,
        now: Date,
        rejected: inout [String]
    ) -> (day: String?, rejected: Bool) {
        let days = catalog.festivalDays()
        let today = AgendaTime.festivalDayString(for: now)
        let relative: [(phrases: [String], offset: Int)] = [
            (["today", "avui", "hoy"], 0),
            (["tomorrow", "dema", "manana"], 1)
        ]
        for entry in relative {
            if let phrase = entry.phrases.first(where: {
                guard $0 == "manana", containsPhrase(working, "por la manana") else { return containsPhrase(working, $0) }
                return phraseCount("manana", in: working) > 1
            }) {
                consume(phrase, in: &working)
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = AgendaTime.zone
                let base = AgendaTime.parse(today + "T12:00:00+02:00")!
                let target = calendar.date(byAdding: .day, value: entry.offset, to: base)!
                let day = AgendaTime.festivalDayString(for: target)
                guard days.contains(day) else {
                    rejected.append("That relative day falls outside the festival agenda.")
                    return (nil, true)
                }
                return (day, false)
            }
        }

        for day in days {
            let number = String(Int(day.suffix(2))!)
            let phrases = [day, "\(number) august", "\(number) agost", "\(number) agosto"]
            if let phrase = phrases.first(where: { containsPhrase(working, $0) }) {
                consume(phrase, in: &working)
                return (day, false)
            }
        }

        let weekdayTerms = [
            1: ["sunday", "diumenge", "domingo"],
            2: ["monday", "dilluns", "lunes"],
            3: ["tuesday", "dimarts", "martes"],
            4: ["wednesday", "dimecres", "miercoles"],
            5: ["thursday", "dijous", "jueves"],
            6: ["friday", "divendres", "viernes"],
            7: ["saturday", "dissabte", "sabado"]
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AgendaTime.zone
        for (weekday, terms) in weekdayTerms {
            guard let term = terms.first(where: { containsPhrase(working, $0) }) else { continue }
            consume(term, in: &working)
            let matches = days.filter { day in
                AgendaTime.parse(day + "T12:00:00+02:00").map { calendar.component(.weekday, from: $0) == weekday } == true
            }
            guard matches.count == 1 else {
                rejected.append("That weekday is ambiguous in the festival range; choose a date.")
                return (nil, true)
            }
            return (matches[0], false)
        }
        return (nil, false)
    }

    private func parseTime(
        in working: inout String,
        interpretation: inout PlannerInterpretation,
        rejected: inout [String]
    ) {
        let semantic: [(terms: [String], earliest: Int, latest: Int, wraps: Bool)] = [
            (["morning", "mati", "manana"], 6 * 60, 12 * 60, false),
            (["afternoon", "tarda", "tarde"], 12 * 60, 18 * 60, false),
            (["evening", "vespre"], 18 * 60, 1_439, false),
            (["night", "nit", "noche"], 22 * 60, 6 * 60, true)
        ]
        for window in semantic {
            if let term = window.terms.first(where: { containsPhrase(working, $0) }) {
                consume(term, in: &working)
                interpretation.earliestMinute = window.earliest
                interpretation.latestMinute = window.latest
                interpretation.spansNextDay = window.wraps
                break
            }
        }

        let rangePattern = #"\b(?:from|de|des de|desde|entre)?\s*(\d{1,2})(?:(?::|h)(\d{2})?)?\s*(?:-|–|to|fins a|hasta|a)\s*(\d{1,2})(?:(?::|h)(\d{2})?)?\b"#
        if let match = regex(rangePattern, in: working),
           let start = minute(hour: match.groups[0], minute: match.groups[1]),
           let end = minute(hour: match.groups[2], minute: match.groups[3]) {
            let nextDayTerms = ["next day", "dia siguiente", "l'endema", "endema", "dia seguent", "l'endemà"]
            let nextDay = nextDayTerms.contains { containsPhrase(working, $0) }
            consume(match.text, in: &working)
            nextDayTerms.filter { containsPhrase(working, $0) }.forEach { consume($0, in: &working) }
            if start > end && !nextDay {
                interpretation.earliestMinute = nil
                interpretation.latestMinute = nil
                interpretation.spansNextDay = false
                rejected.append("The explicit time range is reversed; add next-day wording or change the times.")
            } else {
                interpretation.earliestMinute = start
                interpretation.latestMinute = end
                interpretation.spansNextDay = start > end
            }
            return
        }

        let after = regex(#"\b(?:after|despres de|despues de|a partir de|des de|desde)\s+(\d{1,2})(?:(?::|h)(\d{2})?)?\b"#, in: working)
        let before = regex(#"\b(?:before|abans de|antes de|fins a|hasta)\s+(\d{1,2})(?:(?::|h)(\d{2})?)?\b"#, in: working)
        if let after, let minute = minute(hour: after.groups[0], minute: after.groups[1]) {
            interpretation.earliestMinute = minute
            consume(after.text, in: &working)
        }
        if let before, let minute = minute(hour: before.groups[0], minute: before.groups[1]) {
            interpretation.latestMinute = minute
            consume(before.text, in: &working)
        }
        if let start = interpretation.earliestMinute,
           let end = interpretation.latestMinute,
           start > end,
           !interpretation.spansNextDay {
            interpretation.earliestMinute = nil
            interpretation.latestMinute = nil
            rejected.append("The explicit time range is reversed; add next-day wording or change the times.")
        }

        if interpretation.earliestMinute == nil, interpretation.latestMinute == nil,
           let exact = regex(#"\b(?:at|a les|a las)\s+(\d{1,2})(?:(?::|h)(\d{2})?)?\b"#, in: working),
           let minute = minute(hour: exact.groups[0], minute: exact.groups[1]) {
            interpretation.earliestMinute = minute
            interpretation.latestMinute = (minute + 60) % 1_440
            interpretation.spansNextDay = minute + 60 >= 1_440
            consume(exact.text, in: &working)
        }
    }

    private func parseDistance(
        in working: inout String,
        interpretation: inout PlannerInterpretation,
        rejected: inout [String]
    ) {
        if let match = regex(#"\b(\d+(?:[.,]\d+)?)\s*(km|m)\b"#, in: working),
           let amount = Double(match.groups[0]?.replacingOccurrences(of: ",", with: ".") ?? "") {
            let meters = match.groups[1] == "km" ? amount * 1_000 : amount
            if (50...5_000).contains(meters) {
                interpretation.maxDistanceMeters = meters
            } else {
                rejected.append("Distance must be between 50 m and 5 km.")
            }
            consume(match.text, in: &working)
            ["within", "dins de", "dentro de"].filter { containsPhrase(working, $0) }.forEach { consume($0, in: &working) }
        }
        let nearby = ["nearby", "near", "a prop", "cerca", "proper", "propera"]
        if let term = nearby.first(where: { containsPhrase(working, $0) }) {
            interpretation.maxDistanceMeters = interpretation.maxDistanceMeters ?? 1_000
            consume(term, in: &working)
        }
    }

    private func parseFlags(in working: inout String, interpretation: inout PlannerInterpretation) {
        let favorites = ["favorites only", "favourites only", "favorits", "favoritos"]
        if let term = favorites.first(where: { containsPhrase(working, $0) }) {
            interpretation.favoritesOnly = true
            consume(term, in: &working)
        }
        let sequence = ["then", "despres", "después", "luego"]
        if let term = sequence.first(where: { containsPhrase(working, $0) }) {
            interpretation.orderedSequence = true
            consume(term, in: &working)
        }
    }

    private func parseCategories(in working: inout String) -> [String] {
        let types: [(AgendaEventType, [String])] = [
            (.music, ["music", "musica"]),
            (.culture, ["culture", "cultura"]),
            (.parade, ["parade", "cercavila", "desfile"]),
            (.workshop, ["workshop", "taller"]),
            (.family, ["family", "familia", "familiar"]),
            (.foodCommunity, ["food", "menjar", "comida", "community", "comunitat", "comunidad"]),
            (.sport, ["sport", "esport", "deporte"])
        ]
        var values: [String] = []
        for (type, terms) in types where terms.contains(where: { containsPhrase(working, $0) }) {
            values.append(type.rawValue)
            terms.filter { containsPhrase(working, $0) }.forEach { consume($0, in: &working) }
        }
        for tag in AgendaCatalog.allowedTags.sorted() {
            let aliases = [tag, tag.replacingOccurrences(of: "-", with: " ")]
            guard let alias = aliases.first(where: { containsPhrase(working, $0) }) else { continue }
            values.append(tag)
            consume(alias, in: &working)
        }
        return Array(Set(values)).sorted()
    }

    private func parseVenues(in working: inout String) -> [String] {
        let venues = catalog.venueByID.values.sorted { $0.name.count > $1.name.count }
        var values: [String] = []
        for venue in venues {
            let key = venue.name.agendaSearchKey
            if containsPhrase(working, key) {
                values.append(key)
                consume(key, in: &working)
            }
        }
        return Array(Set(values)).sorted()
    }

    private func remainingTerms(in value: String) -> [String] {
        let stop = Set([
            "a", "an", "and", "amb", "alguna", "algo", "at", "de", "del", "divertido", "divertida",
            "el", "en", "for", "fun", "i", "la", "les", "los", "of", "on", "or", "per", "por",
            "que", "something", "the", "una", "un", "y"
        ])
        let tokens = value.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Array(Set(tokens.filter { $0.count > 1 && !stop.contains($0) })).sorted()
    }

    private func matchesDay(_ event: AgendaEvent, interpretation: PlannerInterpretation, context: PlannerContext) -> Bool {
        guard let requested = interpretation.localDay ?? context.selectedDay else { return true }
        return event.schedule.startDate.map(AgendaTime.festivalDayString) == requested
    }

    private func matchesScope(_ event: AgendaEvent, context: PlannerContext) -> Bool {
        switch context.scope {
        case .all: true
        case .favorites: context.favoriteIDs.contains(event.id)
        case .nearby:
            context.location.map { event.venue.coordinate.location.distance(from: $0.location) <= 1_000 } ?? false
        }
    }

    private func matchesCategory(_ event: AgendaEvent, terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        let keys = Set(terms.map(\.plannerTokenKey))
        return keys.contains(event.type.rawValue.plannerTokenKey)
            || !keys.isDisjoint(with: event.tags.map(\.plannerTokenKey))
    }

    private func matchesVenue(_ event: AgendaEvent, terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        return terms.contains(event.venue.name.agendaSearchKey)
    }

    private func matchesDistance(_ event: AgendaEvent, interpretation: PlannerInterpretation, context: PlannerContext) -> Bool {
        guard let maximum = interpretation.maxDistanceMeters else { return true }
        return context.location.map { event.venue.coordinate.location.distance(from: $0.location) <= maximum } ?? false
    }

    private func matchesTime(_ event: AgendaEvent, interpretation: PlannerInterpretation) -> Bool {
        guard interpretation.earliestMinute != nil || interpretation.latestMinute != nil,
              let start = event.schedule.startDate else { return true }
        let day = AgendaTime.festivalDayString(for: start)
        guard let dayStart = AgendaTime.parse(day + "T00:00:00+02:00") else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AgendaTime.zone
        let earliest = interpretation.earliestMinute ?? 6 * 60
        let latest = interpretation.latestMinute
        let festivalMinute = { (minute: Int) in minute < 6 * 60 ? minute + 24 * 60 : minute }
        let startOffset = festivalMinute(earliest)
        var endOffset = latest == nil || latest == 1_439
            ? 30 * 60
            : festivalMinute(latest ?? 6 * 60)
        if interpretation.earliestMinute == nil, latest == 6 * 60 { endOffset = 30 * 60 }
        if interpretation.spansNextDay, let latest, latest >= 6 * 60 { endOffset += 24 * 60 }
        if endOffset <= startOffset {
            guard earliest < 6 * 60, (latest ?? 0) >= 6 * 60, !interpretation.spansNextDay else { return false }
            endOffset = 30 * 60
        }
        guard let windowStart = calendar.date(byAdding: .minute, value: startOffset, to: dayStart),
              let windowEnd = calendar.date(byAdding: .minute, value: endOffset, to: dayStart) else { return false }
        let end = event.schedule.endDate ?? start.addingTimeInterval(1)
        return start < windowEnd && end > windowStart
    }

    private func rank(
        _ event: AgendaEvent,
        interpretation: PlannerInterpretation,
        context: PlannerContext
    ) -> PlannerRank {
        let title = event.title.agendaSearchKey
        let text = interpretation.searchTerms.reduce(0) { score, term in
            if title == term { return score - 20 }
            if title.hasPrefix(term) { return score - 10 }
            if title.contains(term) { return score - 5 }
            return score
        }
        let favorite = context.favoriteIDs.contains(event.id) ? -1 : 0
        let categoryKeys = Set(interpretation.categoryTerms.map(\.plannerTokenKey))
        let category = categoryKeys.contains(event.type.rawValue.plannerTokenKey)
            || !categoryKeys.isDisjoint(with: event.tags.map(\.plannerTokenKey)) ? -1 : 0
        let venue = interpretation.venueTerms.contains(event.venue.name.agendaSearchKey) ? -1 : 0
        return PlannerRank(
            text: text,
            favorite: favorite,
            category: category,
            venue: venue,
            start: event.schedule.startDate ?? .distantFuture,
            title: title,
            id: event.id
        )
    }

    private func constraints(for interpretation: PlannerInterpretation, context: PlannerContext) -> [PlannerConstraint] {
        var values: [PlannerConstraint] = []
        if let day = interpretation.localDay ?? context.selectedDay {
            values.append(.init(kind: .day, title: day))
        }
        if interpretation.earliestMinute != nil || interpretation.latestMinute != nil {
            let start = interpretation.earliestMinute.map(formatMinute) ?? "06:00"
            let endsAtFestivalBoundary = interpretation.latestMinute == nil || interpretation.latestMinute == 1_439
            let end = endsAtFestivalBoundary ? "06:00" : interpretation.latestMinute.map(formatMinute) ?? "06:00"
            let crossesMidnight = interpretation.spansNextDay || endsAtFestivalBoundary
            values.append(.init(kind: .time, title: "\(start)–\(end)" + (crossesMidnight ? " next day" : "")))
        }
        let categories = context.selectedTypes.map(\.title).sorted() + interpretation.categoryTerms
        if !categories.isEmpty { values.append(.init(kind: .category, title: categories.joined(separator: ", "))) }
        if !interpretation.venueTerms.isEmpty {
            let byKey = Dictionary(uniqueKeysWithValues: catalog.venueByID.values.map { ($0.name.agendaSearchKey, $0.name) })
            values.append(.init(kind: .venue, title: interpretation.venueTerms.compactMap { byKey[$0] }.joined(separator: ", ")))
        }
        if context.scope == .favorites || interpretation.favoritesOnly {
            values.append(.init(kind: .favorites, title: "Favorites"))
        }
        if context.scope == .nearby || interpretation.maxDistanceMeters != nil {
            let meters = interpretation.maxDistanceMeters ?? 1_000
            values.append(.init(kind: .distance, title: meters >= 1_000 ? "Within \(meters / 1_000) km" : "Within \(Int(meters)) m"))
        }
        if interpretation.orderedSequence { values.append(.init(kind: .sequence, title: "In time order")) }
        let search = ([context.searchText] + interpretation.searchTerms).filter { !$0.isEmpty }
        if !search.isEmpty { values.append(.init(kind: .search, title: search.joined(separator: ", "))) }
        return values
    }

    private func formatMinute(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private func minute(hour: String?, minute: String?) -> Int? {
        guard let hour, let hours = Int(hour), (0...23).contains(hours) else { return nil }
        let minutes = Int(minute ?? "0") ?? 0
        guard (0...59).contains(minutes) else { return nil }
        return hours * 60 + minutes
    }

    private func containsPhrase(_ value: String, _ phrase: String) -> Bool {
        value.range(of: "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: phrase))(?![\\p{L}\\p{N}])", options: .regularExpression) != nil
    }

    private func phraseCount(_ phrase: String, in value: String) -> Int {
        let pattern = "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: phrase))(?![\\p{L}\\p{N}])"
        return (try? NSRegularExpression(pattern: pattern).numberOfMatches(
            in: value,
            range: NSRange(value.startIndex..., in: value)
        )) ?? 0
    }

    private func consume(_ phrase: String, in value: inout String) {
        let pattern = "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: phrase))(?![\\p{L}\\p{N}])"
        guard let range = value.range(of: pattern, options: .regularExpression) else { return }
        value.replaceSubrange(range, with: " ")
    }

    private func regex(_ pattern: String, in value: String) -> (text: String, groups: [String?])? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
              let range = Range(match.range, in: value) else { return nil }
        let groups = (1..<match.numberOfRanges).map { index -> String? in
            guard match.range(at: index).location != NSNotFound,
                  let range = Range(match.range(at: index), in: value) else { return nil }
            return String(value[range])
        }
        return (String(value[range]), groups)
    }
}

private struct PlannerRank: Comparable {
    let text: Int
    let favorite: Int
    let category: Int
    let venue: Int
    let start: Date
    let title: String
    let id: String

    static func < (left: PlannerRank, right: PlannerRank) -> Bool {
        if left.text != right.text { return left.text < right.text }
        if left.favorite != right.favorite { return left.favorite < right.favorite }
        if left.category != right.category { return left.category < right.category }
        if left.venue != right.venue { return left.venue < right.venue }
        if left.start != right.start { return left.start < right.start }
        if left.title != right.title { return left.title < right.title }
        return left.id < right.id
    }
}

private extension String {
    var plannerTokenKey: String {
        agendaSearchKey.replacingOccurrences(of: "-", with: " ")
    }
}
#endif
