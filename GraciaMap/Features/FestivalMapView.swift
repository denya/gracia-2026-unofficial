import MapKit
import SwiftUI
import UIKit

@MainActor
struct FestivalMapView: View {
    @State private var state: FestivalAppState
    @State private var location = LocationController()
    private let catalogResult: Result<FestivalCatalog, Error>

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        _state = State(initialValue: FestivalAppState(reset: arguments.contains("-reset-state")))
        catalogResult = Result { try FestivalCatalog.load() }
    }

    var body: some View {
        switch catalogResult {
        case .success(let catalog):
            FestivalMapContent(catalog: catalog, state: state, location: location)
        case .failure(let error):
            ContentUnavailableView(
                "Map unavailable",
                systemImage: "map.fill",
                description: Text(error.localizedDescription)
            )
            .accessibilityIdentifier("catalog.error")
        }
    }
}

@MainActor
private struct FestivalMapContent: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let catalog: FestivalCatalog
    @Bindable var state: FestivalAppState
    @Bindable var location: LocationController
    @State private var visiblePlaceIDs: Set<String> = []
    @State private var showsLegal = false

    private var visiblePlaces: [FestivalPlace] {
        state.filteredPlaces(catalog.places)
    }

    private var selectedPlace: FestivalPlace? {
        catalog.places.first { $0.id == state.selectedPlaceID }
    }

    private var selectedPlaceBinding: Binding<FestivalPlace?> {
        Binding(
            get: { selectedPlace },
            set: { state.selectedPlaceID = $0?.id }
        )
    }

    private var visibleOnScreen: [FestivalPlace] {
        return visiblePlaces
            .filter { visiblePlaceIDs.contains($0.id) }
            .sorted { $0.number < $1.number }
    }

    var body: some View {
        Map(position: $state.mapPosition, interactionModes: [.pan, .zoom]) {
            UserAnnotation()
            ForEach(visiblePlaces) { place in
                MapPolyline(coordinates: place.path.map(\.coordinate))
                    .stroke(
                        lineColor(for: place),
                        style: StrokeStyle(
                            lineWidth: state.selectedPlaceID == place.id ? 9 : 6,
                            lineCap: .round,
                            lineJoin: .round,
                            dash: state.visitedIDs.contains(place.id) ? [8, 6] : []
                        )
                    )

                if let area = place.area {
                    MapPolyline(coordinates: area.map(\.coordinate))
                        .stroke(lineColor(for: place), lineWidth: 4)
                }

                if state.showLabels {
                    Annotation("\(place.number). \(place.shortName)", coordinate: place.labelCoordinate.coordinate, anchor: .center) {
                        MapNumberMarker(
                            place: place,
                            color: lineColor(for: place),
                            usesDarkText: state.favoriteIDs.contains(place.id)
                        )
                        .accessibilityHidden(true)
                    }
                    .annotationTitles(.hidden)
                }

                Annotation(place.name, coordinate: place.entrance.coordinate, anchor: .center) {
                    Button {
                        state.selectedPlaceID = place.id
                    } label: {
                        EntranceMarker(
                            place: place,
                            isFavorite: state.favoriteIDs.contains(place.id),
                            isVisited: state.visitedIDs.contains(place.id),
                            isSelected: state.selectedPlaceID == place.id
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel(for: place))
                    .accessibilityHint("Opens the decorated street details")
                    .accessibilityIdentifier("entrance.\(place.id)")
                }
            }
        }
        .id(state.showLabels)
        .mapStyle(.standard(elevation: .realistic))
        .mapControls {
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            var labelRegion = context.region
            labelRegion.span.latitudeDelta *= 1.35
            labelRegion.span.longitudeDelta *= 1.35
            let newVisiblePlaceIDs = Set(visiblePlaces
                .filter { labelRegion.contains($0.labelCoordinate.coordinate) }
                .map(\.id))
            if newVisiblePlaceIDs != visiblePlaceIDs {
                visiblePlaceIDs = newVisiblePlaceIDs
            }
            state.saveCamera(context.camera)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            SearchBar(
                state: state,
                location: location,
                resultCount: visiblePlaces.count,
                showLegal: { showsLegal = true }
            )
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 10)
                .background(.ultraThinMaterial)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if state.filter != .all || !state.searchText.isEmpty {
                SearchResults(places: visiblePlaces, state: state)
                    .frame(maxHeight: dynamicTypeSize.isAccessibilitySize ? 420 : 260)
                    .background(.regularMaterial)
            }
        }
        .overlay(alignment: .bottom) {
            if state.filter == .all && state.searchText.isEmpty {
                MapFooter(
                    state: state,
                    total: catalog.places.count,
                    visiblePlaces: visibleOnScreen
                ) { place in
                    state.selectedPlaceID = place.id
                    state.mapPosition = .camera(MapCamera(
                        centerCoordinate: place.labelCoordinate.coordinate,
                        distance: 520,
                        heading: 0,
                        pitch: 0
                    ))
                }
                .background(.regularMaterial)
            }
        }
        .sheet(item: selectedPlaceBinding) { place in
            StreetDetail(place: place, sourceURL: catalog.sourceURL, state: state)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsLegal) {
            LegalNotice()
        }
        .alert(
            "Location unavailable",
            isPresented: Binding(
                get: { location.errorMessage != nil },
                set: { if !$0 { location.errorMessage = nil } }
            )
        ) {
            if location.authorizationStatus == .denied,
               let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settingsURL) }
            }
            Button("Keep browsing", role: .cancel) { location.errorMessage = nil }
        } message: {
            Text(location.errorMessage ?? "Your location could not be determined.")
        }
        .onChange(of: location.latestLocation?.timestamp) {
            guard let coordinate = location.latestLocation?.coordinate else { return }
            state.mapPosition = .camera(MapCamera(
                centerCoordinate: coordinate,
                distance: 650,
                heading: 0,
                pitch: 0
            ))
        }
        .task {
            state.reconcile(validIDs: Set(catalog.places.map(\.id)))
        }
    }

    private func lineColor(for place: FestivalPlace) -> Color {
        if state.selectedPlaceID == place.id { return .blue }
        if state.favoriteIDs.contains(place.id) { return .orange }
        if state.visitedIDs.contains(place.id) { return .gray }
        return .purple
    }

    private func accessibilityLabel(for place: FestivalPlace) -> String {
        [
            place.hasOfficialEntrance ? "Entrance to \(place.name)" : "\(place.name), no official entrance shown",
            place.theme,
            state.favoriteIDs.contains(place.id) ? "Favorite" : nil,
            state.visitedIDs.contains(place.id) ? "Visited" : nil
        ].compactMap { $0 }.joined(separator: ", ")
    }
}

