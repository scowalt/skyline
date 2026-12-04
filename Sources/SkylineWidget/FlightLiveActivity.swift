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
        switch state.phase {
        case .scheduled:
            HStack {
                Text("Boards \(state.boarding.isApproximate ? "~" : "")\(attributes.originTime(state.boarding.start)) · in \(Text(timerInterval: Date.now...max(state.boarding.start, .now), countsDown: true))")
                Spacer()
                Text(state.departureGate.map { "Gate \($0)" } ?? "Gate TBA").bold()
            }
        case .boarding:
            HStack {
                Text("Boarding · departs \(attributes.originTime(state.departureDate))")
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
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(ident, systemImage: "airplane")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(headerTrailing)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(eyebrow)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        primaryHeadline
                            .font(.headline.weight(.bold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    Spacer(minLength: 4)
                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Text(attributes.originCode)
                                .font(.caption.weight(.bold).monospaced())
                            ActivityProgress(state: state)
                            Text(attributes.destinationCode)
                                .font(.caption.weight(.bold).monospaced())
                        }
                        HStack {
                            Text(attributes.originTime(state.departureDate))
                            Spacer()
                            Text(attributes.destinationTime(state.arrivalDate))
                        }
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .frame(width: 132)
                }

                if isStale {
                    Text("Updated \(state.updatedDate, style: .relative) ago")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: state.phase.symbolName)
                        .font(.subheadline.weight(.semibold))
                    bannerLeadingText
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 6)
                HStack(spacing: 6) {
                    Text(bannerContext)
                    Image(systemName: bannerDirectionSymbol)
                    Text(bannerStatusText)
                }
                .font(.caption.weight(.bold))
                .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(bannerColor)
        }
    }

    private var activeDelay: DelayStatus {
        switch state.phase {
        case .scheduled, .boarding, .cancelled: state.departureDelay
        case .taxiing, .enRoute, .diverted, .landed, .arrived: state.arrivalDelay
        }
    }

    private var headerTrailing: String {
        switch state.phase {
        case .scheduled, .boarding, .cancelled:
            gateText(terminal: state.departureTerminal, gate: state.departureGate)
        case .taxiing, .enRoute, .diverted, .landed, .arrived:
            state.baggageClaim.map { "Bags \($0)" } ?? gateText(terminal: state.arrivalTerminal, gate: state.arrivalGate)
        }
    }

    private var eyebrow: String {
        switch state.phase {
        case .scheduled:
            state.departureTerminal.map { "Scheduled · Terminal \($0)" } ?? "Scheduled"
        case .boarding:
            state.departureTerminal.map { "Boarding · Terminal \($0)" } ?? "Boarding"
        case .taxiing:
            state.arrivalGate.map { "Departed gate · Arr Gate \($0)" } ?? "Departed gate"
        case .enRoute:
            state.arrivalGate.map { "In flight · Arr Gate \($0)" } ?? "In flight"
        case .diverted:
            "Diverted"
        case .landed:
            state.arrivalGate.map { "Landed · Gate \($0)" } ?? "Landed"
        case .arrived:
            state.arrivalGate.map { "Arrived · Gate \($0)" } ?? "Arrived"
        case .cancelled:
            "Cancelled"
        }
    }

    @ViewBuilder
    private var primaryHeadline: some View {
        switch state.phase {
        case .scheduled:
            Text("Boards in \(state.boarding.isApproximate ? "~" : "")\(Text(timerInterval: Date.now...max(state.boarding.start, .now), countsDown: true))")
        case .boarding:
            Text("Departs in \(Text(timerInterval: Date.now...max(state.departureDate, .now), countsDown: true))")
        case .taxiing, .enRoute, .diverted:
            Text("Lands in \(Text(timerInterval: Date.now...max(state.arrivalDate, .now), countsDown: true))")
        case .landed:
            Text(state.arrivalGate.map { "Taxiing to Gate \($0)" } ?? "Taxiing to gate")
        case .arrived:
            Text(state.baggageClaim.map { "Bags at \($0)" } ?? "At arrival gate")
        case .cancelled:
            Text("Flight cancelled")
        }
    }

    @ViewBuilder
    private var bannerLeadingText: some View {
        switch state.phase {
        case .scheduled:
            Text("Boards \(state.boarding.isApproximate ? "~" : "")\(attributes.originTime(state.boarding.start))")
        case .boarding:
            Text("Boarding now")
        case .taxiing:
            Text("Taxiing to runway")
        case .enRoute:
            Text("In flight")
        case .diverted:
            Text("Flight diverted")
        case .landed:
            Text("Landed")
        case .arrived:
            Text("Arrived")
        case .cancelled:
            Text("Flight cancelled")
        }
    }

    private var bannerContext: String {
        switch state.phase {
        case .scheduled, .boarding, .cancelled:
            state.departureGate.map { "Gate \($0)" } ?? "Gate TBA"
        case .taxiing, .enRoute, .diverted:
            state.arrivalGate.map { "Gate \($0)" } ?? attributes.destinationCode
        case .landed, .arrived:
            state.baggageClaim.map { "Bags \($0)" } ?? state.arrivalGate.map { "Gate \($0)" } ?? attributes.destinationCode
        }
    }

    private var bannerDirectionSymbol: String {
        switch state.phase {
        case .scheduled, .boarding: "airplane.departure"
        case .taxiing, .enRoute, .diverted, .landed, .arrived: "airplane.arrival"
        case .cancelled: "xmark.octagon.fill"
        }
    }

    private var bannerStatusText: String {
        if state.phase == .cancelled { return "CANCELLED" }
        return activeDelay.label.uppercased()
    }

    private var bannerColor: Color {
        if state.phase == .cancelled || state.phase == .diverted {
            return Color(red: 0.72, green: 0.18, blue: 0.18)
        }
        switch activeDelay {
        case .delayed(let minutes) where minutes >= 15:
            return Color(red: 0.72, green: 0.18, blue: 0.18)
        case .delayed:
            return Color(red: 0.72, green: 0.45, blue: 0.08)
        case .onTime, .early:
            switch state.phase {
            case .taxiing, .enRoute:
                return Color(red: 0.12, green: 0.35, blue: 0.66)
            case .scheduled, .boarding, .landed, .arrived, .cancelled, .diverted:
                return Color(red: 0.22, green: 0.46, blue: 0.26)
            }
        }
    }

    private func gateText(terminal: String?, gate: String?) -> String {
        let parts = [terminal.map { "T\($0)" }, gate.map { "Gate \($0)" }].compactMap { $0 }
        return parts.isEmpty ? "Gate TBA" : parts.joined(separator: " · ")
    }
}
