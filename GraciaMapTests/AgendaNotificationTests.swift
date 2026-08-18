import UserNotifications
import XCTest
@testable import GraciaMap

final class AgendaNotificationTests: XCTestCase {
    func testZeroOneFortySevenFortyEightFortyNineAndHundredsCap() async throws {
        let catalog = try AgendaCatalog.load().0
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))
        let ids = catalog.events.sorted { $0.schedule.start < $1.schedule.start }.map(\.id)
        for count in [0, 1, 47, 48, 49, 200] {
            let fake = FakeNotificationCenter()
            let report = await LocalNotificationScheduler(center: fake.client).reconcile(
                catalog: catalog,
                favoriteIDs: Set(ids.prefix(count)),
                preferences: AgendaNotificationPreferences(favoriteReminders: true, dailyAgenda: false),
                now: now
            )
            XCTAssertEqual(report.scheduledIDs.count, min(count, 48), "count \(count)")
            XCTAssertEqual(report.cappedCount, max(0, count - 48), "count \(count)")
            XCTAssertEqual(Set(fake.pending.map(\.identifier)).count, fake.pending.count)
        }
    }

    func testMadridFavoriteAndDailyTriggersAcrossDeviceTimeZonesAndDST() async throws {
        let catalog = try AgendaCatalog.load().0
        let event = try XCTUnwrap(catalog.events.first { $0.schedule.startDate != nil })
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))
        var favoriteDates: Set<Date> = []
        var dailyDates: Set<Date> = []
        for zone in ["Europe/Madrid", "UTC", "America/Los_Angeles", "Asia/Tokyo"] {
            let fake = FakeNotificationCenter()
            _ = await LocalNotificationScheduler(center: fake.client).reconcile(
                catalog: catalog,
                favoriteIDs: [event.id],
                preferences: AgendaNotificationPreferences(favoriteReminders: true, dailyAgenda: true),
                now: now
            )
            let favorite = try XCTUnwrap(fake.pending.first { $0.identifier == LocalNotificationScheduler.favoritePrefix + event.id })
            let daily = try XCTUnwrap(fake.pending.first { $0.identifier.hasPrefix(LocalNotificationScheduler.dailyPrefix) })
            let favoriteFire = try XCTUnwrap(LocalNotificationScheduler.fireDate(favorite))
            let dailyFire = try XCTUnwrap(LocalNotificationScheduler.fireDate(daily))
            favoriteDates.insert(favoriteFire)
            dailyDates.insert(dailyFire)
            var deviceCalendar = Calendar(identifier: .gregorian)
            deviceCalendar.timeZone = TimeZone(identifier: zone)!
            XCTAssertNotNil(deviceCalendar.dateComponents([.year, .month, .day, .hour], from: dailyFire).hour)
            XCTAssertEqual(favoriteFire, try XCTUnwrap(event.schedule.startDate).addingTimeInterval(-30 * 60))
            XCTAssertEqual(Calendar(identifier: .gregorian).dateComponents(in: AgendaTime.zone, from: dailyFire).hour, 9)
            XCTAssertEqual((favorite.trigger as? UNCalendarNotificationTrigger)?.dateComponents.timeZone?.identifier, "Europe/Madrid")
        }
        XCTAssertEqual(favoriteDates.count, 1)
        XCTAssertEqual(dailyDates.count, 1)

        for day in ["2027-03-28", "2027-10-31"] {
            let date = try XCTUnwrap(LocalNotificationScheduler.madridDate(day: day, hour: 9))
            XCTAssertEqual(LocalNotificationScheduler.trigger(for: date).nextTriggerDate(), date)
        }
        var gap = DateComponents()
        gap.calendar = Calendar(identifier: .gregorian)
        gap.timeZone = AgendaTime.zone
        gap.year = 2027; gap.month = 3; gap.day = 28; gap.hour = 2; gap.minute = 30
        let gapDate = try XCTUnwrap(UNCalendarNotificationTrigger(dateMatching: gap, repeats: false).nextTriggerDate())
        XCTAssertNotEqual(Calendar(identifier: .gregorian).dateComponents(in: AgendaTime.zone, from: gapDate).hour, 2)
        var repeated = gap
        repeated.month = 10; repeated.day = 31
        let repeatedDate = try XCTUnwrap(UNCalendarNotificationTrigger(dateMatching: repeated, repeats: false).nextTriggerDate())
        XCTAssertEqual(Calendar(identifier: .gregorian).dateComponents(in: AgendaTime.zone, from: repeatedDate).hour, 2)
    }

    func testPermissionAllowDenyRevokeAndFactualAlertSoundState() async throws {
        let catalog = try AgendaCatalog.load().0
        let event = try XCTUnwrap(catalog.events.first)
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))
        let fake = FakeNotificationCenter(permission: .init(
            authorization: .notDetermined,
            alertsEnabled: false,
            soundsEnabled: false
        ))
        let scheduler = LocalNotificationScheduler(center: fake.client)
        var report = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertTrue(report.scheduledIDs.isEmpty)
        XCTAssertEqual(fake.requestCount, 0)

        fake.permissionAfterRequest = .init(authorization: .authorized, alertsEnabled: true, soundsEnabled: false)
        let allowed = await scheduler.requestAuthorization()
        XCTAssertEqual(allowed.authorization, .authorized)
        XCTAssertFalse(allowed.soundsEnabled)
        report = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertEqual(report.scheduledIDs.count, 1)
        XCTAssertTrue(report.permission.alertsEnabled)
        XCTAssertFalse(report.permission.soundsEnabled)

        fake.permission = .init(authorization: .denied, alertsEnabled: false, soundsEnabled: false)
        report = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertTrue(report.scheduledIDs.isEmpty)
        XCTAssertTrue(fake.pending.filter { LocalNotificationScheduler.owns($0.identifier) }.isEmpty)

        fake.permission = .init(authorization: .provisional, alertsEnabled: false, soundsEnabled: false)
        report = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertEqual(report.scheduledIDs.count, 1)
        XCTAssertEqual(report.permission.authorization, .provisional)
    }

    func testTenReconciliationsAreIdempotentAndNeverTouchOtherNamespaces() async throws {
        let catalog = try AgendaCatalog.load().0
        let favorites = Set(catalog.events.prefix(20).map(\.id))
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))
        let fake = FakeNotificationCenter()
        fake.insert(nonAgendaRequest())
        for request in malformedAgendaRequests() { fake.insert(request) }
        let scheduler = LocalNotificationScheduler(center: fake.client)
        var signatures: Set<String> = []
        for _ in 0..<10 {
            let report = await scheduler.reconcile(
                catalog: catalog,
                favoriteIDs: favorites,
                preferences: .init(favoriteReminders: true, dailyAgenda: true),
                now: now
            )
            let current = Set(fake.pending.filter { LocalNotificationScheduler.owns($0.identifier) }.map {
                "\($0.identifier)|\(LocalNotificationScheduler.fireDate($0)?.timeIntervalSince1970 ?? -1)"
            })
            if signatures.isEmpty { signatures = current }
            XCTAssertEqual(current, signatures)
            XCTAssertEqual(report.scheduledIDs.count, current.count)
        }
        XCTAssertTrue(fake.pending.contains { $0.identifier == "other.app.request" })
        for request in malformedAgendaRequests() {
            XCTAssertTrue(fake.pending.contains { $0.identifier == request.identifier })
        }
        XCTAssertEqual(fake.addCount, signatures.count)

        let owned = try XCTUnwrap(fake.pending.first { LocalNotificationScheduler.owns($0.identifier) })
        fake.insert(serializedRequestWithoutCalendar(owned))
        let addCount = fake.addCount
        _ = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: true),
            now: now
        )
        XCTAssertEqual(fake.addCount, addCount, "serialized readback without Calendar must remain idempotent")

        fake.insert(repeatingRequest(owned))
        let repeatingAddCount = fake.addCount
        _ = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: true),
            now: now
        )
        XCTAssertEqual(fake.addCount, repeatingAddCount + 1)
        XCTAssertFalse((fake.pending.first { $0.identifier == owned.identifier }?.trigger as? UNCalendarNotificationTrigger)?.repeats ?? true)

        _ = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: false, dailyAgenda: false),
            now: now
        )
        XCTAssertTrue(fake.pending.filter { LocalNotificationScheduler.owns($0.identifier) }.isEmpty)
        XCTAssertTrue(fake.pending.contains { $0.identifier == "other.app.request" })
        for request in malformedAgendaRequests() {
            XCTAssertTrue(fake.pending.contains { $0.identifier == request.identifier })
        }
    }

    func testMixedFavoriteDailyOrderingAndBoundedDailyContent() async throws {
        let catalog = try AgendaCatalog.load().0
        let spread = catalog.festivalDays().flatMap { day in
            catalog.events.filter { $0.schedule.startDate.map(AgendaTime.festivalDayString) == day }.prefix(6)
        }
        let favorites = Set(spread.prefix(45).map(\.id))
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))

        let favoriteFake = FakeNotificationCenter()
        _ = await LocalNotificationScheduler(center: favoriteFake.client).reconcile(
            catalog: catalog,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        let dailyFake = FakeNotificationCenter()
        _ = await LocalNotificationScheduler(center: dailyFake.client).reconcile(
            catalog: catalog,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: false, dailyAgenda: true),
            now: now
        )
        let expected = Set((favoriteFake.pending + dailyFake.pending).sorted {
            let left = LocalNotificationScheduler.fireDate($0) ?? .distantFuture
            let right = LocalNotificationScheduler.fireDate($1) ?? .distantFuture
            return left == right ? $0.identifier < $1.identifier : left < right
        }.prefix(48).map(\.identifier))

        let mixedFake = FakeNotificationCenter()
        let report = await LocalNotificationScheduler(center: mixedFake.client).reconcile(
            catalog: catalog,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: true),
            now: now
        )
        XCTAssertEqual(report.scheduledIDs, expected)
        XCTAssertEqual(report.dailyDays.count, report.dailyCount)
        XCTAssertEqual(report.dailyDays, report.dailyDays.sorted())
        for request in mixedFake.pending where request.identifier.hasPrefix(LocalNotificationScheduler.dailyPrefix) {
            XCTAssertLessThanOrEqual(request.content.body.count, 240)
            XCTAssertLessThanOrEqual(request.content.body.components(separatedBy: " · ").count, 4)
        }
    }

    func testDailySummarySkipsDayWhoseOnlyFavoriteEndedBeforeNine() async throws {
        let original = try AgendaCatalog.load().0
        let event = try XCTUnwrap(original.events.first { $0.schedule.endDate != nil })
        let catalog = try endedBeforeNineCatalog(eventID: event.id)
        let fake = FakeNotificationCenter()
        let report = await LocalNotificationScheduler(center: fake.client).reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: false, dailyAgenda: true),
            now: try XCTUnwrap(AgendaTime.parse("2026-08-17T12:00:00+02:00"))
        )
        XCTAssertEqual(report.dailyCount, 0)
        XCTAssertTrue(fake.pending.isEmpty)
    }

    func testChangedCancelledTombstonedAndMidRepairReconcile() async throws {
        let original = try AgendaCatalog.load().0
        let events = original.events.filter { $0.schedule.startDate != nil }
        let changedID = try XCTUnwrap(events.first?.id)
        let cancelledID = try XCTUnwrap(events.dropFirst().first?.id)
        let tombstoneFixtureID = "fmg26-20260815-2000-jardins-sedeta-festigabal-2026-dissabte"
        let favorites: Set<String> = [changedID, cancelledID, tombstoneFixtureID]
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))
        let fake = FakeNotificationCenter()
        let scheduler = LocalNotificationScheduler(center: fake.client)
        _ = await scheduler.reconcile(
            catalog: original,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        let changedIdentifier = LocalNotificationScheduler.favoritePrefix + changedID
        let originalFire = try XCTUnwrap(LocalNotificationScheduler.fireDate(
            try XCTUnwrap(fake.pending.first { $0.identifier == changedIdentifier })
        ))

        let changed = try rescheduledCatalog(eventID: changedID, hours: 1)
        _ = await scheduler.reconcile(
            catalog: changed,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        let newFire = try XCTUnwrap(LocalNotificationScheduler.fireDate(
            try XCTUnwrap(fake.pending.first { $0.identifier == changedIdentifier })
        ))
        XCTAssertEqual(newFire.timeIntervalSince(originalFire), 60 * 60)

        let cancelled = try cancelledCatalog(eventID: cancelledID)
        _ = await scheduler.reconcile(
            catalog: cancelled,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertFalse(fake.pending.contains { $0.identifier == LocalNotificationScheduler.favoritePrefix + cancelledID })

        let tombstoned = try tombstonedCatalog()
        _ = await scheduler.reconcile(
            catalog: tombstoned,
            favoriteIDs: favorites,
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertFalse(fake.pending.contains { $0.identifier == LocalNotificationScheduler.favoritePrefix + tombstoneFixtureID })

        fake.insert(UNNotificationRequest(identifier: changedIdentifier, content: UNMutableNotificationContent(), trigger: nil))
        fake.failAdds = true
        var report = await scheduler.reconcile(
            catalog: changed,
            favoriteIDs: [changedID],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertFalse(report.isScheduled(changedIdentifier))
        fake.failAdds = false
        report = await scheduler.reconcile(
            catalog: changed,
            favoriteIDs: [changedID],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertTrue(report.isScheduled(changedIdentifier))

        let mismatchFake = FakeNotificationCenter()
        mismatchFake.corruptAdds = true
        let mismatchScheduler = LocalNotificationScheduler(center: mismatchFake.client)
        report = await mismatchScheduler.reconcile(
            catalog: changed,
            favoriteIDs: [changedID],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertFalse(report.isScheduled(changedIdentifier), "same ID with mismatched readback must not claim scheduled")
        mismatchFake.corruptAdds = false
        report = await mismatchScheduler.reconcile(
            catalog: changed,
            favoriteIDs: [changedID],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: now
        )
        XCTAssertTrue(report.isScheduled(changedIdentifier))
    }

    func testDeepLinkRoundTrip() {
        let link = AgendaNotificationLink(
            kind: .favorite,
            eventID: "fmg26-20260818-1200-valid-event",
            festivalDay: "2026-08-18"
        )
        XCTAssertEqual(AgendaNotificationLink(userInfo: link.userInfo), link)
        XCTAssertNil(AgendaNotificationLink(userInfo: [:]))
        XCTAssertNil(AgendaNotificationLink(userInfo: [
            AgendaNotificationLink.kindKey: "favorite",
            AgendaNotificationLink.festivalDayKey: "18-08-2026"
        ]))
        XCTAssertNil(AgendaNotificationLink(userInfo: [
            AgendaNotificationLink.kindKey: "favorite",
            AgendaNotificationLink.festivalDayKey: "2026-08-18"
        ]))
        XCTAssertNil(AgendaNotificationLink(userInfo: [
            AgendaNotificationLink.kindKey: "daily",
            AgendaNotificationLink.eventIDKey: "fmg26-20260818-1200-valid-event",
            AgendaNotificationLink.festivalDayKey: "2026-08-18"
        ]))
    }

    func testDurableLinkConsumesOnceAndRejectsUnknownDay() throws {
        let catalog = try AgendaCatalog.load().0
        let suite = "AgendaNotificationLinkStore.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AgendaNotificationLinkStore(defaults: defaults)
        let event = try XCTUnwrap(catalog.events.first)
        let link = AgendaNotificationLink(
            kind: .favorite,
            eventID: event.id,
            festivalDay: AgendaTime.festivalDayString(for: try XCTUnwrap(event.schedule.startDate))
        )
        let live = expectation(forNotification: AgendaNotificationDelegate.didOpen, object: nil)
        store.store(link)
        wait(for: [live], timeout: 2)
        XCTAssertEqual(store.consume(in: catalog), link)
        XCTAssertNil(store.consume(in: catalog), "terminated-launch handoff must be consumed exactly once")

        store.store(.init(kind: .daily, eventID: nil, festivalDay: "2026-08-31"))
        XCTAssertNil(store.consume(in: catalog))

        let actualDay = AgendaTime.festivalDayString(for: try XCTUnwrap(event.schedule.startDate))
        let wrongDay = try XCTUnwrap(catalog.festivalDays().first { $0 != actualDay })
        store.store(.init(kind: .favorite, eventID: event.id, festivalDay: wrongDay))
        XCTAssertNil(store.consume(in: catalog), "live favorite link day must bind the event")
    }

    func testDelegatePersistsBeforeMainActorWakeup() throws {
        let catalog = try AgendaCatalog.load().0
        let event = try XCTUnwrap(catalog.events.first)
        let suite = "AgendaNotificationDelegate.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AgendaNotificationLinkStore(defaults: defaults)
        let delegate = AgendaNotificationDelegate(linkStore: store)
        let link = AgendaNotificationLink(
            kind: .favorite,
            eventID: event.id,
            festivalDay: AgendaTime.festivalDayString(for: try XCTUnwrap(event.schedule.startDate))
        )
        let wake = expectation(forNotification: AgendaNotificationDelegate.didOpen, object: nil)
        delegate.receive(userInfo: link.userInfo)
        XCTAssertEqual(store.consume(in: catalog), link, "durable handoff is available before UI wakeup")
        wait(for: [wake], timeout: 2)
    }

    func testSharedGenerationRejectsReverseCompletionAndStaleMutation() async throws {
        let catalog = try AgendaCatalog.load().0
        let event = try XCTUnwrap(catalog.events.first)
        let fake = FakeNotificationCenter()
        fake.settingsDelays = [.milliseconds(150), .zero]
        let scheduler = LocalNotificationScheduler(center: fake.client)
        let gate = AgendaNotificationReconcileGate()
        let firstGeneration = gate.next()
        let first = Task {
            await scheduler.reconcile(
                catalog: catalog,
                favoriteIDs: [event.id],
                preferences: .init(favoriteReminders: true, dailyAgenda: false),
                now: AgendaTime.parse("2026-08-13T12:00:00+02:00")!,
                generation: firstGeneration,
                isCurrent: gate.isCurrent
            )
        }
        try? await Task.sleep(for: .milliseconds(20))
        let secondGeneration = gate.next()
        let second = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: false, dailyAgenda: false),
            now: AgendaTime.parse("2026-08-13T12:00:00+02:00")!,
            generation: secondGeneration,
            isCurrent: gate.isCurrent
        )
        XCTAssertNotNil(second)
        let firstResult = await first.value
        XCTAssertNil(firstResult)
        XCTAssertTrue(fake.pending.filter { LocalNotificationScheduler.owns($0.identifier) }.isEmpty)

        let addFake = FakeNotificationCenter()
        addFake.blockNextAdd = true
        let addBlocked = expectation(description: "old add entered")
        addFake.onAddBlocked = { addBlocked.fulfill() }
        let addScheduler = LocalNotificationScheduler(center: addFake.client)
        let addGate = AgendaNotificationReconcileGate()
        let oldGeneration = addGate.next()
        let staleAdd = Task {
            await addScheduler.reconcile(
                catalog: catalog,
                favoriteIDs: [event.id],
                preferences: .init(favoriteReminders: true, dailyAgenda: false),
                now: AgendaTime.parse("2026-08-13T12:00:00+02:00")!,
                generation: oldGeneration,
                isCurrent: addGate.isCurrent
            )
        }
        await fulfillment(of: [addBlocked], timeout: 2)
        XCTAssertTrue(addFake.hasBlockedAdd)
        let newestGeneration = addGate.next()
        let newest = await addScheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: false, dailyAgenda: false),
            now: AgendaTime.parse("2026-08-13T12:00:00+02:00")!,
            generation: newestGeneration,
            isCurrent: addGate.isCurrent
        )
        XCTAssertNotNil(newest)
        addFake.resumeBlockedAdd()
        let staleResult = await staleAdd.value
        XCTAssertNil(staleResult)
        XCTAssertTrue(addFake.pending.filter { LocalNotificationScheduler.owns($0.identifier) }.isEmpty)
    }

    func testConcurrentAuthorizationRequestsCoalesce() async throws {
        let fake = FakeNotificationCenter(permission: .init(
            authorization: .notDetermined,
            alertsEnabled: false,
            soundsEnabled: false
        ))
        fake.permissionAfterRequest = .init(authorization: .authorized, alertsEnabled: true, soundsEnabled: true)
        fake.authorizationDelay = .milliseconds(100)
        let scheduler = LocalNotificationScheduler(center: fake.client)
        async let first = scheduler.requestAuthorization()
        async let second = scheduler.requestAuthorization()
        let firstPermission = await first
        let secondPermission = await second
        let permissions = [firstPermission, secondPermission]
        XCTAssertEqual(fake.requestCount, 1)
        XCTAssertTrue(permissions.allSatisfy { $0.authorization == .authorized })

        let catalog = try AgendaCatalog.load().0
        let event = try XCTUnwrap(catalog.events.first)
        let report = await scheduler.reconcile(
            catalog: catalog,
            favoriteIDs: [event.id],
            preferences: .init(favoriteReminders: true, dailyAgenda: false),
            now: AgendaTime.parse("2026-08-13T12:00:00+02:00")!
        )
        XCTAssertEqual(report.scheduledIDs.count, 1)
    }

    @MainActor
    func testPreferenceOffWinsBlockedAuthorization() async throws {
        let catalog = try AgendaCatalog.load().0
        let suite = "AgendaNotificationPreference.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AgendaState(defaults: defaults)
        let fake = FakeNotificationCenter(permission: .init(
            authorization: .notDetermined,
            alertsEnabled: false,
            soundsEnabled: false
        ))
        fake.permissionAfterRequest = .init(authorization: .authorized, alertsEnabled: true, soundsEnabled: true)
        fake.blockNextAuthorization = true
        let authorizationBlocked = expectation(description: "authorization request entered")
        fake.onAuthorizationBlocked = { authorizationBlocked.fulfill() }
        let scheduler = LocalNotificationScheduler(center: fake.client)
        let gate = AgendaNotificationReconcileGate()
        let now = try XCTUnwrap(AgendaTime.parse("2026-08-13T12:00:00+02:00"))

        let enableGeneration = state.beginNotificationPreferenceIntent(.favoriteReminders, enabled: true)
        let enabling = Task { @MainActor in
            await state.completeNotificationPreferenceIntent(
                .favoriteReminders,
                enabled: true,
                generation: enableGeneration,
                catalog: catalog,
                scheduler: scheduler,
                gate: gate,
                now: now
            )
        }
        await fulfillment(of: [authorizationBlocked], timeout: 2)

        let disableGeneration = state.beginNotificationPreferenceIntent(.favoriteReminders, enabled: false)
        await state.completeNotificationPreferenceIntent(
            .favoriteReminders,
            enabled: false,
            generation: disableGeneration,
            catalog: catalog,
            scheduler: scheduler,
            gate: gate,
            now: now
        )
        fake.resumeBlockedAuthorization()
        await enabling.value
        await state.reconcileNotifications(catalog: catalog, scheduler: scheduler, gate: gate, now: now)

        XCTAssertFalse(state.favoriteRemindersEnabled)
        XCTAssertFalse(state.dailyAgendaEnabled)
        XCTAssertEqual(state.notificationReport?.permission.authorization, .authorized)
        XCTAssertEqual(state.notificationReport?.scheduledIDs.count, 0)
        XCTAssertTrue(fake.pending.filter { LocalNotificationScheduler.owns($0.identifier) }.isEmpty)
    }

    private func nonAgendaRequest() -> UNNotificationRequest {
        UNNotificationRequest(identifier: "other.app.request", content: UNMutableNotificationContent(), trigger: nil)
    }

    private func malformedAgendaRequests() -> [UNNotificationRequest] {
        [
            "agenda.favoriteX.fmg26-20260818-1200-near-prefix",
            "agenda.favorite.bad",
            "agenda.dailyX.2026-08-18",
            "agenda.daily.2026-99-99"
        ].map { UNNotificationRequest(identifier: $0, content: UNMutableNotificationContent(), trigger: nil) }
    }

    private func repeatingRequest(_ request: UNNotificationRequest) -> UNNotificationRequest {
        let copy = serializedRequestWithoutCalendar(request)
        return UNNotificationRequest(
            identifier: copy.identifier,
            content: copy.content,
            trigger: UNCalendarNotificationTrigger(
                dateMatching: (copy.trigger as! UNCalendarNotificationTrigger).dateComponents,
                repeats: true
            )
        )
    }

    private func serializedRequestWithoutCalendar(_ request: UNNotificationRequest) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = request.content.title
        content.body = request.content.body
        content.sound = request.content.sound
        content.interruptionLevel = request.content.interruptionLevel
        content.userInfo = request.content.userInfo
        var components = (request.trigger as! UNCalendarNotificationTrigger).dateComponents
        components.calendar = nil
        return UNNotificationRequest(
            identifier: request.identifier,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }

    private func rescheduledCatalog(eventID: String, hours: Int) throws -> AgendaCatalog {
        try mutateCatalog(eventID: eventID) { event in
            event["revision"] = (event["revision"] as! Int) + 1
            var schedule = event["schedule"] as! [String: Any]
            schedule["start"] = self.shift(schedule["start"] as! String, hours: hours)
            if let end = schedule["end"] as? String { schedule["end"] = self.shift(end, hours: hours) }
            event["schedule"] = schedule
            var claims = event["claims"] as! [[String: Any]]
            for index in claims.indices where claims[index]["outcome"] as? String != "rejected" {
                var observed = claims[index]["observed"] as! [String: Any]
                observed["start"] = schedule["start"]
                observed["end"] = schedule["end"]
                claims[index]["observed"] = observed
            }
            event["claims"] = claims
        }
    }

    private func cancelledCatalog(eventID: String) throws -> AgendaCatalog {
        try mutateCatalog(eventID: eventID) { event in
            event["revision"] = (event["revision"] as! Int) + 1
            event["status"] = AgendaEventStatus.cancelled.rawValue
            event["statusNote"] = "Cancelled fixture."
            var claims = event["claims"] as! [[String: Any]]
            for index in claims.indices where claims[index]["outcome"] as? String != "rejected" {
                var observed = claims[index]["observed"] as! [String: Any]
                observed["status"] = AgendaEventStatus.cancelled.rawValue
                claims[index]["observed"] = observed
            }
            event["claims"] = claims
        }
    }

    private func endedBeforeNineCatalog(eventID: String) throws -> AgendaCatalog {
        try mutateCatalog(eventID: eventID) { event in
            event["revision"] = (event["revision"] as! Int) + 1
            var schedule = event["schedule"] as! [String: Any]
            schedule["start"] = "2026-08-18T08:00:00+02:00"
            schedule["end"] = "2026-08-18T08:30:00+02:00"
            schedule["endStatus"] = "source-provided"
            event["schedule"] = schedule
            var claims = event["claims"] as! [[String: Any]]
            for index in claims.indices where claims[index]["outcome"] as? String != "rejected" {
                var observed = claims[index]["observed"] as! [String: Any]
                observed["start"] = schedule["start"]
                observed["end"] = schedule["end"]
                claims[index]["observed"] = observed
            }
            event["claims"] = claims
        }
    }

    private func mutateCatalog(
        eventID: String,
        mutation: (inout [String: Any]) -> Void
    ) throws -> AgendaCatalog {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var events = json["events"] as! [[String: Any]]
        let index = try XCTUnwrap(events.firstIndex { $0["id"] as? String == eventID })
        mutation(&events[index])
        json["events"] = events
        return try AgendaCatalog.decode(JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }

    private func tombstonedCatalog() throws -> AgendaCatalog {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Agenda2026", withExtension: "json"))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixtureURL = repository.appending(path: "deployment/agenda/fixtures/tombstone-1.1.valid.json")
        let tombstone = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixtureURL)) as? [String: Any])
        json["schemaVersion"] = AgendaCatalog.forwardSchemaVersion
        json["events"] = (json["events"] as! [[String: Any]]).filter { $0["id"] as? String != tombstone["id"] as? String }
        json["tombstones"] = [tombstone]
        var sources = json["sources"] as! [[String: Any]]
        let sourceID = (tombstone["sourceIds"] as! [String])[0]
        let index = try XCTUnwrap(sources.firstIndex { $0["id"] as? String == sourceID })
        sources[index]["retrievedAt"] = "2026-08-18T03:12:00+02:00"
        sources[index]["contentSha256"] = String(repeating: "a", count: 64)
        json["sources"] = sources
        return try AgendaCatalog.decode(JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]))
    }

    private func shift(_ value: String, hours: Int) -> String {
        let date = AgendaTime.parse(value)!.addingTimeInterval(TimeInterval(hours * 60 * 60))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = AgendaTime.zone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXX"
        return formatter.string(from: date)
    }
}

