import Foundation
import UIKit
import UserNotifications

#if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS
enum AgendaNotificationAuthorization: String, Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral

    var allowsScheduling: Bool {
        self == .authorized || self == .provisional || self == .ephemeral
    }
}

struct AgendaNotificationPermission: Equatable {
    let authorization: AgendaNotificationAuthorization
    let alertsEnabled: Bool
    let soundsEnabled: Bool
}

struct AgendaNotificationPreferences: Equatable {
    var favoriteReminders: Bool
    var dailyAgenda: Bool
}

enum AgendaNotificationPreference {
    case favoriteReminders
    case dailyAgenda
}

struct AgendaNotificationReport: Equatable {
    let permission: AgendaNotificationPermission
    let desiredCount: Int
    let scheduledIDs: Set<String>
    let cappedCount: Int

    var favoriteCount: Int { scheduledIDs.filter { $0.hasPrefix(LocalNotificationScheduler.favoritePrefix) }.count }
    var dailyCount: Int { scheduledIDs.filter { $0.hasPrefix(LocalNotificationScheduler.dailyPrefix) }.count }
    var dailyDays: [String] {
        scheduledIDs.filter { $0.hasPrefix(LocalNotificationScheduler.dailyPrefix) }
            .map { String($0.dropFirst(LocalNotificationScheduler.dailyPrefix.count)) }
            .sorted()
    }
    func isScheduled(_ identifier: String) -> Bool { scheduledIDs.contains(identifier) }
}

struct AgendaNotificationCenter {
    var settings: @Sendable () async -> AgendaNotificationPermission
    var requestAuthorization: @Sendable () async throws -> Bool
    var pending: @Sendable () async -> [UNNotificationRequest]
    var add: @Sendable (UNNotificationRequest) async throws -> Void
    var remove: @Sendable ([String]) -> Void

    static let live: AgendaNotificationCenter = {
        let center = UNUserNotificationCenter.current()
        return AgendaNotificationCenter(
            settings: {
                let settings = await center.notificationSettings()
                let authorization: AgendaNotificationAuthorization = switch settings.authorizationStatus {
                case .notDetermined: .notDetermined
                case .denied: .denied
                case .authorized: .authorized
                case .provisional: .provisional
                case .ephemeral: .ephemeral
                @unknown default: .denied
                }
                return AgendaNotificationPermission(
                    authorization: authorization,
                    alertsEnabled: settings.alertSetting == .enabled,
                    soundsEnabled: settings.soundSetting == .enabled
                )
            },
            requestAuthorization: {
                try await center.requestAuthorization(options: [.alert, .sound])
            },
            pending: { await center.pendingNotificationRequests() },
            add: { try await center.add($0) },
            remove: { center.removePendingNotificationRequests(withIdentifiers: $0) }
        )
    }()
}

final class AgendaNotificationReconcileGate: @unchecked Sendable {
    private let lock = NSLock()
    private var current: UInt64 = 0

    func next() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        current &+= 1
        return current
    }

    func isCurrent(_ generation: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return current == generation
    }
}

