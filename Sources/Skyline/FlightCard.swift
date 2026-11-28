import SkylineCore
import SwiftUI

struct FlightCard: View {
    let flight: TrackedFlight
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(flight.displayIdent).font(.subheadline.weight(.semibold))
                Text(flight.airlineName).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if let phase = flight.phase(at: now) {
                    Image(systemName: phase.symbolName)
                        .foregroundStyle(phase.tint)
                        .accessibilityLabel(phase.label)
                }
            }
            if let status = flight.status {
                HStack(alignment: .firstTextBaseline) {
                    endpoint(status.origin, times: status.times.gateDeparture, alignment: .leading)
                    Spacer()
                    RouteProgress(progress: status.progress(at: now), tint: status.phase(at: now).tint)
                        .frame(maxWidth: 110)
                    Spacer()
                    endpoint(status.destination, times: status.times.gateArrival, alignment: .trailing)
                }
                HStack {
                    Text(flight.headline(at: now))
                    Spacer()
                    if let gate = status.origin.gate, !status.phase(at: now).isFinished, status.phase(at: now) != .enRoute {
                        Label("Gate \(gate)", systemImage: "door.left.hand.open")
                            .labelStyle(.titleOnly)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
                Text("\(flight.flightDate.description) · waiting for FlightAware")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func endpoint(_ endpoint: Endpoint, times: EventTimes, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(endpoint.code).font(.title2.weight(.bold)).monospaced()
            HStack(spacing: 4) {
                if times.delay != .onTime {
                    Text(endpoint.time(times.scheduled))
                        .strikethrough()
                        .foregroundStyle(.tertiary)
                }
                Text(endpoint.time(times.best))
                    .foregroundStyle(times.delay.tint)
            }
            .font(.caption.monospacedDigit())
        }
    }
}

struct RouteProgress: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary).frame(height: 3)
                Capsule().fill(tint).frame(width: max(width * progress, 0), height: 3)
                Image(systemName: "airplane")
                    .font(.caption)
                    .foregroundStyle(tint)
                    .offset(x: min(max(width * progress - 7, 0), width - 14))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("\(Int(progress * 100)) percent of the route flown")
    }
}
