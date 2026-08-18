import MapKit
import SwiftUI
import UIKit

private enum Festa {
    static let magenta = Color(red: 0.92, green: 0.12, blue: 0.45)
    static let gold = Color(red: 1.00, green: 0.71, blue: 0.06)
    static let mint = Color(red: 0.13, green: 0.76, blue: 0.51)
    static let faded = Color(red: 0.56, green: 0.55, blue: 0.60)
    static let ink = Color(red: 0.09, green: 0.07, blue: 0.12)
    static let inkFill = ink.opacity(0.84)
    static let hairline = Color.white.opacity(0.18)
}

private enum LabelTier: Equatable {
    case far
    case mid
    case near

    init(distance: Double) {
        if distance < 1_100 { self = .near }
        else if distance < 3_800 { self = .mid }
        else { self = .far }
    }
}

@MainActor
struct FestivalMapView: View {
    let state: FestivalAppState
    let location: LocationController
    let datasetResult: Result<DatasetStore, Error>

    init() {
        let arguments = ProcessInfo.processInfo.arguments
        state = FestivalAppState(reset: arguments.contains("-reset-state"))
        location = LocationController()
        datasetResult = Result { try DatasetStore() }
    }

    init(
        state: FestivalAppState,
        location: LocationController,
        datasetResult: Result<DatasetStore, Error>
    ) {
        self.state = state
        self.location = location
        self.datasetResult = datasetResult
    }

