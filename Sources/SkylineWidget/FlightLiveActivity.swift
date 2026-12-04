import ActivityKit
import SkylineCore
import SkylineKit
import SwiftUI
import WidgetKit

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { context in
            LockScreenActivityView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .padding()
                .activityBackgroundTint(nil)
                .widgetURL(URL(string: "skyline://flight/\(context.attributes.flightID)"))
        } dynamicIsland: { context in
            let state = context.state
            let ident = FlightIdent(context.attributes.ident)?.display ?? context.attributes.ident
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading) {
                        Text(context.attributes.originCode).font(.title2.weight(.bold).monospaced())
                        Text(state.departureDate, style: .time).font(.caption).foregroundStyle(state.departureDelay.tint)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing) {
                        Text(context.attributes.destinationCode).font(.title2.weight(.bold).monospaced())
                        Text(state.arrivalDate, style: .time).font(.caption).foregroundStyle(state.arrivalDelay.tint)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Label(ident, systemImage: state.phase.symbolName).font(.caption.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ActivityProgress(state: state)
                        ActivityStatusLine(state: state)
                            .font(.caption)
                    }
                }
            } compactLeading: {
                HStack(spacing: 2) {
                    Image(systemName: state.phase.symbolName).foregroundStyle(state.phase.tint)
                    Text(compactLeading(state, attributes: context.attributes)).font(.caption2.weight(.semibold).monospaced())
                }
            } compactTrailing: {
                CompactCountdown(state: state)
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
            Text(state.arrivalDate, style: .time)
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
    let state: FlightActivityContent

    var body: some View {
        switch state.phase {
        case .scheduled:
            HStack {
                Text("Boards \(state.boarding.isApproximate ? "~" : "")\(state.boarding.start, style: .time) · in \(Text(timerInterval: Date.now...max(state.boarding.start, .now), countsDown: true))")
                Spacer()
                Text(state.departureGate.map { "Gate \($0)" } ?? "Gate TBA").bold()
            }
        case .boarding:
            HStack {
                Text("Boarding · departs \(state.departureDate, style: .time)")
                Spacer()
                Text(state.departureGate.map { "Gate \($0)" } ?? "Gate TBA").bold()
            }
        case .taxiing, .enRoute, .diverted:
            HStack {
                Text(state.phase.label)
                Spacer()
                Text("ETA \(state.arrivalDate, style: .time)").bold()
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
        VStack(spacing: 10) {
            HStack {
                Label(ident, systemImage: "airplane").font(.subheadline.weight(.semibold))
                Spacer()
                Text(state.phase.label).font(.subheadline.weight(.semibold)).foregroundStyle(state.phase.tint)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(attributes.originCode).font(.title.weight(.bold).monospaced())
                    Text(state.departureDate, style: .time).font(.subheadline.monospacedDigit()).foregroundStyle(state.departureDelay.tint)
                    Text(gateText(terminal: state.departureTerminal, gate: state.departureGate)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(spacing: 4) {
                    ActivityProgress(state: state).frame(width: 110)
                    Text(state.departureDelay == .onTime ? "On time" : state.departureDelay.label).font(.caption2).foregroundStyle(state.departureDelay.tint)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(attributes.destinationCode).font(.title.weight(.bold).monospaced())
                    Text(state.arrivalDate, style: .time).font(.subheadline.monospacedDigit()).foregroundStyle(state.arrivalDelay.tint)
                    Text(state.baggageClaim.map { "Bags \($0)" } ?? gateText(terminal: state.arrivalTerminal, gate: state.arrivalGate)).font(.caption).foregroundStyle(.secondary)
                }
            }
            ActivityStatusLine(state: state).font(.footnote)
            if isStale {
                Text("Updated \(state.updatedDate, style: .relative) ago").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func gateText(terminal: String?, gate: String?) -> String {
        let parts = [terminal.map { "T\($0)" }, gate.map { "Gate \($0)" }].compactMap { $0 }
        return parts.isEmpty ? "Gate TBA" : parts.joined(separator: " · ")
    }
}
