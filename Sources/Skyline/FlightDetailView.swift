import SkylineCore
import SwiftUI

struct FlightDetailView: View {
    let model: AppModel
    let id: FlightID
    @Environment(\.dismiss) private var dismiss
    @State private var isConfirmingDelete = false

    var body: some View {
        if let flight = model.flight(id) {
            content(flight)
        } else {
            ContentUnavailableView("Flight Removed", systemImage: "airplane")
        }
    }

    private func content(_ flight: TrackedFlight) -> some View {
        let now = model.now
        return List {
            if let status = flight.status {
                Section {
                    RouteMapView(status: status, now: now)
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    header(flight, status: status, now: now)
                    TimesRow(title: "Departure", endpoint: status.origin, gateTimes: status.times.gateDeparture, runwayTimes: status.times.takeoff, runwayLabel: "Takeoff")
                    TimesRow(title: "Arrival", endpoint: status.destination, gateTimes: status.times.gateArrival, runwayTimes: status.times.landing, runwayLabel: "Landing")
                }
                Section {
                    GateGrid(status: status)
                }
                if let inbound = flight.inboundAssessment(at: now) {
                    Section {
                        InboundCard(assessment: inbound, departure: status.origin)
                    } header: {
                        Text("Where's my plane")
                    }
                } else if status.inboundFAFlightID != nil {
                    Section("Where's my plane") {
                        Text("Skyline starts tracking the inbound aircraft 3 hours before departure.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Aircraft") {
                    LabeledContent("Type", value: status.aircraftType ?? "—")
                    LabeledContent("Tail", value: status.registration ?? "—")
                    if let origin = status.origin.coordinate, let destination = status.destination.coordinate {
                        LabeledContent("Distance", value: "\(Int(Geo.distanceMiles(origin, destination).rounded()).formatted()) mi")
                    }
                    if let position = status.position, status.phase(at: now) == .enRoute {
                        LabeledContent("Altitude", value: position.altitudeFeet.map { "\($0.formatted()) ft" } ?? "—")
                        LabeledContent("Ground speed", value: position.groundspeedKnots.map { "\($0) kt" } ?? "—")
                    }
                }
            } else {
                Section {
                    Label("FlightAware hasn't published \(flight.displayIdent) on \(flight.flightDate.description) yet. Skyline checks again every few hours.", systemImage: "clock.arrow.circlepath")
                        .font(.footnote)
                }
            }
            booking(flight)
            Section {
                Button("Stop Tracking", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
            }
        }
        .navigationTitle(flight.displayIdent)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.refresh() }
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
        let phase = status.phase(at: now)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(phase.label, systemImage: phase.symbolName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(phase.tint)
                Spacer()
                Text(status.times.gateDeparture.delay.label)
                    .font(.subheadline)
                    .foregroundStyle(status.times.gateDeparture.delay.tint)
            }
            Text(flight.headline(at: now))
                .font(.title3.weight(.semibold))
            Text("\(status.airlineName) · \(status.origin.displayCity) to \(status.destination.displayCity) · \(status.origin.day(status.departure))")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if phase == .enRoute || phase == .diverted {
                RouteProgress(progress: status.progress(at: now), tint: phase.tint)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func booking(_ flight: TrackedFlight) -> some View {
        if flight.seat != nil || flight.confirmationCode != nil || flight.notes != nil {
            Section("Booking") {
                if let seat = flight.seat { LabeledContent("Seat", value: seat) }
                if let code = flight.confirmationCode {
                    LabeledContent("Confirmation") {
                        Text(code).monospaced().textSelection(.enabled)
                    }
                }
                if let notes = flight.notes { Text(notes).font(.footnote) }
            }
        }
    }
}

struct TimesRow: View {
    let title: String
    let endpoint: Endpoint
    let gateTimes: EventTimes
    let runwayTimes: EventTimes
    let runwayLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(endpoint.code).font(.headline).monospaced()
                Text(endpoint.name ?? endpoint.displayCity).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(title).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(endpoint.time(gateTimes.best))
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(gateTimes.delay.tint)
                if gateTimes.delay != .onTime {
                    Text(endpoint.time(gateTimes.scheduled))
                        .font(.subheadline.monospacedDigit())
                        .strikethrough()
                        .foregroundStyle(.tertiary)
                }
                Text(gateTimes.actual == nil ? (gateTimes.estimated == nil ? "scheduled" : "estimated") : "actual")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(runwayLabel).font(.caption2).foregroundStyle(.secondary)
                    Text(endpoint.time(runwayTimes.best)).font(.caption.monospacedDigit())
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct GateGrid: View {
    let status: FlightStatus

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Text("")
                header("Terminal")
                header("Gate")
                header("Bags")
            }
            GridRow {
                Text(status.origin.code).font(.headline).monospaced()
                value(status.origin.terminal)
                value(status.origin.gate)
                Text("")
            }
            GridRow {
                Text(status.destination.code).font(.headline).monospaced()
                value(status.destination.terminal)
                value(status.destination.gate)
                value(status.destination.baggageClaim)
            }
        }
        .padding(.vertical, 4)
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.caption).foregroundStyle(.secondary)
    }

    private func value(_ text: String?) -> some View {
        Text(text ?? "—").font(.title3.weight(.semibold).monospacedDigit())
    }
}
