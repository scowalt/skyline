import SkylineCore
import SkylineKit
import SwiftUI

struct FlightListView: View {
    @Bindable var model: AppModel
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

    @ViewBuilder
    private var content: some View {
        if !model.isConfigured {
            unconfiguredView
        } else if model.flights.isEmpty, model.isRefreshing {
            ProgressView()
                .tint(CockpitTheme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.flights.isEmpty {
            emptyView
        } else {
            cockpitHome
        }
    }

    private var cockpitHome: some View {
        let sections = model.sections
        let mapped = sections.active + sections.upcoming
        let selected = mapped.first { $0.id == selectedFlightID }
        let hero = selected ?? sections.active.first ?? sections.upcoming.first
        let showsMap = mapped.contains { $0.status?.origin.coordinate != nil && $0.status?.destination.coordinate != nil }
        let inbound = InboundReport(selected?.inboundAssessment(at: model.now), at: model.now)
        let remainingActive = sections.active.filter { $0.id != hero?.id }
        let remainingUpcoming = sections.upcoming.filter { $0.id != hero?.id }

        let refreshAction: @MainActor () async -> Void = {
            if let hero, let status = hero.status, AppModel.wantsLiveActivity(status, at: .now) {
                await model.refresh(flight: hero.id)
            } else {
                await model.refresh()
            }
        }

        return ZStack(alignment: .top) {
            if showsMap {
                CockpitMapDrawer(
                    detent: $drawerDetent,
                    mediumTopY: 340,
                    collapsedVisibleHeight: 148,
                    scrollResetID: selectedFlightID,
                    onRefresh: refreshAction
                ) { viewport in
                    FlightsMapView(
                        flights: mapped,
                        selection: $selectedFlightID,
                        inbound: inbound,
                        now: model.now,
                        viewport: viewport
                    )
                } body: {
                    drawerCards(
                        hero: hero,
                        inbound: inbound,
                        remainingActive: remainingActive,
                        remainingUpcoming: remainingUpcoming,
                        past: sections.past
                    )
                    .padding(.horizontal, 14)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        CockpitTheme.canvas.frame(height: 110)

                        drawerCards(
                            hero: hero,
                            remainingActive: remainingActive,
                            remainingUpcoming: remainingUpcoming,
                            past: sections.past
                        )
                        .padding(.horizontal, 14)
                        .padding(.top, 16)
                        .padding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                        .background(CockpitTheme.sheet)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24))
                        .overlay(
                            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                                .stroke(CockpitTheme.hairline, lineWidth: 1)
                        )
                    }
                }
                .ignoresSafeArea(edges: .top)
                .refreshable { await refreshAction() }
            }

            floatingTopBar
        }
    }

    private func drawerCards(
        hero: TrackedFlight?,
        inbound: InboundReport? = nil,
        remainingActive: [TrackedFlight],
        remainingUpcoming: [TrackedFlight],
        past: [TrackedFlight]
    ) -> some View {
        VStack(spacing: 12) {
            if let notice {
                HStack(spacing: 8) {
                    Image(systemName: notice.icon)
                        .foregroundStyle(CockpitTheme.amber)
                    Text(notice.text)
                        .font(.footnote)
                        .foregroundStyle(CockpitTheme.ink)
                    Spacer()
                }
                .padding(10)
                .background(CockpitTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(CockpitTheme.amber.opacity(0.32), lineWidth: 1))
            }

            if let hero {
                NavigationLink(value: hero.id) {
                    FlightHeroCard(flight: hero, now: model.now, inbound: inbound)
                }
                .buttonStyle(.plain)
                .contextMenu { deleteMenu(for: hero) }
            }

            flightSection("Now", flights: remainingActive)
            flightSection("Upcoming", flights: remainingUpcoming)
            flightSection("Recent", flights: past, dimmed: true)

            if let fetchedAt = model.fetchedAt {
                Text(model.isDemo ? "Demo data" : "Updated \(fetchedAt, style: .relative) ago")
                    .font(.caption2)
                    .foregroundStyle(CockpitTheme.dim)
                    .padding(.top, 8)
            }
        }
    }

    private var notice: (icon: String, text: String)? {
        let waiting = model.outbox.changes.count
        let pending = waiting == 0 ? nil : "\(waiting) \(waiting == 1 ? "change" : "changes") will sync when you're back online."
        if !model.isOnline || model.issue == .offline {
            return ("wifi.slash", ["Offline. Showing your last update.", pending].compactMap { $0 }.joined(separator: " "))
        }
        if let issue = model.issue { return ("exclamationmark.triangle.fill", issue.message) }
        return nil
    }

    private var floatingTopBar: some View {
        HStack {
            CockpitIconButton(systemImage: "gearshape", label: "Settings") {
                isShowingSettings = true
            }
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(notice == nil ? CockpitTheme.green : CockpitTheme.amber)
                    .frame(width: 7, height: 7)
                Text("Skyline")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(CockpitTheme.ink)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(CockpitTheme.canvas.opacity(0.78), in: Capsule())
            .overlay(Capsule().stroke(CockpitTheme.hairline, lineWidth: 1))
            Spacer()
            CockpitIconButton(systemImage: "plus", label: "Add flight", disabled: !model.isConfigured) {
                isSearching = true
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    @ViewBuilder
    private func flightSection(_ title: String, flights: [TrackedFlight], dimmed: Bool = false) -> some View {
        if !flights.isEmpty {
            VStack(spacing: 7) {
                CockpitSectionHeader(title: title)
                    .padding(.top, 4)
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

    @ViewBuilder
    private func deleteMenu(for flight: TrackedFlight) -> some View {
        Button("Stop Tracking", systemImage: "trash", role: .destructive) {
            Task { await model.delete(flight.id) }
        }
    }

    private var unconfiguredView: some View {
        ZStack(alignment: .top) {
            ContentUnavailableView {
                Label("Connect Skyline", systemImage: "antenna.radiowaves.left.and.right")
            } description: {
                Text("Add your Worker URL and API token to load flights.")
            } actions: {
                Button("Open Settings") { isShowingSettings = true }
                    .buttonStyle(.borderedProminent)
            }
            floatingTopBar
        }
    }

    private var emptyView: some View {
        ZStack(alignment: .top) {
            ContentUnavailableView {
                Label("No Flights", systemImage: "airplane")
            } description: {
                Text(model.issue?.message ?? "Add a flight by number, or let ScoBot add it from your confirmation email.")
            } actions: {
                Button("Add Flight") { isSearching = true }
                    .buttonStyle(.borderedProminent)
            }
            floatingTopBar
        }
    }
}
