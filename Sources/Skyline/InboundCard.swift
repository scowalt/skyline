import SkylineCore
import SwiftUI

struct InboundCard: View {
    let assessment: InboundAssessment
    let departure: Endpoint

    var body: some View {
        let inbound = assessment.inbound
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
                Text(assessment.headline)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
                Spacer(minLength: 6)
                Text("\(FlightIdent(inbound.ident)?.display ?? inbound.ident) · \(inbound.origin.code) → \(inbound.destination.code)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(CockpitTheme.ink)
            }

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Text("Lands \(inbound.destination.code)")
                        .foregroundStyle(CockpitTheme.muted)
                    Text(departure.time(inbound.arrival))
                        .fontWeight(.bold)
                        .foregroundStyle(tint)
                }
                Spacer()
                HStack(spacing: 4) {
                    Text("Ready")
                        .foregroundStyle(CockpitTheme.muted)
                    Text(departure.time(assessment.readyAt))
                        .fontWeight(.bold)
                        .foregroundStyle(CockpitTheme.ink)
                    Text("(+\(Int(InboundAssessment.minimumTurn / 60))m)")
                        .foregroundStyle(CockpitTheme.dim)
                }
            }
            .font(.system(size: 12).monospacedDigit())
        }
        .padding(12)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(tint.opacity(0.35), lineWidth: 1)
        )
    }

    private var symbol: String {
        switch assessment.verdict {
        case .atGate: "checkmark.circle.fill"
        case .onTrack:
            switch assessment.inboundPhase {
            case .scheduled: "clock"
            case .boarding: "figure.walk"
            case .diverted: "arrow.triangle.branch"
            default: "airplane.arrival"
            }
        case .likelyDelay: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch assessment.verdict {
        case .atGate, .onTrack: CockpitTheme.green
        case .likelyDelay: CockpitTheme.amber
        case .cancelled: CockpitTheme.red
        }
    }
}
