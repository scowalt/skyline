import SkylineCore
import SkylineKit
import SwiftUI

struct InboundCard: View {
    let assessment: InboundAssessment
    let departure: FlightStatus
    let showsDetails: Bool

    var body: some View {
        let readiness = assessment.readiness
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: boardingRisk ? "exclamationmark.triangle.fill" : readiness.symbolName)
                .font(.subheadline)
                .padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                Text(boardingRisk && !showsDetails ? "Boarding may be delayed" : readiness.headline)
                    .font(.headline)
                Text(arrival)
                    .font(.subheadline)
                    .foregroundStyle(CockpitTheme.ink)
                if showsDetails, readiness.verdict != .cancelled, readiness.verdict != .atGate {
                    Text("Ready \(departure.origin.time(readiness.readyAt)) · \(Int(InboundReadiness.minimumTurn / 60)) min turnaround")
                        .font(.footnote)
                        .foregroundStyle(CockpitTheme.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !showsDetails {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .frame(maxHeight: .infinity)
            }
        }
        .foregroundStyle(tint)
        .padding(14)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
    }

    private var boardingRisk: Bool {
        assessment.readiness.isYetToLand && assessment.inbound.arrival > departure.boarding.start
    }

    private var arrival: String {
        let inbound = assessment.inbound
        let ident = FlightIdent(inbound.ident)?.display ?? inbound.ident
        let time = departure.origin.time(inbound.arrival)
        switch assessment.readiness.verdict {
        case .cancelled: return "\(ident) from \(inbound.origin.code) to \(inbound.destination.code)"
        case .atGate: return "\(ident) arrived at \(inbound.destination.code) at \(time)."
        default:
            if boardingRisk && !showsDetails {
                let boarding = departure.boarding.isApproximate ? "estimated" : "posted"
                return "\(ident) is due at \(inbound.destination.code) at \(time), after the \(boarding) boarding time."
            }
            return "\(ident) from \(inbound.origin.code) · \(inbound.destination.code) gate ETA \(time)"
        }
    }

    private var tint: Color {
        switch assessment.readiness.verdict {
        case .atGate, .onTrack: boardingRisk ? CockpitTheme.amber : CockpitTheme.green
        case .likelyDelay, .cancelled: CockpitTheme.red
        }
    }
}
