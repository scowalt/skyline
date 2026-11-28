import SkylineCore
import SwiftUI

struct InboundCard: View {
    let assessment: InboundAssessment
    let departure: Endpoint

    var body: some View {
        let inbound = assessment.inbound
        VStack(alignment: .leading, spacing: 8) {
            Label(assessment.headline, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
            HStack {
                Text(FlightIdent(inbound.ident)?.display ?? inbound.ident).font(.subheadline.weight(.semibold))
                Text("\(inbound.origin.code) → \(inbound.destination.code)").monospaced()
                Spacer()
                Label(assessment.inboundPhase.label, systemImage: assessment.inboundPhase.symbolName)
                    .font(.caption)
                    .foregroundStyle(assessment.inboundPhase.tint)
            }
            .font(.subheadline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text("Lands at \(inbound.destination.code)").foregroundStyle(.secondary)
                    Text(departure.time(inbound.arrival)).monospacedDigit()
                        .foregroundStyle(inbound.times.gateArrival.delay.tint)
                    Text(inbound.times.gateArrival.delay.label).foregroundStyle(.secondary)
                }
                GridRow {
                    Text("Ready to board").foregroundStyle(.secondary)
                    Text(departure.time(assessment.readyAt)).monospacedDigit()
                    Text("+\(Int(InboundAssessment.minimumTurn / 60))m turn").foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            if let registration = inbound.registration {
                Text("Tail \(registration)").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
    }

    private var symbol: String {
        switch assessment.verdict {
        case .atGate: "checkmark.circle.fill"
        case .onTrack: "airplane.arrival"
        case .likelyDelay: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch assessment.verdict {
        case .atGate, .onTrack: .green
        case .likelyDelay: .orange
        case .cancelled: .red
        }
    }
}
