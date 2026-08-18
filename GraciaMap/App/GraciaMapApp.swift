import SwiftUI

@main
struct GraciaMapApp: App {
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

    init() {
        let reset = ProcessInfo.processInfo.arguments.contains("-reset-state")
        let networkEnabled = !ProcessInfo.processInfo.arguments.contains("-disable-network")
        _festivalState = State(initialValue: FestivalAppState(reset: reset))
        #if AGENDA_DESTINATION
        _agendaState = State(initialValue: AgendaState(reset: reset))
        #endif
        _datasetResult = State(initialValue: Result {
            try DatasetStore(enabled: DatasetStore.featureEnabled && networkEnabled)
        })
        #if AGENDA_DESTINATION
        _agendaResult = State(initialValue: Result {
            try AgendaStore(enabled: AgendaStore.featureEnabled && networkEnabled)
        })
        #endif
    }

    var body: some View {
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

    #if AGENDA_DESTINATION
    @ViewBuilder
    private var agendaDestination: some View {
        switch (agendaResult, datasetResult) {
        case (.success(let agenda), .success(let dataset)):
            AgendaView(
                store: agenda,
                state: agendaState,
                festivalState: festivalState,
                festivalCatalog: dataset.catalog,
                location: location
            )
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
}
