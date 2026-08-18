import CoreLocation
import MapKit
import SwiftUI
import UIKit

#if AGENDA_DESTINATION
private enum AgendaSheet: String, Identifiable {
    case filters
    case status
    #if AGENDA_PLANNER
    case planner
    #endif
    #if AGENDA_NOTIFICATIONS
    case notifications
    #endif
    var id: Self { self }
}

@MainActor
struct AgendaView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var store: AgendaStore
    @Bindable var state: AgendaState
    @Bindable var festivalState: FestivalAppState
    let festivalCatalog: FestivalCatalog
    @Bindable var location: LocationController
    #if AGENDA_NOTIFICATIONS
    let scheduler: LocalNotificationScheduler
    let notificationGate: AgendaNotificationReconcileGate
    #endif
    @State private var now: Date
    @State private var presentedSheet: AgendaSheet?
    @State private var mapFocusedEventID: String?

    #if AGENDA_NOTIFICATIONS
    init(
        store: AgendaStore,
        state: AgendaState,
        festivalState: FestivalAppState,
        festivalCatalog: FestivalCatalog,
        location: LocationController,
        scheduler: LocalNotificationScheduler,
        notificationGate: AgendaNotificationReconcileGate,
        now: Date? = nil
    ) {
        self.store = store
        self.state = state
        self.festivalState = festivalState
        self.festivalCatalog = festivalCatalog
        self.location = location
        self.scheduler = scheduler
        self.notificationGate = notificationGate
        _now = State(initialValue: now ?? AgendaLaunch.nowOverride ?? .now)
    }
    #else
    init(
        store: AgendaStore,
        state: AgendaState,
        festivalState: FestivalAppState,
        festivalCatalog: FestivalCatalog,
        location: LocationController,
        now: Date? = nil
    ) {
        self.store = store
        self.state = state
        self.festivalState = festivalState
        self.festivalCatalog = festivalCatalog
        self.location = location
        _now = State(initialValue: now ?? AgendaLaunch.nowOverride ?? .now)
    }
    #endif

    private var events: [AgendaEvent] {
        state.filteredEvents(in: store.catalog, now: now, location: location.currentLocation(at: now))
    }

    private var selectedEventBinding: Binding<AgendaEvent?> {
        Binding(
            get: { store.catalog.events.first { $0.id == state.selectedEventID } },
            set: { state.selectedEventID = $0?.id }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !dynamicTypeSize.isAccessibilitySize { coverageBanner }
                AgendaDayStrip(
                    days: store.catalog.festivalDays(),
                    selectedDay: state.selectedDay,
                    autoDay: state.autoDay,
                    select: state.selectDay,
                    today: {
                        state.selectToday()
                        state.resolveDay(in: store.catalog, now: now)
                        focusNext()
                    }
                )
                AgendaControlBar(
                    presentation: $state.presentation,
                    grouping: $state.grouping,
                    activeFilterCount: state.activeFilterCount,
                    showStatus: { presentedSheet = .status },
                    showFilters: { presentedSheet = .filters }
                )
                .zIndex(2)
                presentation
            }
            .navigationTitle("Agenda")
            .navigationBarTitleDisplayMode(dynamicTypeSize.isAccessibilitySize ? .inline : .large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(
                        "Data",
                        systemImage: dynamicTypeSize.isAccessibilitySize ? "exclamationmark.triangle" : "checkmark.shield"
                    ) { presentedSheet = .status }
                        .accessibilityLabel("Agenda data")
                        .accessibilityIdentifier("agenda.status")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    #if AGENDA_PLANNER
                    if AgendaFeatures.planner {
                        Button("Plan", systemImage: "text.magnifyingglass") { presentedSheet = .planner }
                            .accessibilityIdentifier("agenda.plan")
                    }
                    #endif
                    #if AGENDA_NOTIFICATIONS
                    if AgendaFeatures.notifications {
                        Button("Notifications", systemImage: "bell.badge") { presentedSheet = .notifications }
                            .accessibilityLabel("Notification settings")
                            .accessibilityIdentifier("agenda.notifications")
                    }
                    #endif
                    Button("Next", systemImage: "arrow.down.to.line.compact", action: focusNext)
                        .accessibilityIdentifier("agenda.next")
                }
            }
            .searchable(text: $state.searchText, prompt: "Event, artist, tag or place")
            .sheet(item: selectedEventBinding) { event in
                eventDetail(event)
            }
            .sheet(item: $presentedSheet) { sheet in
                switch sheet {
                case .filters:
                    AgendaFilters(state: state, location: location, now: now)
                case .status:
                    AgendaStatus(store: store)
                #if AGENDA_PLANNER
                case .planner:
                    AgendaPlannerSheet(
                        catalog: store.catalog,
                        context: plannerContext,
                        now: now,
                        adapter: {
                            #if DEBUG
                            FoundationModelsPlannerAdapter.configured
                            #else
                            FoundationModelsPlannerAdapter.live
                            #endif
                        }(),
                        favoriteAction: state.toggleFavorite
                    )
                #endif
                #if AGENDA_NOTIFICATIONS
                case .notifications:
                    AgendaNotificationSettings(
                        catalog: store.catalog,
                        state: state,
                        scheduler: scheduler,
                        gate: notificationGate,
                        now: now
                    )
                #endif
                }
            }
            .alert(
                "Event no longer listed",
                isPresented: Binding(
                    get: { state.removedEventNotice != nil },
                    set: { if !$0 { state.removedEventNotice = nil } }
                )
            ) {
                if let replacementID = state.removedEventNotice?.replacementEventID,
                   store.catalog.events.contains(where: { $0.id == replacementID }) {
                    Button("Open replacement") {
                        if let replacement = store.catalog.events.first(where: { $0.id == replacementID }),
                           let start = replacement.schedule.startDate {
                            state.open(
                                eventID: replacementID,
                                festivalDay: AgendaTime.festivalDayString(for: start),
                                in: store.catalog
                            )
                        }
                    }
                }
                Button("OK", role: .cancel) { state.removedEventNotice = nil }
            } message: {
                Text(state.removedEventNotice?.reason ?? "This event is no longer in the current sourced agenda.")
            }
        }
        .task(id: store.dataVersion) {
            state.reconcile(in: store.catalog)
            #if AGENDA_NOTIFICATIONS
            consumePendingLink()
            #endif
            state.resolveDay(in: store.catalog, now: now)
            if state.listAnchorEventID == nil { focusNext() }
            #if AGENDA_NOTIFICATIONS
            await reconcileNotifications()
            #endif
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                if AgendaLaunch.nowOverride == nil { now = .now }
                state.resolveDay(in: store.catalog, now: now)
                #if AGENDA_NOTIFICATIONS
                consumePendingLink()
                #endif
                await store.checkForUpdates()
                #if AGENDA_NOTIFICATIONS
                await reconcileNotifications()
                #endif
            } else if scenePhase == .background {
                store.cancelCheck()
            }
        }
        .task {
            guard AgendaLaunch.nowOverride == nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                now = .now
            }
        }
        .onChange(of: store.status) { oldStatus, newStatus in
            guard newStatus != .idle else { return }
            let message = if oldStatus == .installing && newStatus == .upToDate {
                "Agenda update installed, now version \(store.dataVersion)"
            } else if newStatus == .upToDate {
                "Agenda up to date, version \(store.dataVersion)"
            } else {
                newStatus.message
            }
            UIAccessibility.post(notification: .announcement, argument: message)
        }
        #if AGENDA_NOTIFICATIONS
        .onChange(of: state.favoriteIDs) { _, _ in Task { await reconcileNotifications() } }
        .onChange(of: state.favoriteRemindersEnabled) { _, _ in Task { await reconcileNotifications() } }
        .onChange(of: state.dailyAgendaEnabled) { _, _ in Task { await reconcileNotifications() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            Task { await reconcileNotifications() }
        }
        #endif
    }

    #if AGENDA_PLANNER
    private var plannerContext: PlannerContext {
        let current = location.currentLocation(at: now)
        return PlannerContext(
            selectedDay: state.selectedDay,
            selectedTypes: state.selectedTypes,
            scope: state.scope,
            searchText: state.searchText,
            favoriteIDs: state.favoriteIDs,
            location: current.map { PlannerLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        )
    }
    #endif

    #if AGENDA_NOTIFICATIONS
    private func consumePendingLink() {
        guard let link = AgendaNotificationLinkStore.shared.consume(in: store.catalog) else { return }
        festivalState.selectedDestination = .agenda
        state.open(eventID: link.eventID, festivalDay: link.festivalDay, in: store.catalog)
    }

    private func reminderStatus(for event: AgendaEvent) -> String? {
        guard state.favoriteIDs.contains(event.id) else { return nil }
        if event.status == .cancelled || event.status == .postponed { return "Unavailable for changed event" }
        guard let start = event.schedule.startDate, start.addingTimeInterval(-30 * 60) > now else {
            return "Too late for a 30-minute reminder."
        }
        if state.notificationReport?.permission.authorization == .denied { return "Denied" }
        let identifier = LocalNotificationScheduler.favoritePrefix + event.id
        return state.notificationReport?.isScheduled(identifier) == true ? "On" : "Off"
    }

    private func toggleFavoriteReminders() {
        let enabled = !state.favoriteRemindersEnabled
        let generation = state.beginNotificationPreferenceIntent(.favoriteReminders, enabled: enabled)
        Task {
            await state.completeNotificationPreferenceIntent(
                .favoriteReminders,
                enabled: enabled,
                generation: generation,
                catalog: store.catalog,
                scheduler: scheduler,
                gate: notificationGate,
                now: now
            )
        }
    }

    private func reconcileNotifications() async {
        await state.reconcileNotifications(
            catalog: store.catalog,
            scheduler: scheduler,
            gate: notificationGate,
            now: now,
        )
    }
    #endif

    @ViewBuilder
    private var coverageBanner: some View {
        if store.status == .failed {
            AgendaBanner(
                icon: "wifi.slash",
                title: "Offline or update unavailable",
                detail: "Using \(store.source.rawValue.lowercased()) version \(store.dataVersion), verified \(AgendaFormat.relativeVerification(store.catalog.lastVerifiedAt, now: now))."
            )
        } else if store.catalog.isStale(at: now) {
            AgendaBanner(
                icon: "clock.badge.exclamationmark",
                title: "Agenda may be out of date",
                detail: "Partial coverage; last verified \(AgendaFormat.relativeVerification(store.catalog.lastVerifiedAt, now: now)). Check sources before relying on a provisional event."
            )
        } else if store.catalog.coverage.status == "partial" {
            AgendaBanner(
                icon: "exclamationmark.triangle",
                title: "Partial agenda",
                detail: "\(store.catalog.events.count) sourced events. \(store.catalog.coverage.note)"
            )
        }
    }

    @ViewBuilder
    private var presentation: some View {
        switch state.presentation {
        case .list:
            AgendaList(
                events: events,
                grouping: state.grouping,
                now: now,
                favorites: state.favoriteIDs,
                anchor: $state.listAnchorEventID,
                select: { state.selectedEventID = $0.id },
                favorite: { state.toggleFavorite($0.id) }
            )
        case .calendar:
            AgendaCalendar(
                events: events,
                now: now,
                favorites: state.favoriteIDs,
                anchor: $state.listAnchorEventID,
                select: { state.selectedEventID = $0.id },
                favorite: { state.toggleFavorite($0.id) }
            )
        case .map:
            AgendaMap(
                events: events,
                festivalCatalog: festivalCatalog,
                festivalState: festivalState,
                now: now,
                showsUserLocation: location.currentLocation(at: now) != nil,
                emptyMessage: state.scope == .nearby && location.currentLocation(at: now) == nil
                    ? "Nearby needs a fresh location. Clear filters or use current location."
                    : "No events match this day, search, and filters.",
                clearFilters: state.clearFilters,
                focusedEventID: mapFocusedEventID,
                selectedEventID: $state.selectedEventID
            )
        }
    }

    private func focusNext() {
        guard let event = state.nextActionable(in: store.catalog, now: now) else { return }
        let day = AgendaTime.festivalDayString(for: event.schedule.startDate ?? now)
        state.selectedDay = day
        state.listAnchorEventID = event.id
    }

    @ViewBuilder
    private func eventDetail(_ event: AgendaEvent) -> some View {
        #if AGENDA_NOTIFICATIONS
        AgendaEventDetail(
            event: event,
            catalog: store.catalog,
            coverage: store.catalog.coverage,
            now: now,
            isFavorite: state.favoriteIDs.contains(event.id),
            favorite: { state.toggleFavorite(event.id) },
            showOnMap: { showOnMap(event) },
            searchTag: { tag in state.searchText = tag; state.selectedEventID = nil },
            reminderStatus: reminderStatus(for: event),
            reminderAction: { toggleFavoriteReminders() }
        )
        #else
        AgendaEventDetail(
            event: event,
            catalog: store.catalog,
            coverage: store.catalog.coverage,
            now: now,
            isFavorite: state.favoriteIDs.contains(event.id),
            favorite: { state.toggleFavorite(event.id) },
            showOnMap: { showOnMap(event) },
            searchTag: { tag in state.searchText = tag; state.selectedEventID = nil }
        )
        #endif
    }

    private func showOnMap(_ event: AgendaEvent) {
        state.presentation = .map
        state.selectedEventID = nil
        mapFocusedEventID = event.id
        let coordinate = AgendaMap.coordinate(for: event, in: festivalCatalog)
        festivalState.mapPosition = .camera(MapCamera(centerCoordinate: coordinate, distance: 650, heading: 0, pitch: 0))
    }
}

