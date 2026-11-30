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
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, ident, source, seat, notes, archived, status, inbound
        case flightDate = "flight_date"
        case confirmationCode = "confirmation_code"
        case lastPolledAt = "last_polled_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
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
        guard let status, let inbound else { return nil }
        return InboundAssessment(flight: status, inbound: inbound, at: now)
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
