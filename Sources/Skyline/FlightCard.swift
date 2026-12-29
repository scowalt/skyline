import SkylineCore
import SwiftUI

struct FlightHeroCard: View {
    let flight: TrackedFlight
    let now: Date
    let inbound: InboundReport?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                AirlineLogo(code: flight.airlineCode, size: 22)
                if let status = flight.status {
                    Text((flight.movedLabel.map { [flight.displayIdent, $0] } ?? [flight.displayIdent, flight.airlineName, status.aircraftType]).compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12))
                        .foregroundStyle(CockpitTheme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(flight.headline(at: now))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(headlineTint)
                    .lineLimit(1)
                    .layoutPriority(1)
            }

            if let status = flight.status {
                HStack(alignment: .center, spacing: 10) {
                    endpoint(status.origin, times: status.times.gateDeparture, alignment: .leading, boarding: status.phase(at: now) == .scheduled ? status.boardingClock : nil)
                    RouteProgress(progress: status.progress(at: now), tint: progressTint(for: status))
                    endpoint(status.destination, times: status.times.gateArrival, alignment: .trailing)
                }

                if let inbound {
                    inbound.caption(includingFlight: true)
                }

                Rectangle()
                    .fill(CockpitTheme.subtleHairline)
                    .frame(height: 1)

                HStack(spacing: 8) {
                    CockpitMetricCell(label: "Dep Gate", value: status.origin.gate ?? "—")
                    CockpitMetricCell(label: "Seat", value: flight.seat ?? "—")
                    CockpitMetricCell(label: "Arr Gate", value: status.destination.gate ?? "—")
                    CockpitMetricCell(label: "Bags", value: status.destination.baggageClaim ?? "—")
                }
            } else {
                Text("\(flight.flightDate.description) · waiting for the airline")
                    .font(.footnote)
                    .foregroundStyle(CockpitTheme.muted)
            }
        }
        .padding(14)
        .background(CockpitTheme.elevated, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(CockpitTheme.hairline, lineWidth: 1)
        )
    }

    private var headlineTint: Color {
        guard let status = flight.status else { return CockpitTheme.muted }
        let delay = status.phase(at: now) == .enRoute ? status.times.gateArrival.delay : status.times.gateDeparture.delay
        switch delay {
        case .early, .onTime: return CockpitTheme.green
        case .delayed(let m) where m < 15: return CockpitTheme.amber
        case .delayed: return CockpitTheme.red
        }
    }

    private func progressTint(for status: FlightStatus) -> Color {
        switch status.phase(at: now) {
        case .enRoute: CockpitTheme.accent
        case .boarding, .taxiing: CockpitTheme.amber
        case .landed, .arrived: CockpitTheme.green
        case .cancelled, .diverted: CockpitTheme.red
        case .scheduled: CockpitTheme.muted
        }
    }

    /// Before boarding the origin leads with `boarding` and moves departure to a small line under it.
    private func endpoint(_ endpoint: Endpoint, times: EventTimes, alignment: HorizontalAlignment, boarding: String? = nil) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(endpoint.code)
                .font(.system(size: 28, weight: .heavy, design: .monospaced))
                .foregroundStyle(CockpitTheme.ink)
            if let city = endpoint.city {
                Text(city)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(CockpitTheme.ink.opacity(0.8))
                    .lineLimit(1)
            }
            if let boarding {
                HStack(spacing: 4) {
                    Text("boards")
                        .foregroundStyle(CockpitTheme.dim)
                    Text(boarding)
                        .foregroundStyle(CockpitTheme.ink)
                }
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                HStack(spacing: 4) {
                    Text("dep")
                        .foregroundStyle(CockpitTheme.dim)
                    eventTimes(endpoint, times)
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
            } else {
                eventTimes(endpoint, times)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        // Centre on the rows the destination also has, so the codes and the route line stay level.
        .alignmentGuide(VerticalAlignment.center) { d in
            boarding == nil ? d[VerticalAlignment.center] : (d.height - 16) / 2
        }
    }

    private func eventTimes(_ endpoint: Endpoint, _ times: EventTimes) -> some View {
        HStack(spacing: 4) {
            if times.delay != .onTime {
                Text(endpoint.time(times.scheduled))
                    .strikethrough()
                    .foregroundStyle(CockpitTheme.dim)
            }
            Text(endpoint.time(times.best))
                .foregroundStyle(delayColor(times.delay))
        }
    }

    private func delayColor(_ delay: DelayStatus) -> Color {
        switch delay {
        case .onTime, .early: CockpitTheme.green
        case .delayed(let m) where m < 15: CockpitTheme.amber
        case .delayed: CockpitTheme.red
        }
    }
}

struct FlightRowCard: View {
    let flight: TrackedFlight
    let now: Date
    var dimmed = false

