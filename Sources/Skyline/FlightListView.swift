import SkylineCore
import SkylineKit
import SwiftUI

struct FlightListView: View {
    @Bindable var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isSearching = false
    @State private var isShowingSettings = false
    @State private var selectedFlightID: FlightID?
    @State private var drawerDetent: MapDrawerDetent = .medium

    var body: some View {
        NavigationStack(path: $model.path) {
            content
                .background(CockpitTheme.canvas.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: FlightID.self) { id in
                    FlightDetailView(model: model, id: id)
                }
                .sheet(isPresented: $isSearching) { SearchView(model: model) }
                .sheet(isPresented: $isShowingSettings) { SettingsView(model: model) }
        }
        .onOpenURL { url in
            guard url.scheme == "skyline", url.host() == "flight", let id = url.pathComponents.dropFirst().first else { return }
            isSearching = false
            isShowingSettings = false
            model.open(FlightID(id))
        }
    }

    private var content: some View {
        ZStack(alignment: .top) {
            if !model.isConfigured {
                ContentUnavailableView {
                    Label("Connect Skyline", systemImage: "antenna.radiowaves.left.and.right")
                } description: {
                    Text("Add your Worker URL and API token to load flights.")
                } actions: {
                    Button("Open Settings") { isShowingSettings = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if model.flights.isEmpty, model.isRefreshing {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.flights.isEmpty {
                ContentUnavailableView {
                    Label("No Flights", systemImage: "airplane")
                } description: {
                    Text(model.issue?.message ?? "Add a flight by number, or let ScoBot add it from your confirmation email.")
                } actions: {
                    Button("Add Flight") { isSearching = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                flights
            }

            HStack(spacing: 10) {
                Text("Skyline")
                    .font(.title.bold())
                    .foregroundStyle(CockpitTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                CockpitIconButton(systemImage: "gearshape", label: "Settings") {
                    isShowingSettings = true
                }
                CockpitIconButton(systemImage: "plus", label: "Add flight", tint: CockpitTheme.accent, disabled: !model.isConfigured) {
                    isSearching = true
                }
            }
            .mapToolbar()
        }
    }

    @ViewBuilder
    private var flights: some View {
        let sections = model.sections
        let mapped = sections.active + sections.upcoming
        let selected = mapped.first { $0.id == selectedFlightID }
        let hero = selected ?? mapped.first
        let inbound = hero?.inboundAssessment(at: model.now)
        let report = selected == nil ? nil : InboundReport(inbound, at: model.now)
        let refreshAction: @MainActor () async -> Void = {
            if let hero, let status = hero.status, AppModel.wantsLiveActivity(status, at: .now) {
                await model.refresh(flight: hero.id)
            } else {
                await model.refresh()
            }
        }
        let notice = notice
        let sheet = VStack(alignment: .leading, spacing: 18) {
            if let notice {
                noticeLabel(notice.summary ?? notice.text, icon: notice.icon)
            }
            if let hero {
                NavigationLink(value: hero.id) {
                    VStack(alignment: .leading, spacing: 18) {
                        FlightSummary(flight: hero, now: model.now, context: .home)
                        if let status = hero.status {
                            if let inbound {
                                InboundCard(assessment: inbound, departure: status, showsDetails: false, report: report)
                            }
                            gateWalk(for: status)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { deleteMenu(for: hero) }
            }
            if let notice, notice.summary != nil {
                noticeLabel(notice.text, icon: notice.icon)
            }
            flightSection("Now", flights: sections.active.filter { $0.id != hero?.id })
            flightSection("Upcoming", flights: sections.upcoming.filter { $0.id != hero?.id })
            flightSection("Recent", flights: sections.past, dimmed: true)
            if let fetchedAt = model.fetchedAt {
                Text(model.isDemo ? "Demo data" : "Updated \(fetchedAt, style: .relative) ago")
                    .font(.footnote)
                    .foregroundStyle(CockpitTheme.muted)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity)
        .onAppear { model.location.startUpdating() }

        if mapped.contains(where: { $0.status?.origin.coordinate != nil && $0.status?.destination.coordinate != nil }) {
            CockpitMapDrawer(
                detent: $drawerDetent,
                mediumTopY: 334,
                scrollResetID: selectedFlightID,
                onRefresh: refreshAction
            ) { viewport in
                FlightsMapView(
                    flights: mapped,
                    selection: $selectedFlightID,
                    inbound: report,
                    now: model.now,
                    viewport: viewport
                )
            } mapOverlay: {
                MapSizeButton(detent: $drawerDetent)
            } body: {
                sheet
            }
        } else {
            ScrollView { sheet.padding(.top, 16) }
                .background(CockpitTheme.sheet)
                .padding(.top, 56)
                .refreshable { await refreshAction() }
        }
    }

    @ViewBuilder
    private func gateWalk(for status: FlightStatus) -> some View {
        if status.phase(at: model.now).isPreDeparture,
           let location = model.location.currentLocation,
           AirportContext.resolve(for: status, userLocation: location, at: model.now)?.isAtAirport == true,
           let plan = Wayfinding.plan(for: status, userLocation: location, at: model.now),
           plan.context.role == .departure,
           let gate = plan.primary, gate.poi.kind == .gate, let walk = gate.walk {
            HStack {
                Label(walk.isHere ? "At \(gate.poi.title)" : "\(walk.timeLabel) walk to gate", systemImage: "map")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(CockpitTheme.accent)
                Spacer(minLength: 4)
                if let terminal = status.origin.terminalKey { Text("Terminal \(terminal)") }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
            }
            .font(.subheadline)
            .foregroundStyle(CockpitTheme.muted)
        }
    }

    private func noticeLabel(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline)
            .foregroundStyle(CockpitTheme.amber)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var notice: (icon: String, text: String, summary: String?)? {
        let waiting = model.outbox.changes.count
        let pending = waiting == 0 ? nil : "\(waiting) \(waiting == 1 ? "change" : "changes") will sync when you're back online."
        if !model.isOnline || model.issue == .offline {
            let text = ["Offline. Showing your last update.", pending].compactMap { $0 }.joined(separator: " ")
            return ("wifi.slash", text, dynamicTypeSize.isAccessibilitySize ? "Offline" : nil)
        }
        if let issue = model.issue { return ("exclamationmark.triangle.fill", issue.message, nil) }
        return nil
    }

    @ViewBuilder
    private func flightSection(_ title: String, flights: [TrackedFlight], dimmed: Bool = false) -> some View {
        if !flights.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                CockpitSectionHeader(title: title)
                ForEach(flights) { flight in
                    NavigationLink(value: flight.id) {
                        FlightRowCard(flight: flight, now: model.now, dimmed: dimmed)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { deleteMenu(for: flight) }
                }
            }
        }
    }

    private func deleteMenu(for flight: TrackedFlight) -> some View {
        Button("Stop Tracking", systemImage: "trash", role: .destructive) {
            Task { await model.delete(flight.id) }
        }
    }
}
