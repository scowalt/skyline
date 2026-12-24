import ActivityKit
import SkylineCore
import SkylineKit
import SwiftUI
import WidgetKit

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { context in
            LockScreenActivityView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(red: 0.11, green: 0.11, blue: 0.12))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(URL(string: "skyline://flight/\(context.attributes.flightID)"))
        } dynamicIsland: { context in
            let state = context.state
            let ident = FlightIdent(context.attributes.ident)?.display ?? context.attributes.ident
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading) {
                        Text(context.attributes.originCode).font(.title2.weight(.bold).monospaced())
                        Text(context.attributes.originTime(state.departureDate)).font(.caption).foregroundStyle(state.departureDelay.tint)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing) {
                        Text(context.attributes.destinationCode).font(.title2.weight(.bold).monospaced())
                        Text(context.attributes.destinationTime(state.arrivalDate)).font(.caption).foregroundStyle(state.arrivalDelay.tint)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Label(ident, systemImage: state.phase.symbolName).font(.caption.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ActivityProgress(state: state)
                        ActivityStatusLine(attributes: context.attributes, state: state)
                            .font(.caption)
                    }
                }
            } compactLeading: {
                HStack(spacing: 2) {
                    Image(systemName: state.phase.symbolName).foregroundStyle(state.phase.tint)
                    Text(compactLeading(state, attributes: context.attributes)).font(.caption2.weight(.semibold).monospaced())
                }
            } compactTrailing: {
                CompactCountdown(attributes: context.attributes, state: state)
                    .font(.caption2.monospacedDigit())
                    .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: state.phase.symbolName).foregroundStyle(state.phase.tint)
            }
            .keylineTint(state.phase.tint)
            .widgetURL(URL(string: "skyline://flight/\(context.attributes.flightID)"))
        }
    }

    private func compactLeading(_ state: FlightActivityContent, attributes: FlightActivityAttributes) -> String {
        switch state.phase {
        case .scheduled, .boarding, .cancelled: state.departureGate ?? attributes.originCode
        case .landed, .arrived: state.baggageClaim.map { "🧳\($0)" } ?? state.arrivalGate ?? attributes.destinationCode
        default: attributes.destinationCode
        }
    }
}

private struct CompactCountdown: View {
    let attributes: FlightActivityAttributes
    let state: FlightActivityContent

    var body: some View {
        switch state.phase {
        case .scheduled:
            Text(timerInterval: Date.now...max(state.boarding.start, .now), countsDown: true).multilineTextAlignment(.trailing)
        case .boarding:
            Text(timerInterval: Date.now...max(state.departureDate, .now), countsDown: true).multilineTextAlignment(.trailing)
        case .taxiing, .enRoute, .diverted:
            Text(timerInterval: Date.now...max(state.arrivalDate, .now), countsDown: true).multilineTextAlignment(.trailing)
        case .landed, .arrived:
            Text(attributes.destinationTime(state.arrivalDate))
        case .cancelled:
            Text("CXL")
        }
    }
}

private struct ActivityProgress: View {
    let state: FlightActivityContent

    var body: some View {
        ProgressView(timerInterval: state.departureDate...max(state.arrivalDate, state.departureDate.addingTimeInterval(60)), countsDown: false) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .tint(state.phase.tint)
    }
}

private struct ActivityStatusLine: View {
    let attributes: FlightActivityAttributes
    let state: FlightActivityContent

    var body: some View {
        let postedBoarding = (state.boarding.isApproximate ? "~" : "") + attributes.originTime(state.boarding.start)
        switch state.phase {
        case .scheduled:
            HStack {
                Text("Boards \(postedBoarding) · in \(Text(timerInterval: Date.now...max(state.boarding.start, .now), countsDown: true))")
                Spacer()
                Text(state.departureGate.map { "Gate \($0)" } ?? "Gate TBA").bold()
            }
        case .boarding:
            HStack {
                Text("\(Boarding.overdueLabel(plane: state.inboundReadiness, time: postedBoarding)) · departs \(attributes.originTime(state.departureDate))")
                Spacer()
                Text(state.departureGate.map { "Gate \($0)" } ?? "Gate TBA").bold()
            }
        case .taxiing, .enRoute, .diverted:
            HStack {
                Text(state.phase.label)
                Spacer()
                Text("ETA \(attributes.destinationTime(state.arrivalDate))").bold()
            }
        case .landed, .arrived:
            HStack {
                Text(state.phase.label)
                Spacer()
                if let claim = state.baggageClaim { Text("Bags \(claim)").bold() } else if let gate = state.arrivalGate { Text("Gate \(gate)").bold() }
            }
        case .cancelled:
            Text("Flight cancelled").foregroundStyle(.red)
        }
    }
}