private enum AgendaLaunch {
    static var nowOverride: Date? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-agenda-now"),
              arguments.indices.contains(index + 1) else { return nil }
        return AgendaTime.parse(arguments[index + 1])
    }
}

private enum AgendaFormat {
    static func day(_ value: String) -> (weekday: String, number: String) {
        guard let date = AgendaTime.parse(value + "T12:00:00+02:00") else { return ("", value) }
        let formatter = DateFormatter()
        formatter.timeZone = AgendaTime.zone
        formatter.locale = Locale(identifier: "ca_ES")
        formatter.dateFormat = "EEE"
        let weekday = formatter.string(from: date).replacingOccurrences(of: ".", with: "").capitalized
        formatter.dateFormat = "d"
        return (weekday, formatter.string(from: date))
    }

    static func fullDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = AgendaTime.zone
        formatter.locale = Locale(identifier: "en_ES")
        formatter.dateFormat = "EEE, d MMM · HH:mm"
        return formatter.string(from: date)
    }

    static func relativeVerification(_ value: String, now: Date) -> String {
        guard let date = AgendaTime.parse(value) else { return "at an unknown time" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en")
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

private struct AgendaBanner: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption.weight(.bold))
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(.orange)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.09))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("agenda.coverage")
    }
}

private struct AgendaDayStrip: View {
    let days: [String]
    let selectedDay: String?
    let autoDay: Bool
    let select: (String) -> Void
    let today: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                AgendaDayButton(title: autoDay ? "Today" : "Auto", subtitle: "Next", selected: autoDay, action: today)
                ForEach(days, id: \.self) { day in
                    let label = AgendaFormat.day(day)
                    AgendaDayButton(
                        title: label.weekday,
                        subtitle: label.number,
                        selected: !autoDay && selectedDay == day,
                        action: { select(day) }
                    )
                    .accessibilityLabel("\(label.weekday) \(label.number) August")
                    .accessibilityValue(!autoDay && selectedDay == day ? "Selected" : "")
                    .accessibilityIdentifier("agenda.day.\(day)")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("agenda.days")
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AgendaDayButton: View {
    let title: String
    let subtitle: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        if #available(iOS 26, *) {
            if selected {
                Button(action: action) { label }.buttonStyle(.glassProminent)
            } else {
                Button(action: action) { label }.buttonStyle(.glass)
            }
        } else {
            if selected {
                Button(action: action) { label }.buttonStyle(.borderedProminent)
            } else {
                Button(action: action) { label }.buttonStyle(.bordered)
            }
        }
    }

