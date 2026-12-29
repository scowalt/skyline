import SkylineCore
import SwiftUI

extension InboundAssessment {
    var displayIdent: String { FlightIdent(inbound.ident)?.display ?? inbound.ident }
}

struct InboundReport {
    let assessment: InboundAssessment
    let position: AircraftPosition
    private let timeLabel: String

    init?(_ assessment: InboundAssessment?, at now: Date) {
        guard let assessment, let position = assessment.reportedPosition else { return nil }
        self.assessment = assessment
        self.position = position
        timeLabel = "Position reported \(position.reportAge(at: now))"
    }

    var label: String { "Inbound \(assessment.displayIdent) · \(timeLabel)" }

    func caption(includingFlight: Bool) -> some View {
        Text(includingFlight ? label : timeLabel)
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(CockpitTheme.amber)
    }

    var marker: some View {
        Image(systemName: "airplane")
            .font(.title2.bold())
            .foregroundStyle(CockpitTheme.amber)
            .shadow(color: CockpitTheme.canvas, radius: 1, y: 1)
            .shadow(color: CockpitTheme.canvas, radius: 1, y: -1)
            .rotationEffect(.degrees(position.heading(toward: assessment.inbound.destination.coordinate) - 90))
            .accessibilityLabel(label)
    }
}

struct InboundCard: View {
    let assessment: InboundAssessment
    let departure: Endpoint
    let now: Date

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
                Text("\(assessment.displayIdent) · \(inbound.origin.code) → \(inbound.destination.code)")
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

            if let report = InboundReport(assessment, at: now) {
                report.caption(includingFlight: false)
            }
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
