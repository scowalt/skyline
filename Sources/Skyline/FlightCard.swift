import SkylineCore
import SwiftUI

struct FlightSummary: View {
    enum Context { case home, detail }

    let flight: TrackedFlight
    let now: Date
    let context: Context
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .largeTitle) private var citySize: CGFloat = 40

    var body: some View {
        let presentation = FlightSummaryPresentation(flight: flight, now: now, locale: locale)
        VStack(alignment: .leading, spacing: 0) {
            header(presentation)
            Rectangle()
                .fill(CockpitTheme.hairline)
                .frame(height: 1)
                .padding(.top, 16)
            flightLine {
                Text(presentation.event.label)
            } trailing: {
                if let clock = presentation.event.clock {
                    Text(clock).strikethrough(flight.status?.cancelled == true)
                }
            }
            .font(.title3.weight(.semibold))
            .foregroundStyle(presentation.event.isWarning ? CockpitTheme.red : CockpitTheme.accent)
            .padding(.top, 13)
            .accessibilityElement(children: .combine)
            if !presentation.metrics.isEmpty {
                FlightMetrics(metrics: presentation.metrics)
                    .padding(.top, 17)
            }
        }
        .foregroundStyle(CockpitTheme.ink)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .contentShape(Rectangle())
    }

    private func header(_ presentation: FlightSummaryPresentation) -> some View {
        let title = Text(flight.status?.destination.displayCity ?? flight.displayIdent)
            .font(.system(size: citySize, weight: .bold))
            .tracking(-1)
            .accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 5) {
            if context == .home {
                HStack {
                    title
                    Spacer(minLength: 8)
                    FlightDisclosure()
                }
                flightLine {
                    HStack(spacing: 8) {
                        AirlineLogo(code: flight.airlineCode, size: 21)
                        if let status = flight.status {
                            Text("\(flight.displayIdent)  ·  \(status.origin.code) to \(status.destination.code)")
                        } else {
                            Text(flight.airlineName)
                        }
                    }
                    .font(.callout.weight(.medium))
                    .foregroundStyle(CockpitTheme.muted)
                } trailing: {
                    if let delay = presentation.delay {
                        delayText(delay)
                    }
                }
            } else {
                flightLine {
                    title
                } trailing: {
                    if let delay = presentation.delay {
                        delayText(delay)
                    }
                }
                if let status = flight.status {
                    Text("\(status.origin.displayCity) to \(status.destination.code)  ·  \(airlineTitle)")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(CockpitTheme.muted)
                }
            }
            if flight.status == nil {
                Text(presentation.rowDetails)
                    .font(.callout)
                    .foregroundStyle(CockpitTheme.muted)
            }
            if let moved = flight.movedLabel {
                Label(moved, systemImage: "arrow.triangle.swap")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(CockpitTheme.amber)
            }
        }
    }

    private func delayText(_ delay: DelayStatus) -> some View {
        Text(delay.summaryLabel)
            .font(context == .home ? .subheadline.weight(.semibold) : .callout.weight(.semibold))
            .foregroundStyle(delay.summaryColor)
    }

    private var airlineTitle: String {
        switch flight.airlineCode {
        case "DL": "Delta Air Lines"
        case "AA", "UA", "WN": "\(flight.airlineName) Airlines"
        default: flight.airlineName
        }
    }
}

private struct FlightMetrics: View {
    let metrics: [FlightSummaryPresentation.Metric]
    @ScaledMetric(relativeTo: .title2) private var valueSize: CGFloat = 26

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(metrics.indices, id: \.self) { index in
                    if index > 0 { Spacer(minLength: 12) }
                    cell(metrics[index])
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 12) {
                GridRow {
                    ForEach(metrics.prefix(2), id: \.label) { cell($0) }
                }
                GridRow {
                    ForEach(metrics.dropFirst(2), id: \.label) { cell($0) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(metrics, id: \.label) { cell($0) }
            }
        }
    }

