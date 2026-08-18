import CoreLocation
import Foundation

#if AGENDA_DESTINATION
enum AgendaEventType: String, Codable, CaseIterable, Identifiable {
    case music
    case culture
    case parade
    case workshop
    case family
    case foodCommunity = "food-community"
    case sport
    case other

    var id: Self { self }

    var title: String {
        switch self {
        case .music: "Music"
        case .culture: "Culture"
        case .parade: "Parade"
        case .workshop: "Workshop"
        case .family: "Family"
        case .foodCommunity: "Food & community"
        case .sport: "Sport"
        case .other: "Other"
        }
    }
}

enum AgendaEventStatus: String, Codable {
    case scheduled
    case rescheduled
    case cancelled
    case postponed
}

enum AgendaTombstoneStatus: String, Codable {
    case cancelled
    case postponed
    case superseded
}

enum AgendaVerificationStatus: String, Codable {
    case verified
    case provisional
    case disputed

    var title: String {
        switch self {
        case .verified: "Verified"
        case .provisional: "Provisional"
        case .disputed: "Disputed"
        }
    }
}

enum AgendaEndStatus: String, Codable {
    case sourceProvided = "source-provided"
    case estimated
    case unknown
}

enum AgendaPhase: String {
    case cancelled
    case postponed
    case upcoming
    case happening
    case started
    case passed

    var icon: String {
        switch self {
        case .cancelled: "xmark.circle"
        case .postponed: "pause.circle"
        case .upcoming: "clock"
        case .happening: "dot.radiowaves.left.and.right"
        case .started: "play.circle"
        case .passed: "checkmark.circle"
        }
    }
}

struct AgendaCoverage: Codable, Hashable {
    let status: String
    let note: String
}

struct AgendaRights: Codable, Hashable {
    let basis: String
    let license: String?
    let note: String
}

struct AgendaSource: Codable, Hashable, Identifiable {
    let id: String
    let publisher: String
    let kind: String
    let authorityRank: Int
    let url: URL
    let retrievedAt: String
    let publishedAt: String?
    let updatedAt: String?
    let locator: String
    let contentSha256: String?
    let etag: String?
    let rights: AgendaRights
}

struct AgendaCoordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    let sourceId: String

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}

struct AgendaVenue: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let streetAddress: String?
    let placeId: String?
    let coordinate: AgendaCoordinate
}

struct AgendaSchedule: Codable, Hashable {
    let start: String
    let end: String?
    let endStatus: AgendaEndStatus
    let timezone: String

    var startDate: Date? { AgendaTime.parse(start) }
    var endDate: Date? { end.flatMap(AgendaTime.parse) }
}

struct AgendaVerification: Codable, Hashable {
    let status: AgendaVerificationStatus
    let lastVerifiedAt: String
    let note: String
}

struct AgendaClaimObserved: Codable, Hashable {
    let title: String?
    let start: String?
    let end: String?
    let venueName: String?
    let status: String?
}

struct AgendaClaim: Codable, Hashable {
    let sourceId: String
    let outcome: String
    let observed: AgendaClaimObserved
    let note: String
}

struct AgendaEvent: Codable, Hashable, Identifiable {
    let id: String
    let revision: Int
    let title: String
    let summaryOriginal: String
    let schedule: AgendaSchedule
    let venue: AgendaVenue
    let type: AgendaEventType
    let tags: [String]
    let performers: [String]
    let sourceIds: [String]
    let claims: [AgendaClaim]
    let status: AgendaEventStatus
    let statusNote: String?
    let supersedesEventId: String?
    let verification: AgendaVerification

    var isChanged: Bool { revision > 1 || status == .rescheduled }

    func phase(at now: Date) -> AgendaPhase {
        if status == .cancelled { return .cancelled }
        if status == .postponed { return .postponed }
        guard let start = schedule.startDate else { return .passed }
        guard now >= start else { return .upcoming }
        if let end = schedule.endDate {
            return now < end ? .happening : .passed
        }
        return now < AgendaTime.unknownEndCutoff(after: start) ? .started : .passed
    }