    private var label: some View {
        VStack(spacing: 1) {
            Text(title).font(.caption2.weight(.medium))
            Text(subtitle).font(.headline.monospacedDigit())
        }
        .frame(minWidth: 44, minHeight: 44)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AgendaControlBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var presentation: AgendaPresentation
    @Binding var grouping: AgendaGrouping
    let activeFilterCount: Int
    let showStatus: () -> Void
    let showFilters: () -> Void

    var body: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 8) { controls.glassEffect(.regular, in: .rect(cornerRadius: 18)) }
            } else {
                controls.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Picker("Presentation", selection: $presentation) {
                ForEach(AgendaPresentation.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("agenda.presentation")

            if presentation == .list && !dynamicTypeSize.isAccessibilitySize {
                Menu {
                    Picker("Group by", selection: $grouping) {
                        ForEach(AgendaGrouping.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "rectangle.3.group")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Group by \(grouping.title)")
                .accessibilityIdentifier("agenda.grouping")
            }

            if dynamicTypeSize.isAccessibilitySize {
                Button(action: showStatus) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Agenda data warning: partial or stale coverage")
            }

            Button(action: showFilters) {
                Image(systemName: activeFilterCount == 0 ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Filters, \(activeFilterCount) active")
            .accessibilityIdentifier("agenda.filters")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

private struct AgendaList: View {
    let events: [AgendaEvent]
    let grouping: AgendaGrouping
    let now: Date
    let favorites: Set<String>
    @Binding var anchor: String?
    let select: (AgendaEvent) -> Void
    let favorite: (AgendaEvent) -> Void

    var body: some View {
        List {
            ForEach(sections, id: \.title) { section in
                Section(section.title) {
                    ForEach(section.events) { event in
                        AgendaEventRow(
                            event: event,
                            now: now,
                            isFavorite: favorites.contains(event.id),
                            showsTime: true,
                            select: { select(event) },
                            favorite: { favorite(event) }
                        )
                        .id(event.id)
                    }
                }
            }
        }
        .accessibilityIdentifier("agenda.list")
        .listStyle(.plain)
        .scrollPosition(id: $anchor)
        .onChange(of: events.map(\.id)) { _, ids in
            guard let target = anchor.flatMap({ ids.contains($0) ? $0 : nil }) ?? ids.first else { return }
            anchor = nil
            Task { @MainActor in
                await Task.yield()
                anchor = target
            }
        }
        .overlay {
            if events.isEmpty {
                ContentUnavailableView(
                    "No matches",
                    systemImage: "calendar.badge.minus",
                    description: Text("Clear search or filters, or choose another festival day.")
                )
            }
        }
        .safeAreaPadding(.bottom, 12)
    }

    private var sections: [(title: String, events: [AgendaEvent])] {
        switch grouping {
        case .time:
            let passed = events.filter { $0.phase(at: now) == .passed }
            let current = events.filter { [.happening, .started].contains($0.phase(at: now)) }
            let upcoming = events.filter { $0.phase(at: now) == .upcoming }
            let changes = events.filter { [.cancelled, .postponed].contains($0.phase(at: now)) }
            let next = Array(upcoming.prefix(current.isEmpty ? 1 : 0))
            return [
                ("Earlier", passed),
                ("Now & next", current + next),
                ("Later", Array(upcoming.dropFirst(next.count))),
                ("Changed or cancelled", changes)
            ].filter { !$0.1.isEmpty }
        case .location:
            return Dictionary(grouping: events, by: \.venue.name)
                .map { ($0.key, $0.value) }
                .sorted { $0.0 < $1.0 }
        case .type:
            return Dictionary(grouping: events, by: \.type.title)
                .map { ($0.key, $0.value) }
                .sorted { $0.0 < $1.0 }
        }
    }
}

struct AgendaEventRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let event: AgendaEvent
    let now: Date
    let isFavorite: Bool
    let showsTime: Bool
    let select: () -> Void
    let favorite: () -> Void

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    if showsTime { timeBlock }
                    Spacer(minLength: 8)
                    favoriteButton
                }
                Button(action: select) { eventContent }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("agenda.event.\(event.id)")
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
        } else {
            regularBody
        }
    }

    private var regularBody: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: select) {
                HStack(alignment: .top, spacing: 12) {
                    if showsTime { timeBlock }
                    eventContent
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("agenda.event.\(event.id)")
            favoriteButton
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }

    private var timeBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(event.schedule.startDate.map(AgendaTime.time) ?? "—")
                .font(.headline.monospacedDigit())
            Label(event.phaseTitle(at: now), systemImage: event.phase(at: now).icon)
                .font(.caption2)
                .foregroundStyle(event.phase(at: now) == .passed ? .secondary : .primary)
                .lineLimit(2)
        }
        .frame(minWidth: 74, alignment: .leading)
    }

    private var eventContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text(event.title)
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                if event.isChanged { Image(systemName: "arrow.triangle.2.circlepath").accessibilityLabel("Changed") }
            }
            Label(event.venue.name, systemImage: "mappin.and.ellipse")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
            Text(event.verification.status.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(event.verification.status == .verified ? .green : .orange)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var favoriteButton: some View {
        Button(action: favorite) {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .foregroundStyle(isFavorite ? .orange : .secondary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "Remove favorite" : "Favorite")
        .accessibilityIdentifier("agenda.favorite.\(event.id)")
    }
}

private struct AgendaCalendar: View {
    let events: [AgendaEvent]
    let now: Date
    let favorites: Set<String>
    @Binding var anchor: String?
    let select: (AgendaEvent) -> Void
    let favorite: (AgendaEvent) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(events) { event in
                    HStack(alignment: .top, spacing: 10) {
                        Text(event.schedule.startDate.map(AgendaTime.time) ?? "—")
                            .font(.headline.monospacedDigit())
                            .frame(width: 52, alignment: .trailing)
                        Rectangle()
                            .fill(event.phase(at: now) == .passed ? Color.secondary.opacity(0.35) : Color.accentColor)
                            .frame(width: 2)
                        AgendaEventRow(
                            event: event,
                            now: now,
                            isFavorite: favorites.contains(event.id),
                            showsTime: false,
                            select: { select(event) },
                            favorite: { favorite(event) }
                        )
                    }
                    .padding(.horizontal)
                    .id(event.id)
                    Divider().padding(.leading, 76)
                }
            }
            .scrollTargetLayout()
            .task(id: events.map(\.id)) {
                let ids = Set(events.map(\.id))
                guard let target = anchor, ids.contains(target) else { return }
                anchor = nil
                await Task.yield()
                guard !Task.isCancelled else { return }
                anchor = target
            }
            .padding(.bottom, 20)
        }
        .accessibilityIdentifier("agenda.calendar")
        .scrollPosition(id: $anchor, anchor: .center)
        .overlay {
            if events.isEmpty {
                ContentUnavailableView(
                    "No matches",
                    systemImage: "calendar.badge.minus",
                    description: Text("Clear search or filters, or choose another festival day.")
                )
            }
        }
    }
}

