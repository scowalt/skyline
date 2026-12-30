import SkylineCore
import SkylineKit
import SwiftUI
import WidgetKit

struct UpNextEntry: TimelineEntry {
    let date: Date
    let flight: TrackedFlight?
    let isConfigured: Bool
}

struct UpNextProvider: TimelineProvider {
    func placeholder(in context: Context) -> UpNextEntry {
        let now = Date.now
        return UpNextEntry(date: now, flight: SampleFlights.all(now: now).first, isConfigured: true)
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (UpNextEntry) -> Void) {
        Task {
            let (flights, configured) = await Self.load(preview: context.isPreview)
            let now = Date.now
            completion(UpNextEntry(date: now, flight: UpNext.flight(in: flights, at: now), isConfigured: configured))
        }
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<UpNextEntry>) -> Void) {
        Task {
            let (flights, configured) = await Self.load(preview: false)
            let now = Date.now
            let dates = UpNext.entryDates(for: flights, from: now)
            let entries = dates.map { UpNextEntry(date: $0, flight: UpNext.flight(in: flights, at: $0), isConfigured: configured) }
            let active = flights.contains { $0.phase(at: now)?.isInProgress == true }
            let refresh = now.addingTimeInterval(active ? 15 * 60 : 60 * 60)
            completion(Timeline(entries: entries, policy: .after(refresh)))
        }
    }

    private static func load(preview: Bool) async -> ([TrackedFlight], Bool) {
        if preview || Preferences().usesDemoData {
            return (SampleFlights.all(now: .now), true)
        }
        let configured = KeychainVault().serverConfig != nil
        let snapshot = await LiveFlightService.refreshIfStale(maxAge: 10 * 60, writer: .widget)
        return (snapshot?.flights ?? [], configured)
    }
}

struct UpNextWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UpNextWidget", provider: UpNextProvider()) { entry in
            UpNextWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Flight")
        .description("Your active or next tracked flight.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular])
    }
}

struct UpNextWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UpNextEntry

    var body: some View {
        Group {
            if let flight = entry.flight, let status = flight.status {
                switch family {
                case .accessoryInline: InlineFlightView(flight: flight, status: status, now: entry.date)
                case .accessoryRectangular: RectangularFlightView(flight: flight, status: status, now: entry.date)
                case .systemMedium: MediumFlightView(flight: flight, status: status, now: entry.date)
                default: SmallFlightView(flight: flight, status: status, now: entry.date)
                }
            } else {
                EmptyFlightView(family: family, message: emptyMessage(entry.flight))
            }
        }
        .containerBackground(FlightColors.sheet, for: .widget)
        .widgetURL(entry.flight.flatMap { URL(string: "skyline://flight/\($0.id.rawValue)") })
    }

    private func emptyMessage(_ flight: TrackedFlight?) -> String {
        if let flight { return "\(flight.displayIdent) not published yet" }
        return entry.isConfigured ? "No upcoming flights" : "Open Skyline to connect"
    }
}

private struct EmptyFlightView: View {
    let family: WidgetFamily
    let message: String

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(message, systemImage: "airplane")
        default:
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "airplane").font(.title3)
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

private struct InlineFlightView: View {
    let flight: TrackedFlight
    let status: FlightStatus
    let now: Date

    var body: some View {
        let phase = status.phase(at: now)
        switch phase {
        case .scheduled:
            Label("\(flight.displayIdent) boards \(status.boardingClock)", systemImage: "figure.walk")
        case .boarding:
            Label("\(flight.displayIdent) \(status.origin.code) \(status.origin.time(status.departure))", systemImage: "airplane.departure")
        case .taxiing, .enRoute, .diverted:
            Label("\(flight.displayIdent) lands \(status.destination.time(status.arrival))", systemImage: "airplane")
        case .landed, .arrived:
            Label("\(flight.displayIdent) \(phase.label)\(status.destination.baggageClaim.map { " · bags \($0)" } ?? "")", systemImage: "airplane.arrival")
        case .cancelled:
            Label("\(flight.displayIdent) cancelled", systemImage: "xmark.octagon")
        }
    }
}

private struct RectangularFlightView: View {
    let flight: TrackedFlight
    let status: FlightStatus
    let now: Date