    private func cell(_ metric: FlightSummaryPresentation.Metric) -> some View {
        var value = metric.value
        if metrics.count == 4 {
            for (field, range) in value.runs[\.dateField] where field == .amPM {
                value[range].font = .footnote.weight(.semibold)
            }
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(metric.label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(CockpitTheme.muted)
            Text(value)
                .font(.system(size: valueSize, weight: .semibold))
                .tracking(-0.5)
        }
        .accessibilityElement(children: .combine)
    }
}

struct FlightRowCard: View {
    let flight: TrackedFlight
    let now: Date
    var dimmed = false
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .headline) private var citySize: CGFloat = 19

    var body: some View {
        let presentation = FlightSummaryPresentation(flight: flight, now: now, locale: locale)
        HStack(alignment: .top, spacing: 12) {
            AirlineLogo(code: flight.airlineCode, size: 30)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                flightLine {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(flight.status?.destination.displayCity ?? flight.displayIdent)
                            .font(.system(size: citySize, weight: .bold))
                            .foregroundStyle(CockpitTheme.ink)
                        if let status = flight.status {
                            Text("\(status.origin.code) to \(status.destination.code)  ·  \(flight.displayIdent)")
                        } else {
                            Text(flight.airlineName)
                        }
                    }
                } trailing: {
                    VStack(alignment: .trailing, spacing: 3) {
                        if let clock = presentation.event.clock {
                            Text(clock)
                                .font(.callout.weight(.bold))
                                .strikethrough(flight.status?.cancelled == true)
                                .foregroundStyle(CockpitTheme.ink)
                        }
                        Text(presentation.event.rowLabel)
                            .foregroundStyle(presentation.event.isWarning ? CockpitTheme.red : CockpitTheme.muted)
                    }
                }
                flightLine {
                    Text(presentation.rowDetails)
                } trailing: {
                    if let delay = presentation.delay, delay != .onTime {
                        Text(delay.summaryLabel).foregroundStyle(delay.summaryColor)
                    }
                }
                if let risk = presentation.inboundRisk {
                    Label(risk, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(CockpitTheme.red)
                }
                if let moved = flight.movedLabel {
                    Label(moved, systemImage: "arrow.triangle.swap")
                        .foregroundStyle(CockpitTheme.amber)
                }
            }
            FlightDisclosure().padding(.top, 13)
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(CockpitTheme.muted)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .opacity(dimmed && !presentation.event.isWarning ? 0.8 : 1)
        .contentShape(Rectangle())
    }
}

private func flightLine<Leading: View, Trailing: View>(
    @ViewBuilder _ leading: () -> Leading,
    @ViewBuilder trailing: () -> Trailing
) -> some View {
    ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            leading()
            Spacer(minLength: 10)
            trailing()
        }
        VStack(alignment: .leading, spacing: 3) {
            leading()
            trailing()
        }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
}

private struct FlightDisclosure: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(CockpitTheme.muted)
            .accessibilityHidden(true)
    }
}

private extension DelayStatus {
    var summaryLabel: String {
        switch self {
        case .early(let minutes) where minutes < 60: "\(minutes) min early"
        case .delayed(let minutes) where minutes < 60: "\(minutes) min late"
        default: label
        }
    }

    var summaryColor: Color {
        switch self {
        case .onTime, .early: CockpitTheme.green
        case .delayed(let minutes) where minutes < 15: CockpitTheme.amber
        case .delayed: CockpitTheme.red
        }
    }
}

struct FlightHeroCard: View {
    let flight: TrackedFlight
    let now: Date

    var body: some View {
        FlightSummary(flight: flight, now: now, context: .home)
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
                Capsule().fill(CockpitTheme.hairline).frame(height: 3)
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
                image.resizable().scaledToFit()
            } else {
                Text(code ?? "")
                    .font(.system(size: size * 0.36, weight: .bold))
                    .foregroundStyle(CockpitTheme.muted)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
        .accessibilityHidden(true)
    }

    private var url: URL? {
        code.flatMap { URL(string: "https://www.gstatic.com/flights/airline_logos/70px/\($0.uppercased()).png") }
    }
}
