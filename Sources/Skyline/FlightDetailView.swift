import SkylineCore
import SkylineKit
import SwiftUI

struct FlightDetailView: View {
    private enum HeroMapMode {
        case route
        case airport
    }

    let model: AppModel
    let id: FlightID
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDelete = false
    @State private var isMoving = false
    @State private var mapMode: HeroMapMode = .route
    @State private var focusedPOIID: String?
    @State private var fallback: (endpoint: Endpoint, pois: [AirportPOI])?
    @State private var hasAutoSelectedMap = false
    @State private var drawerDetent: MapDrawerDetent = .medium
    @State private var mapFocusTrigger = 0

    var body: some View {
        Group {
            if let flight = model.flight(id) {
                content(flight)
            } else {
                ContentUnavailableView("Flight Removed", systemImage: "airplane")
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func content(_ flight: TrackedFlight) -> some View {
        let now = model.now
        let inbound = flight.inboundAssessment(at: now)
        let wayfinding = flight.status.flatMap { status -> WayfindingPlan? in
            let location = model.location.currentLocation
            let endpoint = AirportContext.resolve(for: status, userLocation: location, at: now)?.endpoint
            guard var plan = Wayfinding.plan(
                for: status,
                userLocation: location,
                at: now,
                extraPOIs: fallback?.endpoint == endpoint ? fallback?.pois ?? [] : []
            ) else { return nil }
            if plan.context.role == .arrival, ![.landed, .arrived].contains(status.phase(at: now)) {
                plan.items.removeAll { $0.poi.kind == .baggage }
                plan.primary = plan.items.first
            }
            return plan
        }
        return ZStack(alignment: .top) {
            CockpitTheme.canvas.ignoresSafeArea()
            if let status = flight.status {
                CockpitMapDrawer(
                    detent: $drawerDetent,
                    mediumTopY: 364,
                    onRefresh: { await model.refresh(flight: id) }
                ) { viewport in
                    if mapMode == .airport, let wayfinding {
                        AirportMapView(
                            plan: wayfinding,
                            focusedID: focusedPOIID,
                            isSimulatedLocation: model.location.isSimulated,
                            viewport: viewport,
                            focusTrigger: mapFocusTrigger
                        ) { selectedID in
                            focusedPOIID = selectedID
                        }
                    } else {
                        RouteMapView(
                            status: status,
                            inbound: inbound,
                            now: now,
                            viewport: viewport
                        )
                    }
                } mapOverlay: {
                    HStack(spacing: 10) {
                        if let wayfinding {
                            Picker("Map view", selection: $mapMode) {
                                Text("Route").tag(HeroMapMode.route)
                                Text(wayfinding.context.endpoint.code).tag(HeroMapMode.airport)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 136)
                            .background(CockpitTheme.sheet, in: Capsule())
                        }
                        MapSizeButton(detent: $drawerDetent)
                    }
                } body: {
                    flightSheet(flight, status: status, inbound: inbound, wayfinding: wayfinding)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Label("The airline hasn't published \(flight.displayIdent) on \(flight.flightDate.description) yet.", systemImage: "clock.arrow.circlepath")
                            .foregroundStyle(CockpitTheme.muted)
                        if let notes = flight.notes { notesSection(notes) }
                    }
                    .padding(22)
                }
                .padding(.top, 56)
                .refreshable { await model.refresh(flight: id) }
            }
            toolbar(flight)
        }
        .task(id: model.movingRequest) {
            guard model.movingRequest == id else { return }
            model.movingRequest = nil
            if !model.isPending(id), !Outbox.isLocal(id) { isMoving = true }
        }
        .task(id: wayfinding?.context.endpoint) {
            model.location.startUpdating()
            if let wayfinding, wayfinding.context.isAtAirport, !hasAutoSelectedMap {
                mapMode = .airport
                hasAutoSelectedMap = true
            }
            if let status = flight.status, let wayfinding, !wayfinding.missingKinds.isEmpty {
                let pois = await AirportPOISearch.shared.missingPOIs(for: wayfinding, status: status)
                guard !Task.isCancelled else { return }
                fallback = (wayfinding.context.endpoint, pois)
            } else {
                fallback = nil
            }
        }
        .onChange(of: model.location.currentLocation) { _, _ in
            if let wayfinding, wayfinding.context.isAtAirport, !hasAutoSelectedMap {
                mapMode = .airport
                hasAutoSelectedMap = true
            }
        }
        .onDisappear { model.location.stopUpdating() }
        .sheet(isPresented: $isMoving) {
            SearchView(model: model, moving: flight)
        }
        .confirmationDialog("Stop tracking \(flight.displayIdent)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Stop Tracking", role: .destructive) {
                Task {
                    await model.delete(id)
                    dismiss()
                }
            }
        }
    }

    private func toolbar(_ flight: TrackedFlight) -> some View {
        HStack {
            CockpitIconButton(systemImage: "chevron.left", label: "Back") { dismiss() }
            Spacer()
            HStack(spacing: 7) {
                AirlineLogo(code: flight.airlineCode, size: 24)
                Text(flight.displayIdent)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(CockpitTheme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .accessibilityShowsLargeContentViewer { Text(flight.displayIdent) }
            Spacer()
            Menu {
                if !model.isPending(id), !Outbox.isLocal(id) {
                    Button("Move to another flight", systemImage: "arrow.triangle.swap") { isMoving = true }
                }
                Button("Stop tracking", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.headline)
                    .foregroundStyle(CockpitTheme.ink)
                    .mapButtonBackground()
            }
            .accessibilityLabel("Flight actions")
        }
        .mapToolbar()
    }

    private func flightSheet(_ flight: TrackedFlight, status: FlightStatus, inbound: InboundAssessment?, wayfinding: WayfindingPlan?) -> some View {
        let phase = status.phase(at: model.now)
        return VStack(alignment: .leading, spacing: 20) {
            FlightSummary(flight: flight, now: model.now, context: .detail)
            if phase.isPreDeparture && status.boarding.isApproximate {
                HStack {
                    Text("Estimated boarding time").font(.subheadline)
                    CockpitHelpButton(label: "boarding time", text: FlightStatus.approximateBoardingHelp)
                }
                .foregroundStyle(CockpitTheme.muted)
            }
            if let inbound {
                InboundCard(assessment: inbound, departure: status, showsDetails: true, report: InboundReport(inbound, at: model.now))
            } else if status.inboundFAFlightID != nil, phase.isPreDeparture {
                Label("Waiting for an update on your inbound plane.", systemImage: "clock")
                    .font(.subheadline)
                    .foregroundStyle(CockpitTheme.muted)
            }
            if phase == .enRoute {
                Divider()
                AircraftSection(status: status, now: model.now)
            }
            if let wayfinding {
                Divider()
                if !wayfinding.context.isAtAirport {
                    Button {
                        withAnimation(.snappy) {
                            mapMode = .airport
                            drawerDetent = .collapsed
                        }
                    } label: {
                        HStack {
                            Label("\(wayfinding.context.endpoint.code) airport map", systemImage: "map")
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote)
                        }
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(CockpitTheme.accent)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                }
                wayfindingCard(wayfinding)
            }
            Divider()
            FlightSchedule(flight: flight, status: status)
            if phase.isPreDeparture || phase == .cancelled {
                LoungeSection(status: status)
            }
            if phase != .enRoute {
                Divider()
                AircraftSection(status: status, now: model.now)
            }
            if let notes = flight.notes { notesSection(notes) }
        }
        .foregroundStyle(CockpitTheme.ink)
        .padding(.horizontal, 22)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func notesSection(_ notes: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CockpitSectionHeader(title: "Notes")
            Text(notes).font(.body).foregroundStyle(CockpitTheme.ink)
        }
    }

    private func wayfindingCard(_ plan: WayfindingPlan) -> some View {
        WayfindingSection(
            plan: plan,
            authorization: model.location.authorization,
            floorLevel: model.location.floorLevel,
            focusedID: focusedPOIID,
            onRequestLocation: { model.location.requestPermissionIfNeeded() },
            onSelect: { item in
                focusedPOIID = item.id
                withAnimation(.easeInOut(duration: 0.25)) {
                    mapMode = .airport
                    if drawerDetent == .expanded { drawerDetent = .medium }
                }
            },
            onShowMap: { item in
                focusedPOIID = item.id
                withAnimation(.spring(response: 0.32, dampingFraction: 0.92)) {
                    mapMode = .airport
                    drawerDetent = .collapsed
                }
                mapFocusTrigger += 1
            }
        )
    }
}
