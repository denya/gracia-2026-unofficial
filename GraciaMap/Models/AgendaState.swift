import CoreLocation
import Foundation
import Observation

#if AGENDA_DESTINATION
enum AgendaPresentation: String, CaseIterable, Identifiable {
    case list
    case calendar
    case map

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum AgendaGrouping: String, CaseIterable, Identifiable {
    case time
    case location
    case type

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum AgendaScope: String, CaseIterable, Identifiable {
    case all
    case favorites
    case nearby

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

struct AgendaRemovedEventNotice: Equatable {
    let festivalDay: String
    let reason: String?
    let replacementEventID: String?
}

@MainActor
@Observable
final class AgendaState {
    var selectedDay: String? { didSet { defaults.set(selectedDay, forKey: Keys.day) } }
    var autoDay: Bool { didSet { defaults.set(autoDay, forKey: Keys.autoDay) } }
    var presentation: AgendaPresentation { didSet { defaults.set(presentation.rawValue, forKey: Keys.presentation) } }
    var grouping: AgendaGrouping { didSet { defaults.set(grouping.rawValue, forKey: Keys.grouping) } }
    var searchText: String { didSet { defaults.set(searchText, forKey: Keys.search) } }
    var scope: AgendaScope { didSet { defaults.set(scope.rawValue, forKey: Keys.scope) } }
    var selectedEventID: String? { didSet { defaults.set(selectedEventID, forKey: Keys.selectedEvent) } }
    var listAnchorEventID: String? { didSet { defaults.set(listAnchorEventID, forKey: Keys.anchor) } }
    var removedEventNotice: AgendaRemovedEventNotice?
    private(set) var selectedTypes: Set<AgendaEventType>
    private(set) var favoriteIDs: Set<String>
    private(set) var missingFavoriteIDs: Set<String> = []
    #if AGENDA_NOTIFICATIONS
    var favoriteRemindersEnabled: Bool { didSet { defaults.set(favoriteRemindersEnabled, forKey: Keys.favoriteReminders) } }
    var dailyAgendaEnabled: Bool { didSet { defaults.set(dailyAgendaEnabled, forKey: Keys.dailyAgenda) } }
    private(set) var notificationReport: AgendaNotificationReport?
    @ObservationIgnored private var notificationPreferenceGeneration: UInt64 = 0
    #endif

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, reset: Bool = false) {
        self.defaults = defaults
        if reset { Self.clear(defaults) }
        selectedDay = defaults.string(forKey: Keys.day)
        autoDay = defaults.object(forKey: Keys.autoDay) as? Bool ?? true
        presentation = AgendaPresentation(rawValue: defaults.string(forKey: Keys.presentation) ?? "") ?? .list
        grouping = AgendaGrouping(rawValue: defaults.string(forKey: Keys.grouping) ?? "") ?? .time
        searchText = defaults.string(forKey: Keys.search) ?? ""
        scope = AgendaScope(rawValue: defaults.string(forKey: Keys.scope) ?? "") ?? .all
        selectedEventID = defaults.string(forKey: Keys.selectedEvent)
        listAnchorEventID = defaults.string(forKey: Keys.anchor)
        removedEventNotice = nil
        selectedTypes = Set((defaults.stringArray(forKey: Keys.types) ?? []).compactMap(AgendaEventType.init(rawValue:)))
        favoriteIDs = Set(defaults.stringArray(forKey: Keys.favorites) ?? [])
        #if AGENDA_NOTIFICATIONS
        favoriteRemindersEnabled = defaults.bool(forKey: Keys.favoriteReminders)
        dailyAgendaEnabled = defaults.bool(forKey: Keys.dailyAgenda)
        notificationReport = nil
        #endif
    }

    var activeFilterCount: Int {
        selectedTypes.count + (scope == .all ? 0 : 1)
    }

    func selectDay(_ day: String) {
        autoDay = false
        selectedDay = day
    }

    func selectToday() {
        autoDay = true
    }

    func resolveDay(in catalog: AgendaCatalog, now: Date) {
        let days = catalog.festivalDays()
        guard !days.isEmpty else { selectedDay = nil; return }
        if !autoDay, let selectedDay, days.contains(selectedDay) { return }
        autoDay = true
        let today = AgendaTime.festivalDayString(for: now)
        let nextActionable = catalog.events
            .filter { ($0.schedule.startDate ?? .distantPast) >= now && $0.status != .cancelled && $0.status != .postponed && $0.verification.status != .disputed }
            .min { ($0.schedule.startDate ?? .distantFuture) < ($1.schedule.startDate ?? .distantFuture) }
        if days.contains(today), catalog.events.contains(where: {
            $0.schedule.startDate.map(AgendaTime.festivalDayString) == today
                && [.upcoming, .happening, .started].contains($0.phase(at: now))
                && $0.verification.status != .disputed
        }) {
            selectedDay = today
        } else {
            selectedDay = nextActionable?.schedule.startDate.map(AgendaTime.festivalDayString)
                ?? days.first(where: { $0 >= today })
                ?? days.last
        }
    }

    func filteredEvents(in catalog: AgendaCatalog, now: Date, location: CLLocation?) -> [AgendaEvent] {
        guard let selectedDay else { return [] }
        let values = catalog.events.filter { event in
            guard event.schedule.startDate.map(AgendaTime.festivalDayString) == selectedDay,
                  selectedTypes.isEmpty || selectedTypes.contains(event.type),
                  event.matches(searchText) else { return false }
            return switch scope {
            case .all: true
            case .favorites: favoriteIDs.contains(event.id)
            case .nearby:
                location.map { event.venue.coordinate.location.distance(from: $0) <= 1_000 } ?? false
            }
        }
        if scope == .nearby, let location {
            return values.sorted {
                let left = $0.venue.coordinate.location.distance(from: location)
                let right = $1.venue.coordinate.location.distance(from: location)
                return left == right ? ($0.schedule.startDate ?? .distantFuture) < ($1.schedule.startDate ?? .distantFuture) : left < right
            }
        }
        return values.sorted { ($0.schedule.startDate ?? .distantFuture) < ($1.schedule.startDate ?? .distantFuture) }
    }

    func nextActionable(in catalog: AgendaCatalog, now: Date) -> AgendaEvent? {
        catalog.events
            .filter {
                [.upcoming, .happening, .started].contains($0.phase(at: now))
                    && $0.verification.status != .disputed
                    && $0.status != .cancelled
                    && $0.status != .postponed
            }
            .min { ($0.schedule.startDate ?? .distantFuture) < ($1.schedule.startDate ?? .distantFuture) }
    }

    func toggleType(_ type: AgendaEventType) {
        selectedTypes.formSymmetricDifference([type])
        defaults.set(selectedTypes.map(\.rawValue).sorted(), forKey: Keys.types)
    }

    func toggleFavorite(_ id: String) {
        favoriteIDs.formSymmetricDifference([id])
        defaults.set(Array(favoriteIDs).sorted(), forKey: Keys.favorites)
    }

    #if AGENDA_NOTIFICATIONS
    var notificationPreferences: AgendaNotificationPreferences {
        AgendaNotificationPreferences(
            favoriteReminders: favoriteRemindersEnabled,
            dailyAgenda: dailyAgendaEnabled
        )
    }

    func beginNotificationPreferenceIntent(
        _ preference: AgendaNotificationPreference,
        enabled: Bool
    ) -> UInt64 {
        notificationPreferenceGeneration &+= 1
        setNotificationPreference(preference, enabled: enabled)
        return notificationPreferenceGeneration
    }

    func completeNotificationPreferenceIntent(
        _ preference: AgendaNotificationPreference,
        enabled: Bool,
        generation: UInt64,
        catalog: AgendaCatalog,
        scheduler: LocalNotificationScheduler,
        gate: AgendaNotificationReconcileGate,
        now: Date
    ) async {
        guard notificationPreferenceGeneration == generation else { return }
        if !enabled {
            await reconcileNotifications(
                catalog: catalog,
                scheduler: scheduler,
                gate: gate,
                now: now,
                intentGeneration: generation
            )
            return
        }
        if notificationReport == nil {
            await reconcileNotifications(
                catalog: catalog,
                scheduler: scheduler,
                gate: gate,
                now: now,
                intentGeneration: generation
            )
            guard notificationPreferenceGeneration == generation else { return }
        }
        let authorization = notificationReport?.permission.authorization ?? .notDetermined
        if authorization == .denied {
            guard notificationPreferenceGeneration == generation else { return }
            setNotificationPreference(preference, enabled: false)
            await reconcileNotifications(
                catalog: catalog,
                scheduler: scheduler,
                gate: gate,
                now: now,
                intentGeneration: generation
            )
            return
        }
        let permission = authorization == .notDetermined
            ? await scheduler.requestAuthorization()
            : notificationReport!.permission
        guard notificationPreferenceGeneration == generation else { return }
        setNotificationPreference(preference, enabled: permission.authorization.allowsScheduling)
        await reconcileNotifications(
            catalog: catalog,
            scheduler: scheduler,
            gate: gate,
            now: now,
            intentGeneration: generation
        )
    }

    func reconcileNotifications(
        catalog: AgendaCatalog,
        scheduler: LocalNotificationScheduler,
        gate: AgendaNotificationReconcileGate,
        now: Date,
        intentGeneration: UInt64? = nil
    ) async {
        guard intentGeneration.map({ $0 == notificationPreferenceGeneration }) ?? true else { return }
        let generation = gate.next()
        guard let report = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: favoriteIDs,
            preferences: notificationPreferences,
            now: now,
            generation: generation,
            isCurrent: gate.isCurrent
        ) else { return }
        guard gate.isCurrent(generation),
              intentGeneration.map({ $0 == notificationPreferenceGeneration }) ?? true else { return }
        notificationReport = report
        if report.permission.authorization == .denied {
            notificationPreferenceGeneration &+= 1
            favoriteRemindersEnabled = false
            dailyAgendaEnabled = false
        }
    }

    private func setNotificationPreference(_ preference: AgendaNotificationPreference, enabled: Bool) {
        switch preference {
        case .favoriteReminders: favoriteRemindersEnabled = enabled
        case .dailyAgenda: dailyAgendaEnabled = enabled
        }
    }

    #endif

    func clearFilters() {
        searchText = ""
        scope = .all
        selectedTypes = []
        defaults.set([], forKey: Keys.types)
    }

    func reconcile(validIDs: Set<String>) {
        missingFavoriteIDs = favoriteIDs.subtracting(validIDs)
        if let selectedEventID, !validIDs.contains(selectedEventID) { self.selectedEventID = nil }
        if let listAnchorEventID, !validIDs.contains(listAnchorEventID) { self.listAnchorEventID = nil }
    }

    func reconcile(in catalog: AgendaCatalog) {
        let validIDs = Set(catalog.events.map(\.id))
        let selected = selectedEventID
        let externalNotice = selected == nil ? removedEventNotice : nil
        removedEventNotice = nil
        reconcile(validIDs: validIDs)
        if let externalNotice {
            removedEventNotice = externalNotice
            return
        }
        guard let selected,
              let tombstone = catalog.tombstones?.first(where: { $0.id == selected }) else { return }
        selectedDay = tombstone.festivalDay
        removedEventNotice = AgendaRemovedEventNotice(
            festivalDay: tombstone.festivalDay,
            reason: tombstone.reason,
            replacementEventID: tombstone.replacementEventId
        )
    }

    func open(eventID: String?, festivalDay: String, in catalog: AgendaCatalog) {
        removedEventNotice = nil
        autoDay = false
        selectedDay = festivalDay
        guard let eventID else {
            selectedEventID = nil
            return
        }
        if catalog.events.contains(where: { $0.id == eventID }) {
            selectedEventID = eventID
            return
        }
        selectedEventID = nil
        let tombstone = catalog.tombstones?.first { $0.id == eventID }
        removedEventNotice = AgendaRemovedEventNotice(
            festivalDay: tombstone?.festivalDay ?? festivalDay,
            reason: tombstone?.reason,
            replacementEventID: tombstone?.replacementEventId
        )
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        Keys.all.forEach(defaults.removeObject(forKey:))
    }

    private enum Keys {
        static let day = "agenda.selectedDay"
        static let autoDay = "agenda.autoDay"
        static let presentation = "agenda.presentation"
        static let grouping = "agenda.grouping"
        static let search = "agenda.search"
        static let scope = "agenda.scope"
        static let selectedEvent = "agenda.selectedEventID"
        static let favorites = "agenda.favoriteIDs"
        static let types = "agenda.types"
        static let anchor = "agenda.listAnchorEventID"
        static let favoriteReminders = "agenda.notifications.favoriteReminders"
        static let dailyAgenda = "agenda.notifications.dailyAgenda"
        static let all = [day, autoDay, presentation, grouping, search, scope, selectedEvent, favorites, types, anchor, favoriteReminders, dailyAgenda]
    }
}
#endif