private struct SearchBar: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var state: FestivalAppState
    let location: LocationController
    let resultCount: Int
    let showLegal: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Street or theme", text: $state.searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("festival.search")
                if !state.searchText.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") {
                        state.searchText = ""
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
                }
                Divider().frame(height: 24)
                Menu {
                    Picker("Filter", selection: $state.filter) {
                        ForEach(FestivalFilter.allCases) { filter in
                            Label(filter.title, systemImage: filter.icon).tag(filter)
                        }
                    }
                    Divider()
                    Button("Unofficial, privacy & terms", systemImage: "info.circle", action: showLegal)
                } label: {
                    Image(systemName: state.filter == .all ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Filter: \(state.filter.title)")
                .accessibilityIdentifier("festival.filter")

                Button {
                    location.locate()
                } label: {
                    Image(systemName: "location.fill")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Locate me")
                .accessibilityIdentifier("festival.locate")
            }
            .padding(.leading, 12)
            .padding(.trailing, 2)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Label("\(resultCount)", systemImage: "party.popper.fill")
                            .font(.subheadline.weight(.semibold))
                            .accessibilityLabel("\(resultCount) streets")
                        Spacer()
                        if state.filter != .all || !state.searchText.isEmpty {
                            Button("Clear all") { state.clearFilters() }
                                .font(.subheadline.weight(.bold))
                                .accessibilityIdentifier("festival.clearFilters")
                        }
                    }
                    if state.filter != .all {
                        Text(state.filter.title)
                            .font(.subheadline.weight(.medium))
                    }
                }
                .padding(.horizontal, 6)
            } else {
                HStack {
                    Label("\(resultCount) streets", systemImage: "party.popper.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if state.filter != .all || !state.searchText.isEmpty {
                        Text(state.filter.title)
                            .font(.caption.weight(.medium))
                        Button("Clear all") { state.clearFilters() }
                            .font(.caption.weight(.bold))
                            .accessibilityIdentifier("festival.clearFilters")
                    } else {
                        Text("15–21 August")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6)
            }
        }
    }
}

