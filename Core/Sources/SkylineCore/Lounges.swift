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

    public init(
        airport: String,
        name: String,
        terminal: String?,
        location: String,
        networks: Set<LoungeNetwork>,
        amexRequiresAirline: String? = nil
    ) {
        self.airport = airport
        self.name = name
        self.terminal = terminal
        self.location = location
        self.networks = networks
        self.amexRequiresAirline = amexRequiresAirline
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
    /// The airline hasn't published a terminal; every lounge at the airport, labeled with its terminal.
    case anyTerminal([Lounge])
    case terminal(String, [Lounge])
}

public enum Lounges {
    public static func departing(_ status: FlightStatus, in lounges: [Lounge] = LoungeData.all) -> LoungeAvailability {
        let atAirport = lounges.filter { $0.airport == status.origin.code }
        guard !atAirport.isEmpty else { return .unknownAirport }
        let admitted = atAirport
            .filter { !$0.networks(flying: status.airlineIATA).isEmpty }
            .sorted { ($0.terminal ?? "", $0.name) < ($1.terminal ?? "", $1.name) }
        guard let terminal = status.origin.terminalKey else { return .anyTerminal(admitted) }
        return .terminal(terminal, admitted.filter { $0.terminal == nil || $0.terminal == terminal })
    }
}

extension Endpoint {
    /// "Terminal 1, Concourse B" → "1"; the gate already names the concourse.
    public var terminalKey: String? {
        guard let terminal else { return nil }
        let first = terminal.split(separator: ",").first.map(String.init) ?? terminal
        let key = first
            .replacingOccurrences(of: #"^terminal\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespaces)
            .uppercased()
        return key.isEmpty ? nil : key
    }
}
