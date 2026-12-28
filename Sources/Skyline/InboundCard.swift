import SkylineCore
import SwiftUI

struct InboundCard: View {
    let assessment: InboundAssessment
    let departure: Endpoint

    var body: some View {
        let inbound = assessment.inbound
        let readiness = assessment.readiness
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: readiness.symbolName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(tint)
                Text(readiness.headline)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(tint)
                Spacer(minLength: 6)
                Text("\(FlightIdent(inbound.ident)?.display ?? inbound.ident) · \(inbound.origin.code) → \(inbound.destination.code)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(CockpitTheme.ink)
            }

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Text("At \(inbound.destination.code) gate")
                        .foregroundStyle(CockpitTheme.muted)
                    Text(departure.time(inbound.arrival))
                        .fontWeight(.bold)
                        .foregroundStyle(tint)
                }
                Spacer()
                HStack(spacing: 4) {
                    Text("Ready")
                        .foregroundStyle(CockpitTheme.muted)
                    Text(departure.time(readiness.readyAt))
                        .fontWeight(.bold)
                        .foregroundStyle(CockpitTheme.ink)
                    Text("(+\(Int(InboundReadiness.minimumTurn / 60))m)")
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

    private var tint: Color {
        switch assessment.readiness.verdict {
        case .atGate, .onTrack: CockpitTheme.green
        case .likelyDelay: CockpitTheme.amber
        case .cancelled: CockpitTheme.red
        }
    }
}