private struct SearchResults: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let places: [FestivalPlace]
    let state: FestivalAppState

    private var groups: [(String, [FestivalPlace])] {
        Dictionary(grouping: places, by: \.groupingTitle)
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        if places.isEmpty {
            ContentUnavailableView.search(text: state.searchText)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("results.empty")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(groups, id: \.0) { group in
                        Text(group.0)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(group.1) { place in
                            Button {
                                state.selectedPlaceID = place.id
                                state.mapPosition = .camera(MapCamera(
                                    centerCoordinate: place.entrance.coordinate,
                                    distance: 520,
                                    heading: 0,
                                    pitch: 0
                                ))
                            } label: {
                                resultLabel(for: place)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("result.\(place.id)")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .accessibilityIdentifier("festival.results")
        }
    }

    @ViewBuilder
    private func resultLabel(for place: FestivalPlace) -> some View {
        let icon = state.visitedIDs.contains(place.id)
            ? "checkmark.circle.fill"
            : place.hasOfficialEntrance ? "arrow.up.circle.fill" : "mappin.circle.fill"
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon)
                        .rotationEffect(.degrees(
                            state.visitedIDs.contains(place.id) || !place.hasOfficialEntrance
                                ? 0 : place.entranceBearing
                        ))
                        .foregroundStyle(state.favoriteIDs.contains(place.id) ? .orange : .purple)
                    Text(place.name).font(.headline)
                    Spacer(minLength: 4)
                    if state.favoriteIDs.contains(place.id) {
                        Image(systemName: "star.fill").foregroundStyle(.orange)
                    }
                }
                Text(place.theme).font(.body).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
        } else {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .rotationEffect(.degrees(
                        state.visitedIDs.contains(place.id) || !place.hasOfficialEntrance
                            ? 0 : place.entranceBearing
                    ))
                    .foregroundStyle(state.favoriteIDs.contains(place.id) ? .orange : .purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).font(.subheadline.weight(.semibold))
                    Text(place.theme).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if state.favoriteIDs.contains(place.id) {
                    Image(systemName: "star.fill").foregroundStyle(.orange)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct MapFooter: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var state: FestivalAppState
    let total: Int
    let visiblePlaces: [FestivalPlace]
    let select: (FestivalPlace) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Label("\(total)", systemImage: "map.fill")
                Label("\(state.favoriteIDs.count)", systemImage: "star.fill").foregroundStyle(.orange)
                Label("\(state.visitedIDs.count)", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if !state.showLabels {
                    Label("Entrance", systemImage: "arrow.up.circle.fill")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    state.showLabels.toggle()
                } label: {
                    Label(state.showLabels ? "Labels on" : "Labels", systemImage: state.showLabels ? "number.square.fill" : "number.square")
                        .font(.caption.bold())
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .background(.thinMaterial, in: Capsule())
                }
                .accessibilityLabel(state.showLabels ? "Hide street labels" : "Show street labels")
                .accessibilityIdentifier("festival.labels")
            }
            .font(.caption.weight(.semibold))
            .padding(.leading, 16)
            .padding(.trailing, 6)

            if state.showLabels {
                Divider()
                if visiblePlaces.isEmpty {
                    Text("Move the map to see numbered streets")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(visiblePlaces) { place in
                                Button {
                                    select(place)
                                } label: {
                                    ViewportLegendChip(
                                        place: place,
                                        isFavorite: state.favoriteIDs.contains(place.id),
                                        isVisited: state.visitedIDs.contains(place.id)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("legend.\(place.id)")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                    .accessibilityIdentifier("festival.visibleLegend")
                }
            }
        }
        .frame(
            height: state.showLabels
                ? (dynamicTypeSize.isAccessibilitySize ? 190 : 116)
                : 56,
            alignment: .top
        )
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

private struct ViewportLegendChip: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let place: FestivalPlace
    let isFavorite: Bool
    let isVisited: Bool

    private var color: Color {
        if isFavorite { return .orange }
        if isVisited { return .gray }
        return .purple
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("\(place.number)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(isFavorite ? .black : .white)
                .frame(width: 28, height: 28)
                .background(color, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(place.shortName)
                    .font(.caption.bold())
                Text(place.theme)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: dynamicTypeSize.isAccessibilitySize ? 280 : 190, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct MapNumberMarker: View {
    let place: FestivalPlace
    let color: Color
    let usesDarkText: Bool

    var body: some View {
        Text("\(place.number)")
            .font(.caption2.bold().monospacedDigit())
            .foregroundStyle(usesDarkText ? .black : .white)
            .frame(width: 30, height: 30)
            .background(color, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .frame(width: 44, height: 44)
    }
}

private struct EntranceMarker: View {
    let place: FestivalPlace
    let isFavorite: Bool
    let isVisited: Bool
    let isSelected: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: place.hasOfficialEntrance ? "arrow.up" : "mappin")
                .font(.system(size: isSelected ? 19 : 16, weight: .black))
                .rotationEffect(.degrees(place.hasOfficialEntrance ? place.entranceBearing : 0))
                .frame(width: isSelected ? 48 : 42, height: isSelected ? 48 : 42)
                .foregroundStyle(isFavorite ? .black : .white)
                .background(isFavorite ? Color.orange : isVisited ? Color(uiColor: .systemGray) : Color.purple, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)

            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(.orange)
                    .frame(width: 18, height: 18)
                    .background(.white, in: Circle())
                    .offset(x: 3, y: -3)
            }

            if isVisited {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(.green)
                    .frame(width: 18, height: 18)
                    .background(.white, in: Circle())
                    .offset(x: 3, y: isFavorite ? 17 : -3)
            }
        }
        .frame(minWidth: 44, minHeight: 44)
    }
}

private struct StreetDetail: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let place: FestivalPlace
    let sourceURL: URL
    @Bindable var state: FestivalAppState

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(place.theme).font(.title2.bold())
                        if let group = place.group {
                            Label(group, systemImage: "circle.hexagongrid.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.purple)
                        }
                        Text(place.description ?? "Description not available.").font(.body)
                    }

                    if let visitorNote = place.visitorNote {
                        Label(visitorNote, systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.subheadline)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.purple.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                    }

                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Entrance").font(.headline)
                            Text(place.entranceNote).font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: place.hasOfficialEntrance ? "arrow.up.circle.fill" : "mappin.circle.fill")
                            .font(.title)
                            .rotationEffect(.degrees(place.hasOfficialEntrance ? place.entranceBearing : 0))
                            .foregroundStyle(.purple)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.purple.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))

                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(spacing: 12) { stateButtons }
                        } else {
                            HStack(spacing: 12) { stateButtons }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Link(destination: sourceURL) {
                            Label("Festival coverage: betevé", systemImage: "arrow.up.right.square")
                        }
                        if let officialURL = place.officialURL {
                            Link(destination: officialURL) {
                                Label("Official commission page", systemImage: "building.columns")
                            }
                        }
                        if let communityURL = place.communityURL {
                            Link(destination: communityURL) {
                                Label("Community photos on Reddit", systemImage: "person.2")
                            }
                        }
                    }
                    .font(.footnote)
                }
                .padding(16)
            }
            .navigationTitle(place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private var stateButtons: some View {
        StateButton(
            title: state.favoriteIDs.contains(place.id) ? "Favorite" : "Add favorite",
            icon: state.favoriteIDs.contains(place.id) ? "star.fill" : "star",
            color: .orange,
            active: state.favoriteIDs.contains(place.id)
        ) { state.toggleFavorite(place.id) }
        .accessibilityIdentifier("detail.favorite")

        StateButton(
            title: state.visitedIDs.contains(place.id) ? "Visited" : "Mark visited",
            icon: state.visitedIDs.contains(place.id) ? "checkmark.circle.fill" : "circle",
            color: .green,
            active: state.visitedIDs.contains(place.id)
        ) { state.toggleVisited(place.id) }
        .accessibilityIdentifier("detail.visited")
    }
}

private struct LegalNotice: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Unofficial") {
                    Text("Independent visitor guide. Not affiliated with the Fundació Festa Major de Gràcia, betevé, Barcelona City Council, or Apple.")
                    Text("Information, routes, and entrances may change. Verify important details with the linked sources.")
                }
                Section("Privacy") {
                    Text("No accounts, analytics, ads, tracking, or developer server. Location is used on your device only after you request it. Favorites, visits, and map state stay on your device.")
                }
                Section("Rights & terms") {
                    Text("The code is open source under MIT. Third-party names, marks, maps, and linked pages remain their owners' property. This app contains factual summaries and links, not official photos or copied long-form descriptions. Provided without warranty.")
                }
                Section("Open source") {
                    Link("GitHub repository", destination: URL(string: "https://github.com/denya/gracia-2026-unofficial")!)
                    Link("Full short terms", destination: URL(string: "https://github.com/denya/gracia-2026-unofficial/blob/main/PRIVACY_AND_TERMS.md")!)
                }
            }
            .navigationTitle("Gràcia Unofficial")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct StateButton: View {
    let title: String
    let icon: String
    let color: Color
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(active ? .black : .primary)
                .background(active ? color : color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityValue(active ? "On" : "Off")
    }
}
