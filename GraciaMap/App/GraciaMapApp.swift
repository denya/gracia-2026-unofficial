import SwiftUI

@main
struct GraciaMapApp: App {
    #if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS
    @UIApplicationDelegateAdaptor(AgendaNotificationDelegate.self) private var notificationDelegate
    #endif

    var body: some Scene {
        WindowGroup {
            AppShell()
        }
    }
}

@MainActor
private struct AppShell: View {
    @State private var festivalState: FestivalAppState
    #if AGENDA_DESTINATION
    @State private var agendaState: AgendaState
    #endif
    @State private var location = LocationController()
    @State private var datasetResult: Result<DatasetStore, Error>
    #if AGENDA_DESTINATION
    @State private var agendaResult: Result<AgendaStore, Error>
    #endif
    #if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS
    @State private var notificationScheduler = LocalNotificationScheduler()
    @State private var notificationGate = AgendaNotificationReconcileGate()
    #endif

    init() {
        let reset = ProcessInfo.processInfo.arguments.contains("-reset-state")
        let networkEnabled = !ProcessInfo.processInfo.arguments.contains("-disable-network")
        _festivalState = State(initialValue: FestivalAppState(reset: reset))
        #if AGENDA_DESTINATION
        let agendaState = AgendaState(reset: reset)
        #if AGENDA_NOTIFICATIONS && DEBUG
        if let favoriteIndex = ProcessInfo.processInfo.arguments.firstIndex(of: "-agenda-seed-favorite"),
           ProcessInfo.processInfo.arguments.indices.contains(favoriteIndex + 1) {
            agendaState.toggleFavorite(ProcessInfo.processInfo.arguments[favoriteIndex + 1])
        }
        if ProcessInfo.processInfo.arguments.contains("-agenda-seed-daily") {
            agendaState.dailyAgendaEnabled = true
        }
        if let dayIndex = ProcessInfo.processInfo.arguments.firstIndex(of: "-agenda-seed-day"),
           ProcessInfo.processInfo.arguments.indices.contains(dayIndex + 1) {
            agendaState.selectDay(ProcessInfo.processInfo.arguments[dayIndex + 1])
        }
        #endif
        _agendaState = State(initialValue: agendaState)
        #endif
        _datasetResult = State(initialValue: Result {
            try DatasetStore(enabled: DatasetStore.featureEnabled && networkEnabled)
        })
        #if AGENDA_DESTINATION
        _agendaResult = State(initialValue: Result {
            try AgendaStore(enabled: AgendaStore.featureEnabled && networkEnabled)
        })
        #endif
        #if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS && DEBUG
        _notificationScheduler = State(initialValue: LocalNotificationScheduler.configured)
        if let eventIndex = ProcessInfo.processInfo.arguments.firstIndex(of: "-agenda-deep-link-event"),
           ProcessInfo.processInfo.arguments.indices.contains(eventIndex + 1),
           let dayIndex = ProcessInfo.processInfo.arguments.firstIndex(of: "-agenda-deep-link-day"),
           ProcessInfo.processInfo.arguments.indices.contains(dayIndex + 1) {
            AgendaNotificationLinkStore.shared.store(AgendaNotificationLink(
                kind: .favorite,
                eventID: ProcessInfo.processInfo.arguments[eventIndex + 1],
                festivalDay: ProcessInfo.processInfo.arguments[dayIndex + 1]
            ))
        }
        #endif
    }

    var body: some View {
        Group {
        #if AGENDA_DESTINATION
        TabView(selection: $festivalState.selectedDestination) {
            FestivalMapView(state: festivalState, location: location, datasetResult: datasetResult)
                .tabItem { Label("Map", systemImage: "map") }
                .tag(AppDestination.map)

            agendaDestination
                .tabItem { Label("Agenda", systemImage: "calendar.day.timeline.left") }
                .tag(AppDestination.agenda)
        }
        #else
        FestivalMapView(state: festivalState, location: location, datasetResult: datasetResult)
        #endif
        }
        #if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS
        .onReceive(NotificationCenter.default.publisher(for: AgendaNotificationDelegate.didOpen)) { _ in
            consumeAgendaLink()
        }
        #endif
    }

    #if AGENDA_DESTINATION
    @ViewBuilder
    private var agendaDestination: some View {
        switch (agendaResult, datasetResult) {
        case (.success(let agenda), .success(let dataset)):
            #if AGENDA_NOTIFICATIONS
            AgendaView(
                store: agenda,
                state: agendaState,
                festivalState: festivalState,
                festivalCatalog: dataset.catalog,
                location: location,
                scheduler: notificationScheduler,
                notificationGate: notificationGate
            )
            #else
            AgendaView(
                store: agenda,
                state: agendaState,
                festivalState: festivalState,
                festivalCatalog: dataset.catalog,
                location: location
            )
            #endif
        case (.failure(let error), _), (_, .failure(let error)):
            ContentUnavailableView(
                "Agenda unavailable",
                systemImage: "calendar.badge.exclamationmark",
                description: Text(error.localizedDescription)
            )
            .accessibilityIdentifier("agenda.error")
        }
    }
    #endif

    #if AGENDA_DESTINATION && AGENDA_NOTIFICATIONS
    private func consumeAgendaLink() {
        guard case .success(let agenda) = agendaResult,
              let link = AgendaNotificationLinkStore.shared.consume(in: agenda.catalog) else { return }
        festivalState.selectedDestination = .agenda
        agendaState.open(eventID: link.eventID, festivalDay: link.festivalDay, in: agenda.catalog)
    }
    #endif
}
