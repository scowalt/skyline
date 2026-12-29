import SkylineCore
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
                ZStack {
                    CockpitTheme.canvas.ignoresSafeArea()
                    ContentUnavailableView("Flight Removed", systemImage: "airplane")
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private func content(_ flight: TrackedFlight) -> some View {
        let now = model.now
        let inbound = flight.inboundAssessment(at: now)
        let wayfinding = flight.status.flatMap { status in
            let location = model.location.currentLocation
            let endpoint = AirportContext.resolve(for: status, userLocation: location, at: now)?.endpoint
            return Wayfinding.plan(
                for: status,
                userLocation: location,
                at: now,
                extraPOIs: fallback?.endpoint == endpoint ? fallback?.pois ?? [] : []
            )
        }
        return ZStack(alignment: .top) {
            CockpitTheme.canvas.ignoresSafeArea()

            if let status = flight.status {
                let switchHeight: Double = wayfinding == nil ? 0 : 44
                CockpitMapDrawer(
                    detent: $drawerDetent,
                    mediumTopY: 245 + switchHeight,
                    collapsedVisibleHeight: 108,
                    mapOverlayClearance: switchHeight,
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
                    if let wayfinding {
                        mapModeToggle(airportCode: wayfinding.context.endpoint.code)
                    }
                } header: {
                    header(flight, status: status, now: now)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                } body: {
                    VStack(spacing: 12) {
                        if let inbound {
                            InboundCard(assessment: inbound, departure: status.origin, now: now)
                        } else if status.inboundFAFlightID != nil, status.phase(at: now).isPreDeparture {
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .foregroundStyle(CockpitTheme.muted)
                                Text("Inbound plane tracking starts 3h before departure.")
                                    .font(.caption)
                                    .foregroundStyle(CockpitTheme.muted)
                                Spacer()
                            }
                            .padding(12)
                            .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.subtleHairline, lineWidth: 1))
                        }

                        if let wayfinding, wayfinding.context.isAtAirport {
                            wayfindingCard(wayfinding)
                        }

                        flightStrip(flight, status: status, now: now)

                        if let wayfinding, !wayfinding.context.isAtAirport {
                            wayfindingCard(wayfinding)
                        }

                        if [.scheduled, .boarding, .cancelled].contains(status.phase(at: now)) {
                            LoungeSection(status: status)
                        }
                        telemetryCard(flight, status: status, now: now)

                        if let notes = flight.notes {
                            notesCard(notes)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        CockpitTheme.canvas.frame(height: 110)

                        VStack(spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: "clock.arrow.circlepath")
                                    .foregroundStyle(CockpitTheme.accent)
                                Text("The airline hasn't published \(flight.displayIdent) on \(flight.flightDate.description) yet.")
                                    .font(.footnote)
                                    .foregroundStyle(CockpitTheme.muted)
                                Spacer()
                            }
                            .padding(14)
                            .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.subtleHairline, lineWidth: 1))

                            if let notes = flight.notes {
                                notesCard(notes)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 16)
                        .padding(.bottom, 32)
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
                .refreshable { await model.refresh(flight: id) }
            }

            HStack {
                CockpitIconButton(systemImage: "chevron.left", label: "Back") {
                    dismiss()
                }
                Spacer()
                Text(flight.displayIdent)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundStyle(CockpitTheme.ink)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(CockpitTheme.canvas.opacity(0.78), in: Capsule())
                    .overlay(Capsule().stroke(CockpitTheme.hairline, lineWidth: 1))
                Spacer()
                if !model.isPending(id), !Outbox.isLocal(id) {
                    CockpitIconButton(systemImage: "arrow.triangle.swap", label: "Move to another flight") {
                        isMoving = true
                    }
                }
                CockpitIconButton(systemImage: "trash", label: "Stop tracking", tint: CockpitTheme.red) {
                    isConfirmingDelete = true
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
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
        .onDisappear {
            model.location.stopUpdating()
        }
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

    private func header(_ flight: TrackedFlight, status: FlightStatus, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(flight.headline(at: now))
                .font(.system(size: 19, weight: .heavy))
                .foregroundStyle(CockpitTheme.ink)
            Text("\(status.airlineName) · \(status.origin.displayCity) to \(status.destination.displayCity) · \(status.origin.day(status.departure))")
                .font(.system(size: 12))
                .foregroundStyle(CockpitTheme.muted)
            if let moved = flight.movedLabel {
                Label(moved, systemImage: "arrow.triangle.swap")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(CockpitTheme.amber)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }

    private func flightStrip(_ flight: TrackedFlight, status: FlightStatus, now: Date) -> some View {
        let phase = status.phase(at: now)
        let depTint = delayColor(status.times.gateDeparture.delay)
        let arrTint = delayColor(status.times.gateArrival.delay)
        return VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.origin.code)
                        .font(.system(size: 26, weight: .heavy, design: .monospaced))
                        .foregroundStyle(CockpitTheme.ink)
                    if phase == .scheduled {
                        HStack(spacing: 4) {
                            Text("boards")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CockpitTheme.dim)
                            Text(status.boardingClock)
                                .font(.system(size: 14, weight: .bold).monospacedDigit())
                                .foregroundStyle(CockpitTheme.ink)
                            if status.boarding.isApproximate {
                                CockpitHelpButton(label: "boarding time", text: FlightStatus.approximateBoardingHelp)
                            }
                        }
                        .lineLimit(1)
                        .fixedSize()
                        Text("dep \(status.origin.time(status.times.gateDeparture.best))")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(depTint)
                    } else {
                        Text(status.origin.time(status.times.gateDeparture.best))
                            .font(.system(size: 14, weight: .bold).monospacedDigit())
                            .foregroundStyle(depTint)
                    }
                    Text("Runway \(status.origin.time(status.times.takeoff.best))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(CockpitTheme.muted)
                }
                // Centre on the rows the destination also has, so the codes and the route line stay level.
                .alignmentGuide(VerticalAlignment.center) { d in
                    phase == .scheduled ? (d.height - 15) / 2 : d[VerticalAlignment.center]
                }

                RouteProgress(progress: status.progress(at: now), tint: phase == .enRoute ? CockpitTheme.accent : depTint)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(status.destination.code)
                        .font(.system(size: 26, weight: .heavy, design: .monospaced))
                        .foregroundStyle(CockpitTheme.ink)
                    Text(status.destination.time(status.times.gateArrival.best))
                        .font(.system(size: 14, weight: .bold).monospacedDigit())
                        .foregroundStyle(arrTint)
                    Text("Runway \(status.destination.time(status.times.landing.best))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(CockpitTheme.muted)
                }
            }

            Rectangle()
                .fill(CockpitTheme.subtleHairline)
                .frame(height: 1)

            HStack(alignment: .top, spacing: 8) {
                CockpitMetricCell(label: "Dep", value: terminalGate(status.origin))
                CockpitMetricCell(label: "Seat", value: flight.seat ?? "—")
                CockpitMetricCell(label: "Arr", value: terminalGate(status.destination))
                CockpitMetricCell(label: "Bags", value: status.destination.baggageClaim ?? "—")
            }
        }
        .padding(14)
        .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
    }

    private func telemetryCard(_ flight: TrackedFlight, status: FlightStatus, now: Date) -> some View {
        let distance = status.origin.coordinate.flatMap { origin in
            status.destination.coordinate.map { "\(Int(Geo.distanceMiles(origin, $0).rounded()).formatted()) mi" }
        }
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                CockpitMetricCell(label: "Aircraft", value: status.aircraftType ?? "—")
                CockpitMetricCell(label: "Tail", value: status.registration ?? "—")
            }
            HStack(alignment: .top, spacing: 12) {
                CockpitMetricCell(label: "Confirmation", value: flight.confirmationCode ?? "—")
                CockpitMetricCell(label: "Status", value: status.times.gateDeparture.delay.label, monospaced: false)
            }
            if let position = status.position, status.phase(at: now) == .enRoute {
                HStack(alignment: .top, spacing: 12) {
                    CockpitMetricCell(label: "Altitude", value: position.altitudeFeet.map { "\($0.formatted()) ft" } ?? "—", monospaced: false)
                    CockpitMetricCell(label: "Ground Speed", value: position.groundspeedKnots.map { "\($0) kt" } ?? "—", monospaced: false)
                }
            } else if let distance {
                HStack(alignment: .top, spacing: 12) {
                    CockpitMetricCell(label: "Distance", value: distance, monospaced: false)
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
        }
        .padding(14)
        .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
    }

    private func mapModeToggle(airportCode: String) -> some View {
        HStack(spacing: 2) {
            modeButton(title: "Route", active: mapMode == .route) {
                withAnimation(.easeInOut(duration: 0.2)) { mapMode = .route }
            }
            modeButton(title: airportCode, active: mapMode == .airport) {
                withAnimation(.easeInOut(duration: 0.2)) { mapMode = .airport }
            }
        }
        .padding(3)
        .background(CockpitTheme.canvas.opacity(0.86), in: Capsule())
        .overlay(Capsule().stroke(CockpitTheme.hairline, lineWidth: 1))
    }

    private func modeButton(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(active ? CockpitTheme.canvas : CockpitTheme.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? CockpitTheme.accent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func notesCard(_ notes: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CockpitSectionHeader(title: "Notes")
            Text(notes)
                .font(.footnote)
                .foregroundStyle(CockpitTheme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.subtleHairline, lineWidth: 1))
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
                    if drawerDetent == .expanded {
                        drawerDetent = .medium
                    }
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

    private func terminalGate(_ endpoint: Endpoint) -> String {
        let parts = [endpoint.terminalKey.map { "T\($0)" }, endpoint.gate].compactMap { $0 }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func delayColor(_ delay: DelayStatus) -> Color {
        switch delay {
        case .onTime, .early: CockpitTheme.green
        case .delayed(let m) where m < 15: CockpitTheme.amber
        case .delayed: CockpitTheme.amber
        }
    }
}