actor LocalNotificationScheduler {
    static let favoritePrefix = "agenda.favorite."
    static let dailyPrefix = "agenda.daily."
    static let maximumPending = 48

    private let center: AgendaNotificationCenter
    private var latestSnapshot: AgendaNotificationReconcileSnapshot?
    private var authorizationTask: Task<AgendaNotificationPermission, Never>?

    init(center: AgendaNotificationCenter = .live) {
        self.center = center
    }

    #if DEBUG
    nonisolated static var configured: LocalNotificationScheduler {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-agenda-notification-fixture"),
              arguments.indices.contains(index + 1) else { return LocalNotificationScheduler() }
        let state = AgendaDebugNotificationCenter(name: arguments[index + 1])
        return LocalNotificationScheduler(center: state.client)
    }
    #endif

    func requestAuthorization() async -> AgendaNotificationPermission {
        if let authorizationTask { return await authorizationTask.value }
        let current = await center.settings()
        guard current.authorization == .notDetermined else { return current }
        if let authorizationTask { return await authorizationTask.value }
        let center = center
        let task = Task<AgendaNotificationPermission, Never> {
            _ = try? await center.requestAuthorization()
            return await center.settings()
        }
        authorizationTask = task
        let result = await task.value
        authorizationTask = nil
        return result
    }

    func reconcile(
        catalog: AgendaCatalog,
        favoriteIDs: Set<String>,
        preferences: AgendaNotificationPreferences,
        now: Date
    ) async -> AgendaNotificationReport {
        await reconcile(
            catalog: catalog,
            favoriteIDs: favoriteIDs,
            preferences: preferences,
            now: now,
            generation: 0,
            isCurrent: { _ in true }
        )!
    }

    func reconcile(
        catalog: AgendaCatalog,
        favoriteIDs: Set<String>,
        preferences: AgendaNotificationPreferences,
        now: Date,
        generation: UInt64,
        isCurrent: @escaping @Sendable (UInt64) -> Bool
    ) async -> AgendaNotificationReport? {
        latestSnapshot = AgendaNotificationReconcileSnapshot(
            catalog: catalog,
            favoriteIDs: favoriteIDs,
            preferences: preferences,
            now: now,
            generation: generation,
            isCurrent: isCurrent
        )
        guard isCurrent(generation) else { return nil }
        let permission = await center.settings()
        guard isCurrent(generation) else { return nil }
        let pending = await center.pending()
        guard isCurrent(generation) else { return nil }
        let owned = pending.filter { Self.owns($0.identifier) }
        guard permission.authorization.allowsScheduling else {
            if !owned.isEmpty, isCurrent(generation) { center.remove(owned.map(\.identifier)) }
            let readback = await center.pending().filter { Self.owns($0.identifier) }
            guard isCurrent(generation) else { return nil }
            return AgendaNotificationReport(
                permission: permission,
                desiredCount: 0,
                scheduledIDs: Set(readback.map(\.identifier)),
                cappedCount: 0
            )
        }

        let allDesired = desiredRequests(
            catalog: catalog,
            favoriteIDs: favoriteIDs,
            preferences: preferences,
            now: now
        )
        let desired = Array(allDesired.prefix(Self.maximumPending))
        let desiredByID = Dictionary(uniqueKeysWithValues: desired.map { ($0.identifier, $0) })
        let pendingByID = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
        let stale = owned.filter { request in
            guard let wanted = desiredByID[request.identifier] else { return true }
            return Self.signature(request) != Self.signature(wanted)
        }.map(\.identifier)
        if !stale.isEmpty, isCurrent(generation) { center.remove(stale) }
        for request in desired where isCurrent(generation)
            && pendingByID[request.identifier].flatMap(Self.signature) != Self.signature(request) {
            try? await center.add(request)
            if !isCurrent(generation) {
                await repairLatest(after: generation)
                return nil
            }
        }

        let readback = await center.pending()
        guard isCurrent(generation) else { return nil }
        let readbackByID = Dictionary(uniqueKeysWithValues: readback.filter { Self.owns($0.identifier) }.map { ($0.identifier, $0) })
        let scheduled = Set(desired.compactMap { request in
            readbackByID[request.identifier].flatMap(Self.signature) == Self.signature(request) ? request.identifier : nil
        })
        return AgendaNotificationReport(
            permission: permission,
            desiredCount: desired.count,
            scheduledIDs: scheduled,
            cappedCount: max(0, allDesired.count - Self.maximumPending)
        )
    }

    private func repairLatest(after staleGeneration: UInt64) async {
        guard let latestSnapshot,
              latestSnapshot.generation != staleGeneration,
              latestSnapshot.isCurrent(latestSnapshot.generation) else { return }
        _ = await reconcile(
            catalog: latestSnapshot.catalog,
            favoriteIDs: latestSnapshot.favoriteIDs,
            preferences: latestSnapshot.preferences,
            now: latestSnapshot.now,
            generation: latestSnapshot.generation,
            isCurrent: latestSnapshot.isCurrent
        )
    }

    private func desiredRequests(
        catalog: AgendaCatalog,
        favoriteIDs: Set<String>,
        preferences: AgendaNotificationPreferences,
        now: Date
    ) -> [UNNotificationRequest] {
        let favorites = catalog.events.filter { event in
            favoriteIDs.contains(event.id)
                && event.status != .cancelled
                && event.status != .postponed
                && event.schedule.startDate != nil
        }
        var values: [(date: Date, request: UNNotificationRequest)] = []
        if preferences.favoriteReminders {
            for event in favorites {
                guard let start = event.schedule.startDate else { continue }
                let fire = start.addingTimeInterval(-30 * 60)
                guard fire > now else { continue }
                values.append((fire, favoriteRequest(event: event, fire: fire)))
            }
        }
        if preferences.dailyAgenda {
            for (day, events) in Dictionary(grouping: favorites, by: {
                AgendaTime.festivalDayString(for: $0.schedule.startDate!)
            }) {
                guard let fire = Self.madridDate(day: day, hour: 9), fire > now else { continue }
                let remaining = events.filter { event in
                    let end = event.schedule.endDate
                        ?? event.schedule.startDate.map(AgendaTime.unknownEndCutoff)
                        ?? .distantPast
                    return end > fire
                }
                guard !remaining.isEmpty else { continue }
                values.append((fire, dailyRequest(day: day, events: remaining, fire: fire)))
            }
        }
        return values.sorted {
            $0.date == $1.date
                ? $0.request.identifier < $1.request.identifier
                : $0.date < $1.date
        }.map(\.request)
    }

    private func favoriteRequest(event: AgendaEvent, fire: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "30 minutes to \(event.title)"
        content.body = "\(event.schedule.startDate.map(AgendaTime.time) ?? "") · \(event.venue.name)"
        content.sound = .default
        content.interruptionLevel = .active
        content.userInfo = AgendaNotificationLink(
            kind: .favorite,
            eventID: event.id,
            festivalDay: AgendaTime.festivalDayString(for: event.schedule.startDate!)
        ).userInfo
        return UNNotificationRequest(
            identifier: Self.favoritePrefix + event.id,
            content: content,
            trigger: Self.trigger(for: fire)
        )
    }

    private func dailyRequest(day: String, events: [AgendaEvent], fire: Date) -> UNNotificationRequest {
        let sorted = events.sorted {
            ($0.schedule.startDate ?? .distantFuture, $0.title, $0.id)
                < ($1.schedule.startDate ?? .distantFuture, $1.title, $1.id)
        }
        let names = sorted.prefix(3).map(\.title).joined(separator: " · ")
        let remainder = max(0, sorted.count - 3)
        let content = UNMutableNotificationContent()
        content.title = "Your Gràcia agenda"
        content.body = names + (remainder > 0 ? " · +\(remainder) more" : "")
        content.interruptionLevel = .passive
        content.userInfo = AgendaNotificationLink(kind: .daily, eventID: nil, festivalDay: day).userInfo
        return UNNotificationRequest(
            identifier: Self.dailyPrefix + day,
            content: content,
            trigger: Self.trigger(for: fire)
        )
    }

    static func trigger(for date: Date) -> UNCalendarNotificationTrigger {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AgendaTime.zone
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        components.calendar = calendar
        components.timeZone = AgendaTime.zone
        return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
    }

    static func madridDate(day: String, hour: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AgendaTime.zone
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: AgendaTime.zone,
            year: parts[0],
            month: parts[1],
            day: parts[2],
            hour: hour,
            minute: 0
        ))
    }

    static func owns(_ identifier: String) -> Bool {
        identifier.range(
            of: #"^agenda\.favorite\.fmg26-[0-9]{8}-[0-9]{4}-[a-z0-9]+(?:-[a-z0-9]+)*$"#,
            options: .regularExpression
        ) != nil || identifier.range(
            of: #"^agenda\.daily\.2026-08-(?:1[4-9]|2[01])$"#,
            options: .regularExpression
        ) != nil
    }

    static func fireDate(_ request: UNNotificationRequest) -> Date? {
        guard let trigger = request.trigger as? UNCalendarNotificationTrigger else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = trigger.dateComponents.timeZone ?? AgendaTime.zone
        var components = trigger.dateComponents
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        return calendar.date(from: components)
    }

    private static func signature(_ request: UNNotificationRequest) -> AgendaNotificationSignature? {
        guard let fireDate = fireDate(request) else { return nil }
        return AgendaNotificationSignature(
            fireDate: fireDate,
            repeats: (request.trigger as? UNCalendarNotificationTrigger)?.repeats ?? false,
            title: request.content.title,
            body: request.content.body,
            sound: request.content.sound != nil,
            interruptionLevel: request.content.interruptionLevel.rawValue,
            kind: request.content.userInfo[AgendaNotificationLink.kindKey] as? String,
            eventID: request.content.userInfo[AgendaNotificationLink.eventIDKey] as? String,
            festivalDay: request.content.userInfo[AgendaNotificationLink.festivalDayKey] as? String
        )
    }
}

