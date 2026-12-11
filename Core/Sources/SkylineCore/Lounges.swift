import Foundation

public enum LoungeNetwork: String, Codable, Hashable, Sendable, CaseIterable {
    /// The American Express Global Lounge Collection, as a Platinum Card member.
    case amex
    case priorityPass

    public var label: String {
        switch self {
        case .amex: "Amex"
        case .priorityPass: "Priority Pass"
        }
    }
}

public struct Lounge: Hashable, Sendable {
    public var airport: String
    public var name: String
    /// Normalized like `Endpoint.terminalKey`; nil when every lounge is reachable after one checkpoint.
    public var terminal: String?
    public var location: String
    public var networks: Set<LoungeNetwork>
    /// Amex admits Platinum members only when they fly this airline that day (Delta Sky Club: "DL").
    public var amexRequiresAirline: String?
    /// Admits only passengers departing on an international flight.
    public var internationalOnly: Bool

    public init(
        airport: String,
        name: String,
        terminal: String?,
        location: String,
        networks: Set<LoungeNetwork>,
        amexRequiresAirline: String? = nil,
        internationalOnly: Bool = false
    ) {
        self.airport = airport
        self.name = name
        self.terminal = terminal
        self.location = location
        self.networks = networks
        self.amexRequiresAirline = amexRequiresAirline
        self.internationalOnly = internationalOnly
    }

    /// The networks that admit a passenger flying `airline`.
    public func networks(flying airline: String?) -> Set<LoungeNetwork> {
        guard let required = amexRequiresAirline, required != airline else { return networks }
        return networks.subtracting([.amex])
    }
}

public enum LoungeAvailability: Hashable, Sendable {
    /// The dataset has no lounges for this airport.
    case unknownAirport
    /// The airport has lounges in separate terminals and the airline hasn't published this flight's.
    case awaitingTerminal
    /// `terminal` is nil when the airline hasn't published one and every lounge is reachable from any terminal.
    case lounges(terminal: String?, [Lounge])
}

public enum Lounges {
    public static func departing(_ status: FlightStatus, in lounges: [Lounge] = LoungeData.all) -> LoungeAvailability {
        let atAirport = lounges.filter { $0.airport == status.origin.code }
        guard !atAirport.isEmpty else { return .unknownAirport }
        let admitted = atAirport
            .filter { !$0.networks(flying: status.airlineIATA).isEmpty }
            .filter { !$0.internationalOnly || status.isInternational }
            .sorted { ($0.terminal ?? "", $0.name) < ($1.terminal ?? "", $1.name) }
        guard let terminal = status.origin.terminalKey else {
            return atAirport.allSatisfy { $0.terminal == nil } ? .lounges(terminal: nil, admitted) : .awaitingTerminal
        }
        return .lounges(terminal: terminal, admitted.filter { $0.terminal == nil || $0.terminal == terminal })
    }
}

extension FlightStatus {
    /// True when the destination is outside the US. ICAO prefixes K (contiguous US), PA (Alaska), PH (Hawaii),
    /// TJ (Puerto Rico), TI (US Virgin Islands) and PG (Guam, Saipan) count as domestic; an unknown ICAO counts as domestic.
    public var isInternational: Bool {
        guard let icao = destination.icao?.uppercased(), icao.count == 4 else { return false }
        return !(icao.hasPrefix("K") || ["PA", "PH", "TJ", "TI", "PG"].contains(String(icao.prefix(2))))
    }
}

extension Endpoint {
    /// "Terminal 1, Concourse B" → "1"; the gate already names the concourse.
    public static func normalizeTerminal(_ terminal: String?) -> String? {
        guard let terminal else { return nil }
        let first = (terminal.split(separator: ",").first.map(String.init) ?? terminal)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = first
            .replacingOccurrences(of: #"^terminal(?:\s+|$)"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        return key.isEmpty ? nil : key
    }

    public var terminalKey: String? {
        Self.normalizeTerminal(terminal)
    }
}