    var body: some View {
        HStack(spacing: 12) {
            AirlineLogo(code: flight.airlineCode, size: 30)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let status = flight.status {
                        Text("\(status.origin.code) → \(status.destination.code)")
                            .font(.system(size: 17, weight: .heavy, design: .monospaced))
                            .foregroundStyle(CockpitTheme.ink)
                    } else {
                        Text(flight.displayIdent)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(CockpitTheme.ink)
                    }
                    if let phase = flight.phase(at: now) {
                        Image(systemName: phase.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(phaseColor(phase))
                            .accessibilityLabel(phase.label)
                    }
                }
                Text(subtitle)
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(CockpitTheme.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let status = flight.status, status.phase(at: now) == .scheduled {
                let departure = status.times.gateDeparture
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("Boards")
                            .font(.system(size: 11))
                            .foregroundStyle(CockpitTheme.dim)
                        Text(status.boardingClock)
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(CockpitTheme.ink)
                    }
                    HStack(spacing: 0) {
                        Text("\(status.origin.weekday(status.departure)) · dep ")
                            .foregroundStyle(CockpitTheme.dim)
                        Text(status.origin.time(departure.best))
                            .foregroundStyle(departureTint(departure.delay))
                    }
                    .font(.system(size: 11).monospacedDigit())
                }
            } else if let status = flight.status {
                let times = status.phase(at: now).isFinished ? status.times.gateArrival : status.times.gateDeparture
                let endpoint = status.phase(at: now).isFinished ? status.destination : status.origin
                VStack(alignment: .trailing, spacing: 2) {
                    Text(endpoint.time(times.best))
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(timeColor(times.delay, finished: status.phase(at: now).isFinished))
                    if times.delay != .onTime {
                        Text(endpoint.time(times.scheduled))
                            .font(.system(size: 11).monospacedDigit())
                            .strikethrough()
                            .foregroundStyle(CockpitTheme.dim)
                    } else {
                        Text(status.origin.day(status.departure))
                            .font(.system(size: 11))
                            .foregroundStyle(CockpitTheme.dim)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(CockpitTheme.subtleHairline, lineWidth: 1)
        )
        .opacity(dimmed ? 0.65 : 1)
    }

    private var subtitle: String {
        guard let status = flight.status else {
            return "\(flight.flightDate.description) · waiting for airline"
        }
        var parts: [String] = [flight.displayIdent]
        if let moved = flight.movedLabel { parts.append(moved) }
        if let city = status.destination.city { parts.insert(city, at: 0) }
        if status.phase(at: now).isFinished {
            parts.append(status.phase(at: now).label)
            if let gate = status.destination.gate { parts.append("Gate \(gate)") }
        } else {
            if let gate = status.origin.gate { parts.append("Gate \(gate)") }
            if let inbound = flight.inboundAssessment(at: now), case .likelyDelay(let minutes) = inbound.readiness.verdict {
                parts.append("Inbound +\(minutes)m")
            }
            if let seat = flight.seat { parts.append("Seat \(seat)") }
        }
        return parts.joined(separator: " · ")
    }

    private func phaseColor(_ phase: FlightPhase) -> Color {
        switch phase {
        case .enRoute: CockpitTheme.accent
        case .boarding, .taxiing: CockpitTheme.amber
        case .landed, .arrived: CockpitTheme.green
        case .cancelled, .diverted: CockpitTheme.red
        case .scheduled: CockpitTheme.muted
        }
    }

    private func departureTint(_ delay: DelayStatus) -> Color {
        if case .delayed = delay { CockpitTheme.amber } else { CockpitTheme.dim }
    }

    private func timeColor(_ delay: DelayStatus, finished: Bool) -> Color {
        if finished { return CockpitTheme.ink }
        switch delay {
        case .onTime, .early: return CockpitTheme.ink
        case .delayed(let m) where m < 15: return CockpitTheme.amber
        case .delayed: return CockpitTheme.amber
        }
    }
}

struct RouteProgress: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let clamped = min(max(progress, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14)).frame(height: 3)
                Capsule().fill(tint).frame(width: max(width * clamped, 0), height: 3)
                Image(systemName: "airplane")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
                    .offset(x: min(max(width * clamped - 7, 0), max(width - 14, 0)))
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityLabel("\(Int(progress * 100)) percent of the route flown")
    }
}

struct AirlineLogo: View {
    let code: String?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFit().padding(size * 0.12)
            } else {
                Text(code ?? "")
                    .font(.system(size: size * 0.36, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.black.opacity(0.6))
            }
        }
        .frame(width: size, height: size)
        .background(Color.white, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
        .accessibilityHidden(true)
    }

    private var url: URL? {
        code.flatMap { URL(string: "https://www.gstatic.com/flights/airline_logos/70px/\($0.uppercased()).png") }
    }
}
