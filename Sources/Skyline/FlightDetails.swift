import SkylineCore
import SkylineKit
import SwiftUI

struct AircraftSection: View {
    let status: FlightStatus
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Aircraft").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text([status.aircraftType, status.registration].compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(CockpitTheme.muted)
                    .multilineTextAlignment(.trailing)
            }
            if let position = status.position, status.phase(at: now) == .enRoute {
                Label {
                    Text("Position reported \(position.timestamp.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
                } icon: {
                    Image(systemName: "location.fill").foregroundStyle(CockpitTheme.accent)
                }
                .font(.subheadline)
                .foregroundStyle(CockpitTheme.muted)
                .padding(.bottom, 6)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) { instruments(position) }
                    VStack(alignment: .leading, spacing: 12) { instruments(position) }
                }
            } else if let origin = status.origin.coordinate, let destination = status.destination.coordinate {
                let distance = Int(Geo.distanceMiles(origin, destination).rounded())
                LabeledContent("Distance", value: "\(distance.formatted()) mi")
            }
        }
    }

    @ViewBuilder
    private func instruments(_ position: AircraftPosition) -> some View {
        instrument("Altitude", position.altitudeFeet.map { "\($0.formatted()) ft" })
        instrument("Speed", position.groundspeedKnots.map { "\($0) kt" })
        instrument("Heading", position.heading.map { "\($0)°" })
    }

    private func instrument(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(CockpitTheme.muted)
            Text(value ?? "—").font(.title2.bold().monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct FlightSchedule: View {
    let flight: TrackedFlight
    let status: FlightStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Schedule").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            endpoint(status.origin, gate: status.times.gateDeparture, runway: status.times.takeoff, event: "Takeoff")
            endpoint(status.destination, gate: status.times.gateArrival, runway: status.times.landing, event: "Landing")
            if let seat = flight.seat { LabeledContent("Seat", value: seat) }
            if let code = flight.confirmationCode { LabeledContent("Confirmation", value: code) }
        }
        .font(.callout)
    }

    private func endpoint(_ airport: Endpoint, gate: EventTimes, runway: EventTimes, event: String) -> some View {
        let place = [airport.terminalKey.map { "Terminal \($0)" }, airport.gate.map { "Gate \($0)" }].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 6) {
            Text("\(airport.code) · \(airport.day(gate.best))").font(.headline)
            flightLine {
                Text(place.isEmpty ? "Gate" : place.joined(separator: " · "))
            } trailing: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { gateClocks(airport, gate) }
                    VStack(alignment: .leading, spacing: 3) { gateClocks(airport, gate) }
                }
                .layoutPriority(1)
            }
            .accessibilityElement(children: .combine)
            LabeledContent(event, value: airport.time(runway.best))
                .font(.subheadline)
                .foregroundStyle(CockpitTheme.muted)
        }
        .monospacedDigit()
    }

    @ViewBuilder
    private func gateClocks(_ airport: Endpoint, _ gate: EventTimes) -> some View {
        if gate.delay != .onTime {
            Text(airport.time(gate.scheduled)).strikethrough().foregroundStyle(CockpitTheme.muted)
        }
        Text(airport.time(gate.best)).bold().foregroundStyle(CockpitTheme.ink)
    }
}