    var body: some View {
        let phase = status.phase(at: now)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: phase.symbolName)
                Text(flight.displayIdent).font(.headline)
                Text("\(status.origin.code)→\(status.destination.code)").font(.caption).monospaced()
            }
            Text(headline(phase)).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
            if phase.isInProgress, phase != .boarding {
                ProgressView(value: status.progress(at: now))
            } else {
                Text(detail(phase)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .widgetAccentable()
    }

    /// Boarding names the posted time, because "Boarding due · departs in 36m" is wider than this widget.
    private func headline(_ phase: FlightPhase) -> String {
        guard phase == .boarding else { return flight.headline(at: now) }
        return Boarding.overdueLabel(plane: flight.inboundAssessment(at: now)?.readiness, time: status.boardingClock)
    }

    private func detail(_ phase: FlightPhase) -> String {
        let gate = status.origin.gate.map { "Gate \($0)" } ?? "Gate TBA"
        if phase == .scheduled { return "\(gate) · boards \(status.boardingClock)" }
        return "\(gate) · \(status.origin.time(status.departure)) · \(status.times.gateDeparture.delay.label)"
    }
}

private struct SmallFlightView: View {
    let flight: TrackedFlight
    let status: FlightStatus
    let now: Date

    var body: some View {
        let phase = status.phase(at: now)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(flight.displayIdent).font(.caption.weight(.semibold))
                Spacer()
                Image(systemName: phase.symbolName).foregroundStyle(phase.tint)
            }
            HStack(spacing: 4) {
                Text(status.origin.code)
                Image(systemName: "arrow.right").font(.caption)
                Text(status.destination.code)
            }
            .font(.title2.weight(.bold).monospaced())
            .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Text(flight.headline(at: now)).font(.caption).lineLimit(2)
            BigTime(status: status, phase: phase)
        }
    }
}

private struct BigTime: View {
    let status: FlightStatus
    let phase: FlightPhase

    var body: some View {
        let arriving = phase == .taxiing || phase == .enRoute || phase == .diverted || phase == .landed || phase == .arrived
        let endpoint = arriving ? status.destination : status.origin
        let times = arriving ? status.times.gateArrival : status.times.gateDeparture
        let beforeBoarding = phase == .scheduled
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(beforeBoarding ? status.boardingClock : endpoint.time(times.best))
                .font(.headline.monospacedDigit())
                .foregroundStyle(beforeBoarding ? Color.primary : times.delay.tint)
            if let gate = endpoint.gate {
                Text(gate).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        if beforeBoarding {
            Text("Departs \(endpoint.time(times.best))").font(.caption2.monospacedDigit()).foregroundStyle(times.delay == .onTime ? Color.secondary : times.delay.tint)
        }
    }
}

private struct MediumFlightView: View {
    let flight: TrackedFlight
    let status: FlightStatus
    let now: Date

    var body: some View {
        let phase = status.phase(at: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(phase.label, systemImage: phase.symbolName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(phase.tint)
                Spacer()
                Text("\(flight.displayIdent) · \(status.airlineName)").font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                EndpointColumn(endpoint: status.origin, times: status.times.gateDeparture, alignment: .leading)
                Spacer()
                VStack(spacing: 2) {
                    Image(systemName: "airplane").foregroundStyle(phase.tint)
                    ProgressView(value: status.progress(at: now)).frame(width: 70).tint(phase.tint)
                }
                .padding(.top, 8)
                Spacer()
                EndpointColumn(endpoint: status.destination, times: status.times.gateArrival, alignment: .trailing)
            }
            Text(phase == .scheduled ? "Boards \(status.boardingClock) · in \(DurationText.compact(status.boarding.start.timeIntervalSince(now)))" : flight.headline(at: now))
                .font(.footnote.weight(.medium))
                .lineLimit(1)
        }
    }
}

private struct EndpointColumn: View {
    let endpoint: Endpoint
    let times: EventTimes
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(endpoint.code).font(.title2.weight(.bold).monospaced())
            Text(endpoint.time(times.best)).font(.subheadline.monospacedDigit()).foregroundStyle(times.delay.tint)
            Text([endpoint.terminal.map { "T\($0)" }, endpoint.gate.map { "Gate \($0)" }].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}
