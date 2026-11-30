import SkylineCore
import SwiftUI

/// Amex Platinum and Priority Pass lounges a passenger can use before this flight.
struct LoungeSection: View {
    let status: FlightStatus

    var body: some View {
        switch Lounges.departing(status) {
        case .unknownAirport:
            EmptyView()
        case .anyTerminal(let lounges):
            section(title: "Lounges · \(status.origin.code)", lounges: lounges, showTerminal: true)
        case .terminal(let terminal, let lounges):
            section(title: "Lounges · \(status.origin.code) T\(terminal)", lounges: lounges, showTerminal: false)
        }
    }

    private func section(title: String, lounges: [Lounge], showTerminal: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            CockpitSectionHeader(title: title)
            VStack(spacing: 0) {
                if lounges.isEmpty {
                    Text("No Amex or Priority Pass lounge in this terminal.")
                        .font(.footnote)
                        .foregroundStyle(CockpitTheme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                ForEach(Array(lounges.enumerated()), id: \.element) { index, lounge in
                    if index > 0 {
                        Rectangle().fill(CockpitTheme.subtleHairline).frame(height: 1)
                    }
                    row(lounge, showTerminal: showTerminal)
                }
            }
            .background(CockpitTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CockpitTheme.hairline, lineWidth: 1))
        }
    }

    private func row(_ lounge: Lounge, showTerminal: Bool) -> some View {
        let networks = lounge.networks(flying: status.airlineIATA)
        let location = [showTerminal ? lounge.terminal.map { "T\($0)" } : nil, lounge.location].compactMap { $0 }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(lounge.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CockpitTheme.ink)
                Text(location.joined(separator: " · "))
                    .font(.system(size: 12))
                    .foregroundStyle(CockpitTheme.muted)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(LoungeNetwork.allCases.filter(networks.contains), id: \.self) { network in
                    Text(network.mark)
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundStyle(network.tint)
                        .accessibilityLabel(network.label)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

private extension LoungeNetwork {
    var mark: String {
        switch self {
        case .amex: "AMEX"
        case .priorityPass: "PP"
        }
    }

    var tint: Color {
        switch self {
        case .amex: CockpitTheme.accent
        case .priorityPass: CockpitTheme.amber
        }
    }
}