private struct AgendaNotificationReconcileSnapshot {
    let catalog: AgendaCatalog
    let favoriteIDs: Set<String>
    let preferences: AgendaNotificationPreferences
    let now: Date
    let generation: UInt64
    let isCurrent: @Sendable (UInt64) -> Bool
}

#if DEBUG
enum AgendaNotificationDebug {
    private static let lock = NSLock()
    private static var requests = 0
    static func reset() { lock.lock(); requests = 0; lock.unlock() }
    static func recordRequest() { lock.lock(); requests += 1; lock.unlock() }
    static var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests }
}

private final class AgendaDebugNotificationCenter: @unchecked Sendable {
    private var permission: AgendaNotificationPermission
    private var requests: [String: UNNotificationRequest] = [:]

    init(name: String) {
        AgendaNotificationDebug.reset()
        permission = switch name {
        case "denied": .init(authorization: .denied, alertsEnabled: false, soundsEnabled: false)
        case "notDetermined": .init(authorization: .notDetermined, alertsEnabled: false, soundsEnabled: false)
        default: .init(authorization: .authorized, alertsEnabled: true, soundsEnabled: true)
        }
    }

    var client: AgendaNotificationCenter {
        AgendaNotificationCenter(
            settings: { self.permission },
            requestAuthorization: {
                AgendaNotificationDebug.recordRequest()
                if self.permission.authorization == .notDetermined {
                    self.permission = .init(authorization: .authorized, alertsEnabled: true, soundsEnabled: true)
                }
                return self.permission.authorization.allowsScheduling
            },
            pending: { Array(self.requests.values) },
            add: { self.requests[$0.identifier] = $0 },
            remove: { identifiers in identifiers.forEach { self.requests.removeValue(forKey: $0) } }
        )
    }
}
#endif