private struct AgendaMap: View {
    let events: [AgendaEvent]
    let festivalCatalog: FestivalCatalog
    @Bindable var festivalState: FestivalAppState
    let now: Date
    let showsUserLocation: Bool
    let emptyMessage: String
    let clearFilters: () -> Void
    let focusedEventID: String?
    @Binding var selectedEventID: String?

    var body: some View {
        Map(position: $festivalState.mapPosition, interactionModes: [.pan, .zoom]) {
            if showsUserLocation { UserAnnotation() }
            ForEach(events) { event in
                Annotation(event.title, coordinate: Self.coordinate(for: event, in: festivalCatalog)) {
                    AgendaMapPin(
                        event: event,
                        phase: event.phase(at: now),
                        highlighted: focusedEventID == event.id,
                        action: { selectedEventID = event.id }
                    )
                }
                .annotationTitles(.hidden)
            }
        }
        .accessibilityIdentifier("agenda.map")
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls { MapScaleView(); MapCompass() }
        .onMapCameraChange(frequency: .onEnd) { festivalState.saveCamera($0.camera) }
        .overlay {
            if events.isEmpty {
                VStack(spacing: 8) {
                    Label("No agenda results", systemImage: "calendar.badge.minus")
                        .font(.headline)
                    Text(emptyMessage)
                        .font(.caption)
                        .multilineTextAlignment(.center)
                    Button("Clear search and filters", action: clearFilters)
                        .buttonStyle(.bordered)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .padding(14)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding()
                .accessibilityIdentifier("agenda.noMatches.map")
            }
        }
    }

    static func coordinate(for event: AgendaEvent, in catalog: FestivalCatalog) -> CLLocationCoordinate2D {
        if let placeID = event.venue.placeId,
           let place = catalog.places.first(where: { $0.id == placeID }) {
            return place.labelCoordinate.coordinate
        }
        return CLLocationCoordinate2D(
            latitude: event.venue.coordinate.latitude,
            longitude: event.venue.coordinate.longitude
        )
    }
}


private struct AgendaMapPin: View {
    let event: AgendaEvent
    let phase: AgendaPhase
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        ZStack {
            if #available(iOS 26, *) {
                button.glassEffect(.regular.tint(tint).interactive(), in: .circle)
            } else {
                button.background(.regularMaterial, in: Circle())
            }
            if highlighted {
                Text([event.schedule.startDate.map(AgendaTime.time), event.title].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption2.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(width: 180)
                    .background(.regularMaterial, in: Capsule())
                    .offset(y: 43)
                    .allowsHitTesting(false)
            }
        }
    }

