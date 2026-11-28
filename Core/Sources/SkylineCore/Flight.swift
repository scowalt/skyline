import Foundation

public enum FlightPhase: String, Codable, Sendable, Equatable {
    case scheduled
    case boarding
    case enRoute
    case landed
    case cancelled
    case diverted
}

public enum DelayStatus: Sendable, Equatable {
    case early(minutes: Int)
    case onTime
    case delayed(minutes: Int)

    public init(scheduled: Date, estimatedOrActual: Date?) {
        guard let effective = estimatedOrActual else {
            self = .onTime
            return
        }
        let deltaMinutes = Int((effective.timeIntervalSince(scheduled) / 60.0).rounded())
        if deltaMinutes >= 5 {
            self = .delayed(minutes: deltaMinutes)
        } else if deltaMinutes <= -5 {
            self = .early(minutes: abs(deltaMinutes))
        } else {
            self = .onTime
        }
    }
}

public struct AirportEndpoint: Codable, Sendable, Equatable {
    public let code: String
    public let city: String
    public let terminal: String?
    public let gate: String?
    public let baggageClaim: String?
    public let scheduledTime: Date
    public let estimatedTime: Date?
    public let actualTime: Date?

    public init(
        code: String,
        city: String,
        terminal: String? = nil,
        gate: String? = nil,
        baggageClaim: String? = nil,
        scheduledTime: Date,
        estimatedTime: Date? = nil,
        actualTime: Date? = nil
    ) {
        self.code = code
        self.city = city
        self.terminal = terminal
        self.gate = gate
        self.baggageClaim = baggageClaim
        self.scheduledTime = scheduledTime
        self.estimatedTime = estimatedTime
        self.actualTime = actualTime
    }

    public var effectiveTime: Date {
        actualTime ?? estimatedTime ?? scheduledTime
    }

    public var delayStatus: DelayStatus {
        DelayStatus(scheduled: scheduledTime, estimatedOrActual: actualTime ?? estimatedTime)
    }
}

public struct Flight: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let ident: String
    public let airlineName: String
    public let aircraftType: String?
    public let registration: String?
    public let phase: FlightPhase
    public let origin: AirportEndpoint
    public let destination: AirportEndpoint
    public let inboundFlightID: String?
    public let confirmationCode: String?
    public let seat: String?

    public init(
        id: String,
        ident: String,
        airlineName: String,
        aircraftType: String? = nil,
        registration: String? = nil,
        phase: FlightPhase,
        origin: AirportEndpoint,
        destination: AirportEndpoint,
        inboundFlightID: String? = nil,
        confirmationCode: String? = nil,
        seat: String? = nil
    ) {
        self.id = id
        self.ident = ident
        self.airlineName = airlineName
        self.aircraftType = aircraftType
        self.registration = registration
        self.phase = phase
        self.origin = origin
        self.destination = destination
        self.inboundFlightID = inboundFlightID
        self.confirmationCode = confirmationCode
        self.seat = seat
    }
}