    var body: some View {
        switch datasetResult {
        case .success(let dataset):
            FestivalMapContent(dataset: dataset, state: state, location: location)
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
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var dataset: DatasetStore
    @Bindable var state: FestivalAppState
    @Bindable var location: LocationController
    @State private var tier = LabelTier(distance: 1_600)
    @State private var showsLegal = false

    private var catalog: FestivalCatalog { dataset.catalog }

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

    private var isBrowsing: Bool {
        state.filter == .all && state.searchText.isEmpty
    }

    var body: some View {
        Map(position: $state.mapPosition, interactionModes: [.pan, .zoom]) {
            UserAnnotation()
            ForEach(visiblePlaces) { place in
                let color = stateColor(for: place)
                let isSelected = state.selectedPlaceID == place.id

                if isSelected {
                    MapPolyline(coordinates: place.path.map(\.coordinate))
                        .stroke(.white, style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                }
                MapPolyline(coordinates: place.path.map(\.coordinate))
                    .stroke(
                        color,
                        style: StrokeStyle(
                            lineWidth: isSelected ? 7 : 5,
                            lineCap: .round,
                            lineJoin: .round,
                            dash: state.visitedIDs.contains(place.id) ? [7, 7] : []
                        )
                    )

                if let area = place.area {
                    MapPolyline(coordinates: area.map(\.coordinate))
                        .stroke(color.opacity(0.8), lineWidth: 3)
                }

                Annotation(place.name, coordinate: place.labelCoordinate.coordinate, anchor: .center) {
                    StreetGlyph(
                        place: place,
                        color: color,
                        tier: tier,
                        visible: state.showLabels,
                        isFavorite: state.favoriteIDs.contains(place.id),
                        isVisited: state.visitedIDs.contains(place.id),
                        isSelected: isSelected
                    ) {
                        state.selectedPlaceID = place.id
                    }
                    .accessibilityLabel(accessibilityLabel(for: place))
                    .accessibilityHint("Opens the decorated street details")
                    .accessibilityIdentifier("label.\(place.id)")
                }
                .annotationTitles(.hidden)

                Annotation(place.name, coordinate: place.entrance.coordinate, anchor: .center) {
                    EntranceMarker(
                        place: place,
                        color: color,
                        visible: tier == .near && place.hasOfficialEntrance,
                        isFavorite: state.favoriteIDs.contains(place.id),
                        isVisited: state.visitedIDs.contains(place.id),
                        isSelected: isSelected
                    ) {
                        state.selectedPlaceID = place.id
                    }
                    .accessibilityLabel(accessibilityLabel(for: place))
                    .accessibilityHint("Opens the decorated street details")
                    .accessibilityIdentifier("entrance.\(place.id)")
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls {
            MapScaleView()
        }
        .onMapCameraChange(frequency: .continuous) { context in
            let newTier = LabelTier(distance: context.camera.distance)
            if newTier != tier { tier = newTier }
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            state.saveCamera(context.camera)
        }
        .overlay(alignment: .top) {
            TopBar(state: state, showLegal: { showsLegal = true })
                .padding(.horizontal, 14)
                .padding(.top, 6)
        }
        .overlay(alignment: .bottomTrailing) {
            if isBrowsing {
                VStack(spacing: 12) {
                    InkIconButton(
                        systemImage: "location.fill",
                        label: "Locate me",
                        identifier: "festival.locate"
                    ) { location.locate() }

                    InkIconButton(
                        systemImage: state.showLabels ? "tag.fill" : "tag.slash",
                        label: state.showLabels ? "Hide street labels" : "Show street labels",
                        identifier: "festival.labels",
                        isDimmed: !state.showLabels
                    ) { state.showLabels.toggle() }
                }
                .padding(.trailing, 14)
                .padding(.bottom, 32)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if isBrowsing {
                StatsBadge(
                    total: catalog.places.count,
                    favorites: state.favoriteIDs.count,
                    visited: state.visitedIDs.count
                )
                .padding(.leading, 14)
                .padding(.bottom, 32)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isBrowsing {
                ResultsPanel(places: visiblePlaces, state: state)
                    .frame(maxHeight: dynamicTypeSize.isAccessibilitySize ? 430 : 300)
                    .background(.regularMaterial)
            }
        }
        .sheet(item: selectedPlaceBinding) { place in
            StreetDetail(place: place, sourceURL: catalog.sourceURL, state: state)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsLegal) {
            LegalNotice(dataset: dataset)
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
        .task(id: catalog.dataVersion) {
            state.reconcile(validIDs: Set(catalog.places.map(\.id)))
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                await dataset.checkForUpdates()
            } else if scenePhase == .background {
                dataset.cancelCheck()
            }
        }
    }

    private func stateColor(for place: FestivalPlace) -> Color {
        if state.favoriteIDs.contains(place.id) { return Festa.gold }
        if state.visitedIDs.contains(place.id) { return Festa.faded }
        return Festa.magenta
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

private struct TopBar: View {
    @Bindable var state: FestivalAppState
    let showLegal: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                TextField(
                    "",
                    text: $state.searchText,
                    prompt: Text("Street or theme").foregroundStyle(.white.opacity(0.55))
                )
                    .foregroundStyle(.white)
                    .tint(Festa.gold)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("festival.search")
                if !state.searchText.isEmpty {
                    Button("Clear search", systemImage: "xmark.circle.fill") {
                        state.searchText = ""
                    }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Festa.inkFill, in: Capsule())
            .overlay(Capsule().strokeBorder(Festa.hairline))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)

            Menu {
                Picker("Filter", selection: $state.filter) {
                    ForEach(FestivalFilter.allCases) { filter in
                        Label(filter.title, systemImage: filter.icon).tag(filter)
                    }
                }
                Divider()
                Button("Unofficial, privacy & terms", systemImage: "info.circle", action: showLegal)
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(state.filter == .all ? Festa.inkFill : Festa.magenta, in: Circle())
                    .overlay(Circle().strokeBorder(Festa.hairline))
                    .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            }
            .accessibilityLabel("Filter: \(state.filter.title)")
            .accessibilityIdentifier("festival.filter")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

private struct InkIconButton: View {
    let systemImage: String
    let label: String
    let identifier: String
    var isDimmed = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isDimmed ? .white.opacity(0.55) : .white)
                .frame(width: 46, height: 46)
                .background(Festa.inkFill, in: Circle())
                .overlay(Circle().strokeBorder(Festa.hairline))
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

private struct StatsBadge: View {
    let total: Int
    let favorites: Int
    let visited: Int

    var body: some View {
        HStack(spacing: 10) {
            stat("map.fill", total, .white)
            if favorites > 0 { stat("star.fill", favorites, Festa.gold) }
            if visited > 0 { stat("checkmark.circle.fill", visited, Festa.mint) }
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .background(Festa.inkFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Festa.hairline))
        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(total) \(total == 1 ? "street" : "streets"), \(favorites) favorites, \(visited) visited")
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func stat(_ icon: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(color)
            Text("\(count)")
                .font(.system(.caption, design: .rounded, weight: .heavy))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }
}

private struct StreetGlyph: View {
    let place: FestivalPlace
    let color: Color
    let tier: LabelTier
    let visible: Bool
    let isFavorite: Bool
    let isVisited: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            content
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!visible)
        .accessibilityHidden(!visible)
        .opacity(visible ? 1 : 0)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    @ViewBuilder
    private var content: some View {
        switch tier {
        case .near:
            HStack(spacing: 6) {
                NumberDot(number: place.number, color: color, size: 21, invertText: isFavorite)
                Text(place.shortName)
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if isFavorite {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Festa.gold)
                }
                if isVisited {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(Festa.mint)
                }
            }
            .padding(.leading, 4)
            .padding(.trailing, 9)
            .padding(.vertical, 4)
            .background(Festa.inkFill, in: Capsule())
            .overlay(Capsule().strokeBorder(isSelected ? AnyShapeStyle(color) : AnyShapeStyle(Festa.hairline), lineWidth: isSelected ? 2 : 1))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
            .opacity(isVisited && !isSelected && !isFavorite ? 0.72 : 1)
            .scaleEffect(isSelected ? 1.1 : 1)

        case .mid, .far:
            NumberDot(
                number: place.number,
                color: color,
                size: tier == .mid ? 27 : 21,
                invertText: isFavorite
            )
            .overlay(Circle().strokeBorder(.white, lineWidth: tier == .mid ? 2 : 1.5))
            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .opacity(isVisited && !isSelected && !isFavorite ? 0.72 : 1)
            .scaleEffect(isSelected ? 1.2 : 1)
        }
    }
}

private struct NumberDot: View {
    let number: Int
    let color: Color
    let size: CGFloat
    var invertText = false

    var body: some View {
        Text("\(number)")
            .font(.system(size: size * 0.52, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(invertText ? Festa.ink : .white)
            .frame(width: size, height: size)
            .background(color, in: Circle())
    }
}

private struct EntranceMarker: View {
    let place: FestivalPlace
    let color: Color
    let visible: Bool
    let isFavorite: Bool
    let isVisited: Bool
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            ZStack(alignment: .topTrailing) {
                EntranceArrow()
                    .fill(isFavorite ? Festa.ink : .white)
                    .frame(width: isSelected ? 18 : 16, height: isSelected ? 24 : 21)
                    .rotationEffect(.degrees(place.entranceBearing))
                    .frame(width: isSelected ? 42 : 36, height: isSelected ? 42 : 36)
                    .background(color, in: Circle())
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 2)

                if isVisited {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .black))
                        .foregroundStyle(Festa.mint)
                        .frame(width: 16, height: 16)
                        .background(.white, in: Circle())
                        .offset(x: 2, y: -2)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!visible)
        .accessibilityHidden(!visible)
        .accessibilityValue("Official entrance, \(Int(place.entranceBearing.rounded())) degrees clockwise from north")
        .opacity(visible ? 1 : 0)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

private struct EntranceArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.38))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.64, y: rect.minY + rect.height * 0.38))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.64, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.38))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.38))
        path.closeSubpath()
        return path
    }
}