    func phaseTitle(at now: Date) -> String {
        switch phase(at: now) {
        case .cancelled: "Cancelled"
        case .postponed: "Postponed"
        case .upcoming: "Upcoming"
        case .happening:
            verification.status == .verified ? "Happening now" : "Scheduled now · \(verification.status.title.lowercased())"
        case .started:
            schedule.startDate.map { "Started at \(AgendaTime.time($0))" } ?? "Started"
        case .passed: "Ended"
        }
    }

    func matches(_ query: String) -> Bool {
        let needle = query.agendaSearchKey
        guard !needle.isEmpty else { return true }
        return [title, venue.name, venue.streetAddress, summaryOriginal, type.title]
            .compactMap { $0?.agendaSearchKey }
            .contains { $0.contains(needle) }
            || performers.contains { $0.agendaSearchKey.contains(needle) }
            || tags.contains { $0.agendaSearchKey.contains(needle) }
    }
}

struct AgendaTombstone: Codable, Hashable, Identifiable {
    let id: String
    let revision: Int
    let festivalDay: String
    let formerTitle: String
    let formerStart: String
    let formerVenueId: String
    let formerVenueName: String
    let status: AgendaTombstoneStatus
    let reason: String
    let replacementEventId: String?
    let sourceIds: [String]
    let claims: [AgendaClaim]
}

struct AgendaCatalog: Codable, Hashable {
    static let supportedSchemaVersion = "1.0.0"
    static let forwardSchemaVersion = "1.1.0"
    static let maximumTombstones = 100
    static let supportedSchemaVersions: Set<String> = [supportedSchemaVersion, forwardSchemaVersion]
    static let allowedTags: Set<String> = [
        "accessible", "blues", "circus", "comedy", "community", "dance",
        "digital-fabrication", "electronic", "fair", "festival", "folk",
        "history", "market", "metal", "rock", "rumba", "sardana",
        "sustainability", "swing"
    ]
    static let allowedSourceKinds: Set<String> = [
        "official-web", "official-pdf", "organizer-web", "venue-web",
        "commission-social", "media", "specialist-listing", "map-data"
    ]
    static let allowedRightsBases: Set<String> = ["facts-only", "open-license", "permission", "unknown"]
    static let allowedVenueKinds: Set<String> = ["street", "square", "park", "building", "route", "other"]
    static let allowedClaimOutcomes: Set<String> = ["accepted", "corroborating", "conflicting", "rejected"]
    static let allowedObservedStatuses: Set<String> = ["scheduled", "rescheduled", "cancelled", "postponed", "unknown"]

    let schemaVersion: String
    let edition: Int
    let timezone: String
    let generatedAt: String
    let lastVerifiedAt: String
    let coverage: AgendaCoverage
    let sources: [AgendaSource]
    let events: [AgendaEvent]
    let tombstones: [AgendaTombstone]?

    static func load(bundle: Bundle = .main) throws -> (AgendaCatalog, Data) {
        guard let url = bundle.url(forResource: "Agenda2026", withExtension: "json") else {
            throw AgendaError.missingResource
        }
        let data = try Data(contentsOf: url)
        return (try decode(data), data)
    }

    static func decode(_ data: Data) throws -> AgendaCatalog {
        try validateShape(data)
        let catalog = try JSONDecoder().decode(AgendaCatalog.self, from: data)
        try catalog.validate()
        return catalog
    }

    var sourceByID: [String: AgendaSource] {
        Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
    }

    var venueByID: [String: AgendaVenue] {
        Dictionary(grouping: events.map(\.venue), by: \.id).compactMapValues(\.first)
    }

    func festivalDays() -> [String] {
        Array(Set(
            events.compactMap { $0.schedule.startDate.map(AgendaTime.festivalDayString) }
                + (tombstones ?? []).map(\.festivalDay)
        )).sorted()
    }

    func isStale(at now: Date, maximumAge: TimeInterval = 8 * 60 * 60) -> Bool {
        guard let lastVerified = AgendaTime.parse(lastVerifiedAt) else { return true }
        return now.timeIntervalSince(lastVerified) > maximumAge
    }

    func hasTrustedSources(matching bundled: AgendaCatalog) -> Bool {
        let trusted = bundled.sourceByID
        return sources.allSatisfy { candidate in
            guard let prior = trusted[candidate.id] else { return false }
            return candidate.publisher == prior.publisher
                && candidate.kind == prior.kind
                && candidate.authorityRank == prior.authorityRank
                && candidate.url == prior.url
                && candidate.rights == prior.rights
        }
    }

