import Foundation

public struct FlightID: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public enum FlightSource: Codable, Hashable, Sendable {
    case scobot
    case app
    case other(String)

    public init(rawValue: String) {
        switch rawValue {
        case "scobot": self = .scobot
        case "app": self = .app
        default: self = .other(rawValue)
        }
    }

    public var rawValue: String {
        switch self {
        case .scobot: "scobot"
        case .app: "app"
        case .other(let value): value
        }
    }

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct TrackedFlight: Identifiable, Codable, Hashable, Sendable {
    public var id: FlightID
    public var ident: String
    public var flightDate: FlightDate
    public var source: FlightSource
    public var confirmationCode: String?
    public var seat: String?
    public var notes: String?
    public var archived: Bool
    public var status: FlightStatus?
    public var inbound: FlightStatus?
    public var lastPolledAt: Date?
    /// Flights this one was moved from after a rebooking, oldest first.
    public var movedFrom: [PreviousFlight]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: FlightID,
        ident: String,
        flightDate: FlightDate,
        source: FlightSource,
        confirmationCode: String? = nil,
        seat: String? = nil,
        notes: String? = nil,
        archived: Bool = false,
        status: FlightStatus? = nil,
        inbound: FlightStatus? = nil,
        lastPolledAt: Date? = nil,
        movedFrom: [PreviousFlight] = [],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.ident = ident
        self.flightDate = flightDate
        self.source = source
        self.confirmationCode = confirmationCode
        self.seat = seat
        self.notes = notes
        self.archived = archived
        self.status = status
        self.inbound = inbound
        self.lastPolledAt = lastPolledAt
        self.movedFrom = movedFrom
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, ident, source, seat, notes, archived, status, inbound
        case flightDate = "flight_date"
        case confirmationCode = "confirmation_code"
        case lastPolledAt = "last_polled_at"
        case movedFrom = "moved_from"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(FlightID.self, forKey: .id)
        ident = try container.decode(String.self, forKey: .ident)
        flightDate = try container.decode(FlightDate.self, forKey: .flightDate)
        source = try container.decode(FlightSource.self, forKey: .source)
        confirmationCode = try container.decodeIfPresent(String.self, forKey: .confirmationCode)
        seat = try container.decodeIfPresent(String.self, forKey: .seat)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        archived = try container.decode(Bool.self, forKey: .archived)
        status = try container.decodeIfPresent(FlightStatus.self, forKey: .status)
        inbound = try container.decodeIfPresent(FlightStatus.self, forKey: .inbound)
        lastPolledAt = try container.decodeIfPresent(Date.self, forKey: .lastPolledAt)
        // Snapshots saved before moves existed have no `moved_from`.
        movedFrom = try container.decodeIfPresent([PreviousFlight].self, forKey: .movedFrom) ?? []
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public func phase(at now: Date) -> FlightPhase? {
        status?.phase(at: now)
    }

    public var sortDate: Date {
        status?.departure ?? flightDate.startOfDayUTC
    }

    public var displayIdent: String {
        FlightIdent(ident)?.display ?? ident
    }

    public var airlineCode: String? {
        status?.airlineIATA ?? FlightIdent(ident)?.airline
    }

    public var airlineName: String {
        status?.airlineName ?? Airlines.name(for: FlightIdent(ident)?.airline ?? "")
    }

    public func inboundAssessment(at now: Date) -> InboundAssessment? {
        guard let status, let inbound, status.phase(at: now).isPreDeparture else { return nil }
        return InboundAssessment(flight: status, inbound: inbound, at: now)
    }
}

extension TrackedFlight {
    /// "Moved from UA 1659 Dec 4" after a rebooking, naming the flight it was on last.
    public var movedLabel: String? {
        movedFrom.last.map { "Moved from \($0.displayIdent) \($0.flightDate.shortLabel)" }
    }
}

public struct PreviousFlight: Codable, Hashable, Sendable {
    public var ident: String
    public var flightDate: FlightDate

    public init(ident: String, flightDate: FlightDate) {
        self.ident = ident
        self.flightDate = flightDate
    }

    enum CodingKeys: String, CodingKey {
        case ident
        case flightDate = "flight_date"
    }

    public var displayIdent: String {
        FlightIdent(ident)?.display ?? ident
    }
}

public struct FlightIdent: Hashable, Sendable {
    public let airline: String
    public let number: String

    public init?(_ raw: String) {
        let compact = Array(raw.uppercased().filter { !$0.isWhitespace && $0 != "-" })
        guard compact.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        let prefixLength = compact.count > 3 && compact.prefix(3).allSatisfy(\.isLetter) ? 3 : 2
        guard compact.count > prefixLength else { return nil }
        let number = compact.dropFirst(prefixLength)
        guard number.count <= 4, number.allSatisfy(\.isNumber), compact.prefix(prefixLength).contains(where: \.isLetter) else { return nil }
        airline = String(compact.prefix(prefixLength))
        self.number = String(number)
    }

    public var normalized: String { airline + number }
    public var display: String { "\(airline) \(number)" }
}