private struct ResultsPanel: View {
    let places: [FestivalPlace]
    @Bindable var state: FestivalAppState

    private var groups: [(String, [FestivalPlace])] {
        Dictionary(grouping: places, by: \.groupingTitle)
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("\(places.count) \(places.count == 1 ? "street" : "streets")")
                    .font(.system(.subheadline, design: .rounded, weight: .heavy))
                if state.filter != .all {
                    Text(state.filter.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Festa.magenta)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Festa.magenta.opacity(0.13), in: Capsule())
                }
                Spacer()
                Button("Clear all") { state.clearFilters() }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Festa.magenta)
                    .accessibilityIdentifier("festival.clearFilters")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            if places.isEmpty {
                ContentUnavailableView.search(text: state.searchText)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("results.empty")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(groups, id: \.0) { group in
                            Text(group.0.uppercased())
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.secondary)
                                .padding(.top, 10)
                                .padding(.bottom, 2)
                            ForEach(group.1) { place in
                                ResultRow(place: place, state: state)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }
                .accessibilityIdentifier("festival.results")
            }
        }
    }
}

private struct ResultRow: View {
    let place: FestivalPlace
    let state: FestivalAppState

    private var color: Color {
        if state.favoriteIDs.contains(place.id) { return Festa.gold }
        if state.visitedIDs.contains(place.id) { return Festa.faded }
        return Festa.magenta
    }