    private func validate() throws {
        guard Self.supportedSchemaVersions.contains(schemaVersion),
              edition == 2026,
              timezone == AgendaTime.zone.identifier,
              coverage.status == "partial" || coverage.status == "complete",
              !coverage.note.isEmpty,
              AgendaTime.parse(generatedAt) != nil,
              AgendaTime.parse(lastVerifiedAt) != nil,
              !sources.isEmpty,
              !events.isEmpty,
              Set(sources.map(\.id)).count == sources.count,
              Set(events.map(\.id)).count == events.count else {
            throw AgendaError.invalidData
        }
        if schemaVersion == Self.supportedSchemaVersion {
            guard tombstones == nil else { throw AgendaError.invalidData }
        } else {
            guard let tombstones,
                  tombstones.count <= Self.maximumTombstones,
                  Set(tombstones.map(\.id)).count == tombstones.count,
                  Set(tombstones.map(\.id)).isDisjoint(with: Set(events.map(\.id))) else {
                throw AgendaError.invalidData
            }
        }
        let sourceByID = sourceByID
        let eventIDs = Set(events.map(\.id))
        let tombstoneIDs = Set((tombstones ?? []).map(\.id))
        var fingerprints: Set<String> = []
        var venues: [String: AgendaVenue] = [:]
        for source in sources {
            guard source.url.scheme?.lowercased() == "https",
                  (1...5).contains(source.authorityRank),
                  Self.allowedSourceKinds.contains(source.kind),
                  Self.allowedRightsBases.contains(source.rights.basis),
                  AgendaTime.parse(source.retrievedAt) != nil else {
                throw AgendaError.invalidData
            }
        }
        for event in events {
            let parsedEnd = event.schedule.end.flatMap(AgendaTime.parse)
            guard event.id.range(of: #"^fmg26-[0-9]{8}-[0-9]{4}-[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
                  event.revision > 0,
                  (1...120).contains(event.title.count),
                  (1...240).contains(event.summaryOriginal.count),
                  event.schedule.timezone == timezone,
                  let start = AgendaTime.parse(event.schedule.start),
                  event.schedule.end == nil || parsedEnd != nil,
                  event.schedule.endStatus == .unknown ? event.schedule.end == nil : event.schedule.end != nil,
                  parsedEnd.map({ $0 > start }) ?? true,
                  event.venue.coordinate.latitude.isFinite,
                  event.venue.coordinate.longitude.isFinite,
                  (41.38...41.43).contains(event.venue.coordinate.latitude),
                  (2.13...2.19).contains(event.venue.coordinate.longitude),
                  Self.allowedVenueKinds.contains(event.venue.kind),
                  sourceByID[event.venue.coordinate.sourceId] != nil,
                  Set(event.sourceIds).count == event.sourceIds.count,
                  event.sourceIds.allSatisfy({ sourceByID[$0] != nil }),
                  event.claims.allSatisfy({ event.sourceIds.contains($0.sourceId) }),
                  event.claims.allSatisfy({
                      Self.allowedClaimOutcomes.contains($0.outcome)
                          && $0.observed.status.map(Self.allowedObservedStatuses.contains) ?? true
                  }),
                  Set(event.tags).isSubset(of: Self.allowedTags),
                  Set(event.tags).count == event.tags.count,
                  event.tags.count <= 8,
                  event.status == .scheduled || event.statusNote?.isEmpty == false,
                  event.supersedesEventId.map({ eventIDs.contains($0) || tombstoneIDs.contains($0) }) ?? true,
                  AgendaTime.parse(event.verification.lastVerifiedAt) != nil else {
                throw AgendaError.invalidData
            }
            let fingerprint = [event.title.agendaSearchKey, event.schedule.start, event.venue.id].joined(separator: "|")
            guard fingerprints.insert(fingerprint).inserted else { throw AgendaError.invalidData }
            if let existing = venues[event.venue.id], existing != event.venue { throw AgendaError.invalidData }
            venues[event.venue.id] = event.venue
            let accepted = event.claims.filter { $0.outcome == "accepted" }
            guard !accepted.isEmpty,
                  accepted.contains(where: {
                      Self.title($0.observed.title, supports: event.title, performers: event.performers)
                  }),
                  accepted.contains(where: { $0.observed.start == event.schedule.start }),
                  accepted.contains(where: { $0.observed.end == event.schedule.end }),
                  accepted.contains(where: { $0.observed.venueName?.agendaSearchKey == event.venue.name.agendaSearchKey }),
                  accepted.contains(where: { $0.observed.status == event.status.rawValue }),
                  !event.summaryOriginal.contains("<"),
                  !event.summaryOriginal.contains("http") else {
                throw AgendaError.invalidData
            }
            let strongClaims = event.claims.filter {
                $0.outcome != "rejected" && sourceByID[$0.sourceId].map { $0.authorityRank <= 2 } == true
            }
            let hasConflict = [
                Set(strongClaims.compactMap(\.observed.start)).count,
                Set(strongClaims.compactMap(\.observed.end)).count,
                Set(strongClaims.compactMap(\.observed.venueName)).count,
                Set(strongClaims.compactMap(\.observed.status)).count
            ].contains { $0 > 1 }
            guard hasConflict == (event.verification.status == .disputed) else { throw AgendaError.invalidData }
            if event.verification.status == .verified {
                let controllingClaim = event.claims.contains { claim in
                    guard claim.outcome == "accepted",
                          let source = sourceByID[claim.sourceId],
                          source.authorityRank <= 2,
                          source.kind != "map-data" else { return false }
                    return Self.title(claim.observed.title, supports: event.title, performers: event.performers)
                        && claim.observed.start == event.schedule.start
                        && claim.observed.end == event.schedule.end
                        && claim.observed.venueName?.agendaSearchKey == event.venue.name.agendaSearchKey
                        && claim.observed.status == event.status.rawValue
                }
                guard controllingClaim else { throw AgendaError.invalidData }
            }
        }
        for tombstone in tombstones ?? [] {
            guard tombstone.id.range(of: #"^fmg26-[0-9]{8}-[0-9]{4}-[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
                  tombstone.revision > 1,
                  tombstone.festivalDay.range(of: #"^2026-08-[0-9]{2}$"#, options: .regularExpression) != nil,
                  (1...120).contains(tombstone.formerTitle.count),
                  let formerStart = AgendaTime.parse(tombstone.formerStart),
                  AgendaTime.festivalDayString(for: formerStart) == tombstone.festivalDay,
                  !tombstone.formerVenueId.isEmpty,
                  (1...120).contains(tombstone.formerVenueName.count),
                  (1...240).contains(tombstone.reason.count),
                  Set(tombstone.sourceIds).count == tombstone.sourceIds.count,
                  !tombstone.sourceIds.isEmpty,
                  tombstone.sourceIds.allSatisfy({ sourceByID[$0] != nil }),
                  tombstone.claims.allSatisfy({ tombstone.sourceIds.contains($0.sourceId) }),
                  tombstone.claims.allSatisfy({ claim in
                      Self.allowedClaimOutcomes.contains(claim.outcome)
                          && claim.observed.status.map(Self.allowedObservedStatuses.contains) ?? true
                  }),
                  tombstone.status == .superseded
                    ? tombstone.replacementEventId.flatMap({ replacementID in
                        events.first(where: { $0.id == replacementID })?.supersedesEventId
                    }) == tombstone.id
                    : tombstone.replacementEventId == nil else {
                throw AgendaError.invalidData
            }
            let controllingStatus = tombstone.status == .superseded
                ? AgendaEventStatus.rescheduled.rawValue
                : tombstone.status.rawValue
            let controllingClaim = tombstone.claims.contains { claim in
                guard claim.outcome == "accepted",
                      let source = sourceByID[claim.sourceId],
                      source.authorityRank <= 2,
                      source.kind != "map-data" else { return false }
                return claim.observed.title?.agendaSearchKey == tombstone.formerTitle.agendaSearchKey
                    && claim.observed.start == tombstone.formerStart
                    && claim.observed.venueName?.agendaSearchKey == tombstone.formerVenueName.agendaSearchKey
                    && claim.observed.status == controllingStatus
            }
            guard controllingClaim else { throw AgendaError.invalidData }
        }
        let tombstoneByID = Dictionary(uniqueKeysWithValues: (tombstones ?? []).map { ($0.id, $0) })
        for event in events {
            guard let tombstoneID = event.supersedesEventId,
                  let tombstone = tombstoneByID[tombstoneID] else { continue }
            guard tombstone.status == .superseded,
                  tombstone.replacementEventId == event.id else { throw AgendaError.invalidData }
        }
    }

    private static func title(_ observed: String?, supports canonical: String, performers: [String]) -> Bool {
        guard let observed else { return false }
        let source = observed.agendaSearchKey
        let target = canonical.agendaSearchKey
        guard source.count >= 2, target.count >= 2 else { return false }
        if source == target || source.contains(target) || target.contains(source) { return true }
        if performers.contains(where: {
            let performer = $0.agendaSearchKey
            return performer.count >= 4 && source.contains(performer) && target.contains(performer)
        }) { return true }
        let generic = Set(["gracia", "festa", "major", "concert", "taller", "musica", "animacio", "sessio", "ball", "amb"])
        let sourceTokens = Set(source.split(separator: " ").map(String.init).filter { $0.count >= 4 && !generic.contains($0) })
        let targetTokens = Set(target.split(separator: " ").map(String.init).filter { $0.count >= 4 && !generic.contains($0) })
        let overlap = sourceTokens.intersection(targetTokens).count
        let union = sourceTokens.union(targetTokens).count
        return overlap >= 2 && union > 0 && Double(overlap) / Double(union) >= 0.4
    }

    private static func validateShape(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AgendaError.invalidData
        }
        guard let schemaVersion = root["schemaVersion"] as? String,
              supportedSchemaVersions.contains(schemaVersion) else { throw AgendaError.invalidData }
        let tombstoneKey = schemaVersion == forwardSchemaVersion ? ["tombstones"] : []
        try keys(
            root,
            allowed: Set(["schemaVersion", "edition", "timezone", "generatedAt", "lastVerifiedAt", "coverage", "sources", "events"] + tombstoneKey),
            required: Set(["schemaVersion", "edition", "timezone", "generatedAt", "lastVerifiedAt", "coverage", "sources", "events"] + tombstoneKey)
        )
        if let coverage = root["coverage"] as? [String: Any] {
            try keys(coverage, allowed: ["status", "note"], required: ["status", "note"])
        }
        guard let sources = root["sources"] as? [[String: Any]], let events = root["events"] as? [[String: Any]] else {
            throw AgendaError.invalidData
        }
        for source in sources {
            try keys(source, allowed: ["id", "publisher", "kind", "authorityRank", "url", "retrievedAt", "publishedAt", "updatedAt", "locator", "contentSha256", "etag", "rights"], required: ["id", "publisher", "kind", "authorityRank", "url", "retrievedAt", "locator", "rights"])
            guard let rights = source["rights"] as? [String: Any] else { throw AgendaError.invalidData }
            try keys(rights, allowed: ["basis", "license", "note"], required: ["basis", "note"])
        }
        for event in events {
            try keys(event, allowed: ["id", "revision", "title", "summaryOriginal", "schedule", "venue", "type", "tags", "performers", "sourceIds", "claims", "status", "statusNote", "supersedesEventId", "verification"], required: ["id", "revision", "title", "summaryOriginal", "schedule", "venue", "type", "tags", "performers", "sourceIds", "claims", "status", "statusNote", "supersedesEventId", "verification"])
            guard let schedule = event["schedule"] as? [String: Any],
                  let venue = event["venue"] as? [String: Any],
                  let coordinate = venue["coordinate"] as? [String: Any],
                  let verification = event["verification"] as? [String: Any],
                  let claims = event["claims"] as? [[String: Any]] else { throw AgendaError.invalidData }
            try keys(schedule, allowed: ["start", "end", "endStatus", "timezone"], required: ["start", "end", "endStatus", "timezone"])
            try keys(venue, allowed: ["id", "name", "kind", "streetAddress", "placeId", "coordinate"], required: ["id", "name", "kind", "streetAddress", "placeId", "coordinate"])
            try keys(coordinate, allowed: ["latitude", "longitude", "sourceId"], required: ["latitude", "longitude", "sourceId"])
            try keys(verification, allowed: ["status", "lastVerifiedAt", "note"], required: ["status", "lastVerifiedAt", "note"])
            for claim in claims {
                try keys(claim, allowed: ["sourceId", "outcome", "observed", "note"], required: ["sourceId", "outcome", "observed", "note"])
                guard let observed = claim["observed"] as? [String: Any] else { throw AgendaError.invalidData }
                try keys(observed, allowed: ["title", "start", "end", "venueName", "status"], required: [])
                guard !observed.isEmpty else { throw AgendaError.invalidData }
            }
        }
        if schemaVersion == forwardSchemaVersion {
            guard let tombstones = root["tombstones"] as? [[String: Any]] else { throw AgendaError.invalidData }
            for tombstone in tombstones {
                try keys(
                    tombstone,
                    allowed: ["id", "revision", "festivalDay", "formerTitle", "formerStart", "formerVenueId", "formerVenueName", "status", "reason", "replacementEventId", "sourceIds", "claims"],
                    required: ["id", "revision", "festivalDay", "formerTitle", "formerStart", "formerVenueId", "formerVenueName", "status", "reason", "replacementEventId", "sourceIds", "claims"]
                )
                guard let claims = tombstone["claims"] as? [[String: Any]] else { throw AgendaError.invalidData }
                for claim in claims {
                    try keys(claim, allowed: ["sourceId", "outcome", "observed", "note"], required: ["sourceId", "outcome", "observed", "note"])
                    guard let observed = claim["observed"] as? [String: Any] else { throw AgendaError.invalidData }
                    try keys(observed, allowed: ["title", "start", "end", "venueName", "status"], required: [])
                    guard !observed.isEmpty else { throw AgendaError.invalidData }
                }
            }
        }
    }

    private static func keys(_ value: [String: Any], allowed: Set<String>, required: Set<String>) throws {
        let present = Set(value.keys)
        guard present.isSubset(of: allowed), required.isSubset(of: present) else { throw AgendaError.invalidData }
    }
}

enum AgendaError: LocalizedError {
    case missingResource
    case invalidData
    case invalidManifest
    case invalidResponse(Int)
    case bodyTooLarge
    case digestMismatch
    case versionMismatch
    case unsafeDelta
    case unsafeRedirect
    case missingCacheDirectory

    var errorDescription: String? {
        switch self {
        case .missingResource: "The bundled agenda is missing."
        case .invalidData: "The agenda data could not be validated."
        case .invalidManifest: "The agenda update manifest is invalid."
        case .invalidResponse(let status): "The agenda update server returned HTTP \(status)."
        case .bodyTooLarge: "The agenda update is larger than this app accepts."
        case .digestMismatch: "The agenda update did not match its published digest."
        case .versionMismatch: "The agenda update version did not match its manifest."
        case .unsafeDelta: "The agenda update contains an unreviewed removal or large change."
        case .unsafeRedirect: "The agenda update redirected to an untrusted origin."
        case .missingCacheDirectory: "The app's agenda data directory is unavailable."
        }
    }
}

enum AgendaTime {
    static let zone = TimeZone(identifier: "Europe/Madrid")!

    static func parseInstant(_ value: String) -> Date? {
        guard value.range(of: #"(?:Z|[+-][0-9]{2}:[0-9]{2})$"#, options: .regularExpression) != nil else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withColonSeparatorInTimeZone]
        return formatter.date(from: value)
    }

    static func parse(_ value: String) -> Date? {
        guard let date = parseInstant(value), offsetSeconds(in: value) == zone.secondsFromGMT(for: date) else { return nil }
        return date
    }

    static func festivalDay(for date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.startOfDay(for: date.addingTimeInterval(-6 * 60 * 60))
    }

    static func festivalDayString(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month, .day], from: festivalDay(for: date))
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func unknownEndCutoff(after start: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let nextDay = calendar.date(byAdding: .day, value: 1, to: festivalDay(for: start))!
        return calendar.date(byAdding: .hour, value: 6, to: nextDay)!
    }

    static func time(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.locale = Locale(identifier: "ca_ES")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private static func offsetSeconds(in value: String) -> Int? {
        if value.hasSuffix("Z") { return 0 }
        guard value.count >= 6 else { return nil }
        let suffix = value.suffix(6)
        let sign = suffix.first == "-" ? -1 : 1
        let hours = Int(suffix.dropFirst().prefix(2))
        let minutes = Int(suffix.suffix(2))
        return hours.flatMap { hour in minutes.map { sign * (hour * 3600 + $0 * 60) } }
    }
}

extension String {
    var agendaSearchKey: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ca_ES"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