private final class FakeNotificationCenter: @unchecked Sendable {
    var permission: AgendaNotificationPermission
    var permissionAfterRequest: AgendaNotificationPermission?
    var failAdds = false
    var corruptAdds = false
    var settingsDelays: [Duration] = []
    var authorizationDelay: Duration = .zero
    var blockNextAuthorization = false
    var onAuthorizationBlocked: (() -> Void)?
    var blockNextAdd = false
    var onAddBlocked: (() -> Void)?
    private var blockedAuthorization: CheckedContinuation<Void, Never>?
    private var blockedAdd: CheckedContinuation<Void, Never>?
    private var settingsCall = 0
    private(set) var requestCount = 0
    private(set) var addCount = 0
    private var requests: [String: UNNotificationRequest] = [:]

    init(permission: AgendaNotificationPermission = .init(
        authorization: .authorized,
        alertsEnabled: true,
        soundsEnabled: true
    )) {
        self.permission = permission
    }

    var pending: [UNNotificationRequest] { requests.values.sorted { $0.identifier < $1.identifier } }
    var hasBlockedAdd: Bool { blockedAdd != nil }

    var client: AgendaNotificationCenter {
        AgendaNotificationCenter(
            settings: {
                let index = self.settingsCall
                self.settingsCall += 1
                if self.settingsDelays.indices.contains(index) {
                    try? await Task.sleep(for: self.settingsDelays[index])
                }
                return self.permission
            },
            requestAuthorization: {
                self.requestCount += 1
                if self.blockNextAuthorization {
                    self.blockNextAuthorization = false
                    self.onAuthorizationBlocked?()
                    await withCheckedContinuation { self.blockedAuthorization = $0 }
                }
                if self.authorizationDelay != .zero { try? await Task.sleep(for: self.authorizationDelay) }
                if let permission = self.permissionAfterRequest { self.permission = permission }
                return self.permission.authorization.allowsScheduling
            },
            pending: { self.pending },
            add: { request in
                if self.failAdds { throw URLError(.cannotWriteToFile) }
                if self.blockNextAdd {
                    self.blockNextAdd = false
                    self.onAddBlocked?()
                    await withCheckedContinuation { self.blockedAdd = $0 }
                }
                self.addCount += 1
                self.requests[request.identifier] = self.corruptAdds
                    ? UNNotificationRequest(identifier: request.identifier, content: UNMutableNotificationContent(), trigger: nil)
                    : request
            },
            remove: { identifiers in identifiers.forEach { self.requests.removeValue(forKey: $0) } }
        )
    }

    func insert(_ request: UNNotificationRequest) {
        requests[request.identifier] = request
    }

    func resumeBlockedAdd() {
        let continuation = blockedAdd
        blockedAdd = nil
        continuation?.resume()
    }

    func resumeBlockedAuthorization() {
        let continuation = blockedAuthorization
        blockedAuthorization = nil
        continuation?.resume()
    }
}
