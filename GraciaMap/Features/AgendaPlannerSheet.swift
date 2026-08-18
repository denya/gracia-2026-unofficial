import SwiftUI

#if AGENDA_DESTINATION && AGENDA_PLANNER
@MainActor
struct AgendaPlannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let catalog: AgendaCatalog
    let now: Date
    let adapter: FoundationModelsPlannerAdapter
    let favoriteAction: (String) -> Void

    @State private var query = ""
    @State private var context: PlannerContext
    @State private var result: PlanResult?
    @State private var selectedEvent: AgendaEvent?
    @State private var fallbackUsed = false
    @State private var modelTask: Task<Void, Never>?
    @State private var submissions = PlannerSubmissionState()
    @FocusState private var queryFocused: Bool

    init(
        catalog: AgendaCatalog,
        context: PlannerContext,
        now: Date,
        adapter: FoundationModelsPlannerAdapter,
        favoriteAction: @escaping (String) -> Void
    ) {
        self.catalog = catalog
        self.now = now
        self.adapter = adapter
        self.favoriteAction = favoriteAction
        _context = State(initialValue: context)
    }

    private var events: [AgendaEvent] {
        let byID = Dictionary(uniqueKeysWithValues: catalog.events.map { ($0.id, $0) })
        return result?.eventIDs.compactMap { byID[$0] } ?? []
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 8) {
                        TextField(
                            "Try: Friday after 20:00, music near Plaça del Sol",
                            text: $query,
                            axis: .vertical
                        )
                        .lineLimit(1...3)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.search)
                        .focused($queryFocused)
                        .onSubmit(run)
                        .accessibilityIdentifier("agenda.planner.query")
                        Button("Run", action: run)
                            .buttonStyle(.borderedProminent)
                            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("agenda.planner.run")
                    }

                    if let result, !result.constraints.isEmpty {
                        PlannerFlowLayout(spacing: 8) {
                            ForEach(result.constraints) { constraint in
                                Button {
                                    remove(constraint.kind)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "xmark")
                                        Text(constraint.title)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 46)
                                        .background(.quaternary, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(constraint.title), constraint")
                                .accessibilityAction(named: "Remove") { remove(constraint.kind) }
                                .accessibilityIdentifier("agenda.planner.constraint.\(constraint.kind.rawValue)")
                            }
                        }
                    }

                    if let result {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(result.explanation)
                                .accessibilityIdentifier("agenda.planner.explanation")
                            if fallbackUsed {
                                Text("On-device interpretation couldn't use the whole request. Showing standard search instead — it uses the same current sourced agenda and the same ranking. Results may differ only in how your wording was understood.")
                            }
                            Text(result.parser.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Parser: \(result.parser.title)")
                                .accessibilityIdentifier("agenda.planner.provenance")
                        }
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)

                        Text("\(events.count) result\(events.count == 1 ? "" : "s")")
                            .font(.headline)
                            .accessibilityIdentifier("agenda.planner.resultCount")

                        if events.isEmpty {
                            ContentUnavailableView(
                                "No events match",
                                systemImage: "calendar.badge.minus",
                                description: Text("Remove a constraint to broaden the current sourced agenda.")
                            )
                            ForEach(result.relaxations, id: \.self) { kind in
                                Button("Remove \(kind.rawValue) constraint") { remove(kind) }
                                    .buttonStyle(.bordered)
                            }
                        } else {
                            ForEach(events) { event in
                                AgendaEventRow(
                                    event: event,
                                    now: now,
                                    isFavorite: context.favoriteIDs.contains(event.id),
                                    showsTime: true,
                                    select: { selectedEvent = event },
                                    favorite: { toggleFavorite(event.id) }
                                )
                                Divider()
                            }
                        }
                    } else {
                        ContentUnavailableView(
                            "Plan from the sourced agenda",
                            systemImage: "text.magnifyingglass",
                            description: Text("Describe a day, time, genre, place, distance, or sequence. Standard search always works on device.")
                        )
                    }
                }
                .padding()
            }
            .navigationTitle("Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear") {
                        query = ""
                        fallbackUsed = false
                        cancelModel()
                        result = DeterministicAgendaPlanner(catalog: catalog).plan(query: "", context: context, now: now)
                    }
                    .disabled(query.isEmpty && result == nil)
                }
            }
            .sheet(item: $selectedEvent) { event in
                AgendaEventDetail(
                    event: event,
                    catalog: catalog,
                    coverage: catalog.coverage,
                    now: now,
                    isFavorite: context.favoriteIDs.contains(event.id),
                    favorite: { toggleFavorite(event.id) },
                    showOnMap: nil,
                    searchTag: { tag in query = tag; selectedEvent = nil; run() }
                )
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            cancelModel()
        }
    }

    private func run() {
        queryFocused = false
        modelTask?.cancel()
        fallbackUsed = false
        let planner = DeterministicAgendaPlanner(catalog: catalog)
        result = planner.plan(query: query, context: context, now: now)
        guard adapter.enabled else { return }
        let submissionState = submissions
        let id = submissionState.begin()
        modelTask = Task {
            let generation = Task {
                await adapter.interpret(
                    query,
                    catalog: catalog,
                    now: now,
                    submissionID: id,
                    isCurrent: { submissionState.isCurrent($0) }
                )
            }
            let timeout = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled, submissionState.isCurrent(id) else { return }
                submissionState.invalidate()
                generation.cancel()
                fallbackUsed = true
            }
            let interpretation = await generation.value
            timeout.cancel()
            guard !Task.isCancelled, submissionState.isCurrent(id) else { return }
            guard let interpretation,
                  let modelResult = planner.plan(
                    interpretation: interpretation,
                    context: context,
                    parser: .onDeviceIntelligence
                  ) else {
                fallbackUsed = true
                return
            }
            result = modelResult
        }
    }

    private func remove(_ kind: PlannerConstraintKind) {
        cancelModel()
        fallbackUsed = false
        guard let result else { return }
        var interpretation = result.interpretation
        interpretation.remove(kind)
        switch kind {
        case .day: context.selectedDay = nil
        case .category: context.selectedTypes = []
        case .favorites where context.scope == .favorites: context.scope = .all
        case .distance where context.scope == .nearby: context.scope = .all
        case .search: context.searchText = ""
        default: break
        }
        self.result = DeterministicAgendaPlanner(catalog: catalog).plan(
            interpretation: interpretation,
            context: context,
            parser: result.parser
        )
    }

    private func toggleFavorite(_ id: String) {
        cancelModel()
        fallbackUsed = false
        context.favoriteIDs.formSymmetricDifference([id])
        favoriteAction(id)
        if let result {
            self.result = DeterministicAgendaPlanner(catalog: catalog).plan(
                interpretation: result.interpretation,
                context: context,
                parser: result.parser
            )
        }
    }

    private func cancelModel() {
        submissions.invalidate()
        modelTask?.cancel()
        modelTask = nil
    }
}

private final class PlannerSubmissionState: @unchecked Sendable {
    private let lock = NSLock()
    private var current = UUID()

    func begin() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        current = UUID()
        return current
    }

    func invalidate() { _ = begin() }

    func isCurrent(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return current == id
    }
}

private struct PlannerFlowLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        layout(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let layout = layout(proposal: ProposedViewSize(width: bounds.width, height: proposal.height), subviews: subviews)
        for (index, point) in layout.points.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                anchor: .topLeading,
                proposal: ProposedViewSize(layout.sizes[index])
            )
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, points: [CGPoint], sizes: [CGSize]) {
        let width = proposal.width ?? .greatestFiniteMagnitude
        var points: [CGPoint] = []
        var sizes: [CGSize] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let size = subview.sizeThatFits(ProposedViewSize(width: min(width, ideal.width), height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            sizes.append(size)
            x += size.width + spacing
            usedWidth = max(usedWidth, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: min(width, usedWidth), height: y + rowHeight), points, sizes)
    }
}
#endif