    var body: some View {
        Button {
            state.selectedPlaceID = place.id
            state.mapPosition = .camera(MapCamera(
                centerCoordinate: place.entrance.coordinate,
                distance: 520,
                heading: 0,
                pitch: 0
            ))
        } label: {
            HStack(spacing: 12) {
                NumberDot(
                    number: place.number,
                    color: color,
                    size: 26,
                    invertText: state.favoriteIDs.contains(place.id)
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name)
                        .font(.subheadline.weight(.semibold))
                    Text(place.theme)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if state.favoriteIDs.contains(place.id) {
                    Image(systemName: "star.fill")
                        .font(.caption)
                        .foregroundStyle(Festa.gold)
                }
                if state.visitedIDs.contains(place.id) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Festa.mint)
                }
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("result.\(place.id)")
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
                    ForEach(place.licensedPhotos) { photo in
                        LicensedPhotoCard(photo: photo)
                    }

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
            .accessibilityIdentifier("streetDetail.scroll")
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

private struct LicensedPhotoCard: View {
    let photo: LicensedPhoto

    private var image: UIImage? {
        guard let url = Bundle.main.url(forResource: photo.fileName, withExtension: nil) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    ContentUnavailableView("Photo unavailable", systemImage: "photo")
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 180)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(photo.caption)
                .font(.subheadline)

            HStack(spacing: 4) {
                Text("Photo by")
                Link(photo.author, destination: photo.sourceURL)
                    .accessibilityIdentifier("photo.author.\(photo.fileName)")
                Text("·")
                Link(photo.licenseName, destination: photo.licenseURL)
                    .accessibilityIdentifier("photo.license.\(photo.fileName)")
                Text("· \(photo.modification)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(photo.caption) Photo by \(photo.author), \(photo.licenseName). \(photo.modification)")
        .accessibilityIdentifier("licensed-photo.\(photo.fileName)")
    }
}

private struct LegalNotice: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var dataset: DatasetStore

    var body: some View {
        NavigationStack {
            List {
                Section("Unofficial") {
                    Text("Independent visitor guide. Not affiliated with the Fundació Festa Major de Gràcia, betevé, Barcelona City Council, or Apple.")
                    Text("Information, routes, and entrances may change. Verify important details with the linked sources.")
                }
                Section("Privacy") {
                    Text("No accounts, ads, tracking, location upload, or in-app behavioral analytics. When location permission is granted, location is used only on your device. Favorites, visits, agenda state, and map state stay on your device; deleting the app erases them.")
                    #if AGENDA_PLANNER
                    Text("Natural-language agenda requests are interpreted on this device and are not sent to the developer or a third-party AI. Standard search remains available without Apple Intelligence.")
                    #endif
                    #if AGENDA_NOTIFICATIONS
                    Text("Optional agenda notifications are local to this iPhone. Preferences and prepared schedules are not uploaded; delivery and freshness are not guaranteed until the app next runs.")
                    #endif
                    #if REMOTE_DATASET_UPDATES
                    Text("While the app is open, this build may fetch static public JSON from data.denyamsk.ru through Cloudflare R2. The request has no account or app-specific identifier. Cloudflare and the hosting account receive ordinary connection/operation data and expose aggregate request metrics retained up to 31 days for app functionality and operations. Downloaded map data stays on your device.")
                    #endif
                }
                Section("Rights & terms") {
                    Text("The code is open source under MIT. Third-party names, marks, maps, photos, and linked pages remain their owners' property. Bundled photos are used under their listed licenses and attribution. This app contains factual summaries, not copied long-form descriptions. Provided without warranty.")
                    Link("© OpenStreetMap contributors · ODbL", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                        .accessibilityIdentifier("legal.osm")
                }
                #if REMOTE_DATASET_UPDATES
                Section {
                    LabeledContent("Bundled version", value: "\(dataset.bundledCatalog.dataVersion)")
                        .accessibilityIdentifier("dataUpdates.bundledVersion")
                    LabeledContent(
                        "Current version",
                        value: "\(dataset.catalog.dataVersion) · \(dataset.source.rawValue)"
                    )
                    .accessibilityIdentifier("dataUpdates.currentVersion")
                    DatasetStatusRow(status: dataset.status)
                        .accessibilityIdentifier("dataUpdates.status")
                    Button("Check for Updates") {
                        Task { await dataset.checkForUpdates(force: true) }
                    }
                    .disabled(dataset.isChecking)
                    .accessibilityIdentifier("dataUpdates.check")
                } header: {
                    Text("Data updates")
                } footer: {
                    Text("Updates are checked only while the app is open and use no account or app identifier. © 2026 Denis Moskalets")
                        .accessibilityIdentifier("dataUpdates.footer")
                }
                #endif
                Section("Open source") {
                    Link("GitHub repository", destination: URL(string: "https://github.com/denya/gracia-2026-unofficial")!)
                        .accessibilityIdentifier("legal.github")
                    Link("Full short terms", destination: URL(string: "https://github.com/denya/gracia-2026-unofficial/blob/main/PRIVACY_AND_TERMS.md")!)
                }
            }
            .accessibilityIdentifier("legal.list")
            .navigationTitle("Gràcia 2026 Map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #if REMOTE_DATASET_UPDATES
            .onChange(of: dataset.status) { oldStatus, newStatus in
                guard newStatus != .idle else { return }
                let message = if oldStatus == .updateAvailable && newStatus == .upToDate {
                    "Update installed, now version \(dataset.catalog.dataVersion)"
                } else if newStatus == .upToDate {
                    "Up to date, version \(dataset.catalog.dataVersion)"
                } else {
                    newStatus.message
                }
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            #endif
        }
    }
}

#if REMOTE_DATASET_UPDATES
private struct DatasetStatusRow: View {
    let status: DatasetUpdateStatus

    var body: some View {
        HStack(spacing: 10) {
            if status == .checking || status == .updateAvailable {
                ProgressView()
            } else {
                Image(systemName: status == .idle ? "circle.dashed" : status == .failed ? "exclamationmark.circle" : "checkmark.circle")
                    .foregroundStyle(.secondary)
            }
            Text(status.message)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}
#endif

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