struct LockScreenActivityView: View {
    let attributes: FlightActivityAttributes
    let state: FlightActivityContent
    let isStale: Bool

    var body: some View {
        let ident = FlightIdent(attributes.ident)?.display ?? attributes.ident
        let presentation = LockScreenPresentation(
            content: state,
            ident: attributes.ident,
            scheduledDepartureTime: attributes.originTime(state.scheduledDepartureDate),
            departureTime: attributes.originTime(state.departureDate),
            arrivalTime: attributes.destinationTime(state.arrivalDate),
            boardingTime: attributes.originTime(state.boarding.start)
        )

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(ident, systemImage: "airplane")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text(attributes.originCode)
                            .font(.caption.weight(.bold).monospaced())
                        ActivityProgress(state: state)
                        Text(attributes.destinationCode)
                            .font(.caption.weight(.bold).monospaced())
                    }
                    .frame(width: 132)
                }

                HStack(alignment: .bottom, spacing: 0) {
                    metricColumn(presentation.left, alignment: .leading)
                    Spacer(minLength: 12)
                    metricColumn(presentation.right, alignment: .trailing)
                        .layoutPriority(1)
                }

                if isStale {
                    Text("Updated \(state.updatedDate, style: .relative) ago")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let inbound = presentation.inbound {
                    Label(inbound.headline, systemImage: inbound.symbolName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(inboundTint(inbound.verdict))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, 12)

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: bannerSymbolName(presentation.bannerSymbol))
                        .font(.subheadline.weight(.semibold))
                    Text(presentation.bannerLeading)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .truncationMode(.head) // the seat is last, so cut anything else first
                }
                Spacer(minLength: 6)
                if let status = presentation.bannerStatus {
                    HStack(spacing: 6) {
                        if let symbol = bannerDirectionSymbol(presentation.bannerDirection) {
                            Image(systemName: symbol)
                        }
                        Text(status)
                    }
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(bannerColor(presentation.bannerTone))
        }
    }

    private func metricColumn(_ metric: LockScreenPresentation.Metric, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(metric.label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            metricValue(metric.value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    @ViewBuilder
    private func metricValue(_ value: LockScreenPresentation.Metric.Value) -> some View {
        switch value {
        case .text(let text):
            Text(text)
        case .countdown(let target, let prefix):
            let now = Date.now
            let range = now...max(target, now)
            if let prefix {
                Text("\(Text(prefix).font(.callout.weight(.semibold)).foregroundStyle(.secondary))\(Text(timerInterval: range, countsDown: true))")
            } else {
                Text(timerInterval: range, countsDown: true)
            }
        }
    }

    private func bannerSymbolName(_ symbol: LockScreenPresentation.BannerSymbol) -> String {
        switch symbol {
        case .walk: "figure.walk"
        case .waiting: "clock"
        case .arrival: "airplane.arrival"
        case .baggage: "suitcase.rolling"
        case .cancelled: "xmark.octagon"
        }
    }

    private func inboundTint(_ verdict: InboundReadiness.Verdict) -> Color {
        switch verdict {
        case .atGate, .onTrack: Color(red: 0.49, green: 0.89, blue: 0.63)
        case .likelyDelay: Color(red: 1, green: 0.72, blue: 0.3)
        case .cancelled: Color(red: 1, green: 0.42, blue: 0.42)
        }
    }

    private func bannerDirectionSymbol(_ direction: LockScreenPresentation.BannerDirection) -> String? {
        switch direction {
        case .departure: "airplane.departure"
        case .arrival: "airplane.arrival"
        case .none: nil
        }
    }

    private func bannerColor(_ tone: LockScreenPresentation.BannerTone) -> Color {
        switch tone {
        case .green: Color(red: 0.22, green: 0.46, blue: 0.26)
        case .blue: Color(red: 0.12, green: 0.35, blue: 0.66)
        case .amber: Color(red: 0.72, green: 0.45, blue: 0.08)
        case .red: Color(red: 0.72, green: 0.18, blue: 0.18)
        }
    }
}