private struct AgendaNotificationSignature: Equatable {
    let fireDate: Date
    let repeats: Bool
    let title: String
    let body: String
    let sound: Bool
    let interruptionLevel: UInt
    let kind: String?
    let eventID: String?
    let festivalDay: String?
}

struct AgendaNotificationLink: Codable, Equatable {
    enum Kind: String, Codable { case favorite, daily }
    static let kindKey = "agenda.kind"
    static let eventIDKey = "agenda.eventID"
    static let festivalDayKey = "agenda.festivalDay"

    let kind: Kind
    let eventID: String?
    let festivalDay: String

    var userInfo: [AnyHashable: Any] {
        var value: [AnyHashable: Any] = [Self.kindKey: kind.rawValue, Self.festivalDayKey: festivalDay]
        if let eventID { value[Self.eventIDKey] = eventID }
        return value
    }

    init(kind: Kind, eventID: String?, festivalDay: String) {
        self.kind = kind
        self.eventID = eventID
        self.festivalDay = festivalDay
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let rawKind = userInfo[Self.kindKey] as? String,
              let kind = Kind(rawValue: rawKind),
              let festivalDay = userInfo[Self.festivalDayKey] as? String,
              festivalDay.range(of: #"^2026-08-[0-9]{2}$"#, options: .regularExpression) != nil else { return nil }
        let eventID = userInfo[Self.eventIDKey] as? String
        guard kind == .daily
            ? eventID == nil
            : eventID?.range(of: #"^fmg26-[0-9]{8}-[0-9]{4}-[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil else {
            return nil
        }
        self.init(kind: kind, eventID: eventID, festivalDay: festivalDay)
    }

    func validated(in catalog: AgendaCatalog) -> AgendaNotificationLink? {
        guard Set(catalog.festivalDays()).contains(festivalDay) else { return nil }
        if kind == .daily { return eventID == nil ? self : nil }
        guard let eventID else { return nil }
        if let event = catalog.events.first(where: { $0.id == eventID }) {
            return event.schedule.startDate.map(AgendaTime.festivalDayString) == festivalDay ? self : nil
        }
        if let tombstone = catalog.tombstones?.first(where: { $0.id == eventID }) {
            return tombstone.festivalDay == festivalDay ? self : nil
        }
        return self
    }
}

final class AgendaNotificationLinkStore: @unchecked Sendable {
    static let shared = AgendaNotificationLinkStore()
    private static let key = "agenda.notifications.pendingLink"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func store(_ link: AgendaNotificationLink) {
        guard let data = try? JSONEncoder().encode(link) else { return }
        defaults.set(data, forKey: Self.key)
        Task { @MainActor in
            NotificationCenter.default.post(name: AgendaNotificationDelegate.didOpen, object: nil)
        }
    }

    func consume(in catalog: AgendaCatalog) -> AgendaNotificationLink? {
        guard let data = defaults.data(forKey: Self.key) else { return nil }
        defaults.removeObject(forKey: Self.key)
        return (try? JSONDecoder().decode(AgendaNotificationLink.self, from: data))?.validated(in: catalog)
    }
}

final class AgendaNotificationDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static let didOpen = Notification.Name("AgendaNotificationDelegate.didOpen")
    private let linkStore: AgendaNotificationLinkStore

    override convenience init() {
        self.init(linkStore: .shared)
    }

    init(linkStore: AgendaNotificationLinkStore) {
        self.linkStore = linkStore
        super.init()
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if AgendaFeatures.notifications { UNUserNotificationCenter.current().delegate = self }
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }
        receive(userInfo: response.notification.request.content.userInfo)
    }

    func receive(userInfo: [AnyHashable: Any]) {
        guard let link = AgendaNotificationLink(userInfo: userInfo) else { return }
        linkStore.store(link)
    }
}
#endif