    private var button: some View {
        Button(action: action) {
            Image(systemName: phase.icon)
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(highlighted ? Color.accentColor : .clear, lineWidth: 3))
        }
        .accessibilityLabel("\(event.title), \(event.schedule.startDate.map(AgendaTime.time) ?? ""), \(event.venue.name), \(event.verification.status.title)")
        .accessibilityIdentifier("agenda.map.event.\(event.id)")
    }

    private var tint: Color {
        if phase == .cancelled || phase == .postponed { return .red }
        if event.verification.status != .verified { return .orange }
        return .purple
    }
}

private struct AgendaFilters: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Bindable var state: AgendaState
    @Bindable var location: LocationController
    let now: Date

    var body: some View {
        NavigationStack {
            Form {
                Section("Scope") {
                    Picker("Scope", selection: $state.scope) {
                        ForEach(AgendaScope.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if state.scope == .nearby && location.currentLocation(at: now) == nil {
                        Text(location.errorMessage ?? "Nearby needs a fresh location from the last 30 seconds. All other agenda features remain available.")
                        Button("Use current location") { location.locate() }
                        if location.authorizationStatus == .denied || location.errorMessage != nil,
                           let settings = URL(string: UIApplication.openSettingsURLString) {
                            Button("Open Settings") { openURL(settings) }
                        }
                    }
                }
                Section("Types") {
                    ForEach(AgendaEventType.allCases) { type in
                        Toggle(
                            type.title,
                            isOn: Binding(
                                get: { state.selectedTypes.contains(type) },
                                set: { _ in state.toggleType(type) }
                            )
                        )
                    }
                }
                Section("Group results") {
                    Picker("Group by", selection: $state.grouping) {
                        ForEach(AgendaGrouping.allCases) { Text($0.title).tag($0) }
                    }
                }
                if state.activeFilterCount > 0 || !state.searchText.isEmpty {
                    Button("Clear search and filters", role: .destructive) { state.clearFilters() }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct AgendaEventDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let event: AgendaEvent
    let catalog: AgendaCatalog
    let coverage: AgendaCoverage
    let now: Date
    let isFavorite: Bool
    let favorite: () -> Void
    let showOnMap: (() -> Void)?
    let searchTag: (String) -> Void
    #if AGENDA_NOTIFICATIONS
    var reminderStatus: String? = nil
    var reminderAction: (() -> Void)? = nil
    #endif

    private var sources: [AgendaSource] {
        let byID = catalog.sourceByID
        return event.sourceIds.compactMap { byID[$0] }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let start = event.schedule.startDate {
                        LabeledContent("Starts", value: AgendaFormat.fullDate(start))
                    }
                    if let end = event.schedule.endDate {
                        LabeledContent(event.schedule.endStatus == .estimated ? "Estimated end" : "Ends", value: AgendaFormat.fullDate(end))
                    } else {
                        LabeledContent("End", value: "Not published")
                    }
                    LabeledContent("Place", value: event.venue.name)
                    LabeledContent("Status", value: event.status.rawValue.capitalized)
                    LabeledContent("Revision", value: "\(event.revision)")
                }
                Section("What") {
                    Text(event.summaryOriginal)
                    if !event.performers.isEmpty { Text(event.performers.joined(separator: " · ")).foregroundStyle(.secondary) }
                    if !event.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(event.tags, id: \.self) { tag in
                                    Button(tag) { searchTag(tag) }
                                        .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
                Section("Verification") {
                    Label(event.verification.status.title, systemImage: event.verification.status == .verified ? "checkmark.seal" : "exclamationmark.triangle")
                    Text(event.verification.note)
                    LabeledContent("Last verified", value: AgendaFormat.relativeVerification(event.verification.lastVerifiedAt, now: now))
                    if coverage.status == "partial" {
                        Text("Coverage is partial. A provisional event has a source-backed slot but is not verified.")
                            .foregroundStyle(.secondary)
                    }
                }
                if event.isChanged || event.statusNote != nil {
                    Section("Change") {
                        Text(event.statusNote ?? "This event differs from an earlier published revision.")
                    }
                }
                #if AGENDA_NOTIFICATIONS
                if isFavorite, let reminderStatus {
                    Section {
                        LabeledContent("30-minute reminder", value: reminderStatus)
                        if reminderStatus == "Denied",
                           let settings = URL(string: UIApplication.openSettingsURLString) {
                            Button("Open Settings") { openURL(settings) }
                        } else if reminderStatus != "Too late for a 30-minute reminder.",
                                  !reminderStatus.hasPrefix("Unavailable"),
                                  let reminderAction {
                            Button(reminderStatus == "On" ? "Turn off favorite reminders" : "Enable favorite reminders", action: reminderAction)
                        }
                    } header: {
                        Text("Reminder")
                    } footer: {
                        Text("Reminds you 30 minutes before each favorite starts, on this iPhone.")
                    }
                }
                #endif
                Section("Sources") {
                    ForEach(sources) { source in
                        Link(destination: source.url) {
                            VStack(alignment: .leading) {
                                Label(source.publisher, systemImage: "arrow.up.right.square")
                                Text(source.locator).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let showOnMap {
                    Section {
                        Button("Show in agenda map", systemImage: "map") {
                            dismiss()
                            showOnMap()
                        }
                    }
                }
            }
            .navigationTitle(event.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: favorite) { Image(systemName: isFavorite ? "star.fill" : "star") }
                        .accessibilityLabel(isFavorite ? "Remove favorite" : "Favorite")
                        .accessibilityIdentifier("agenda.detail.favorite")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct AgendaStatus: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AgendaStore

    var body: some View {
        NavigationStack {
            List {
                Section("Coverage") {
                    LabeledContent("Status", value: store.catalog.coverage.status.capitalized)
                    Text(store.catalog.coverage.note)
                    Text("Provisional events are not verified. Check their direct sources for important plans.")
                }
                Section("Data updates") {
                    LabeledContent("Bundled version", value: "\(store.bundledVersion)")
                    LabeledContent("Current version", value: "\(store.dataVersion) · \(store.source.rawValue)")
                    HStack(spacing: 10) {
                        if store.isChecking {
                            ProgressView()
                        } else {
                            Image(systemName: statusIcon).foregroundStyle(.secondary)
                        }
                        Text(store.status.message)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
                        .accessibilityIdentifier("agenda.updateStatus")
                    #if AGENDA_REMOTE_UPDATES
                    Button("Check for Updates") { Task { await store.checkForUpdates(force: true) } }
                        .disabled(store.isChecking)
                        .accessibilityIdentifier("agenda.checkUpdates")
                    Link("Public agenda manifest", destination: AgendaClient.productionManifestURL)
                    #else
                    Text("Remote agenda updates are disabled in this build.")
                    #endif
                }
                Section("Rights") {
                    Text("Facts, names, project-written short summaries, links, timestamps, and hashes only. No copied programme text, social captions, artwork, logos, or remote images.")
                    Link("© OpenStreetMap contributors · ODbL", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                }
                #if AGENDA_REMOTE_UPDATES
                Section("Privacy") {
                    Text("While the app is open, this build may fetch static public JSON from data.denyamsk.ru through Cloudflare R2. The request has no account or app-specific identifier. Cloudflare and the hosting account receive ordinary connection/operation data and expose aggregate request metrics retained up to 31 days for app functionality and operations. Downloaded agenda data stays on your device.")
                }
                #endif
            }
            .navigationTitle("Agenda data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private var statusIcon: String {
        switch store.status {
        case .idle: "circle.dashed"
        case .checking, .installing: "arrow.triangle.2.circlepath"
        case .upToDate: "checkmark.circle"
        case .failed: "exclamationmark.circle"
        }
    }
}
#endif
