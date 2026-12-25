import Foundation

public struct EventTimes: Codable, Hashable, Sendable {
    public var scheduled: Date
    public var estimated: Date?
    public var actual: Date?

    public init(scheduled: Date, estimated: Date? = nil, actual: Date? = nil) {
        self.scheduled = scheduled
        self.estimated = estimated
        self.actual = actual
    }

    public var best: Date { actual ?? estimated ?? scheduled }
    public var projected: Date { estimated ?? scheduled }

    public var delay: DelayStatus {
        DelayStatus(scheduled: scheduled, estimatedOrActual: actual ?? estimated)
    }
}

public struct FlightTimes: Codable, Hashable, Sendable {
    public var gateDeparture: EventTimes
    public var takeoff: EventTimes
    public var landing: EventTimes
    public var gateArrival: EventTimes

    public init(gateDeparture: EventTimes, takeoff: EventTimes, landing: EventTimes, gateArrival: EventTimes) {
        self.gateDeparture = gateDeparture
        self.takeoff = takeoff
        self.landing = landing
        self.gateArrival = gateArrival
    }

    enum CodingKeys: String, CodingKey {
        case gateDeparture = "out"
        case takeoff = "off"
        case landing = "on"
        case gateArrival = "in"
    }

    public var arrivalActual: Date? { gateArrival.actual ?? landing.actual }

    /// When a landed flight counts as at the gate even if the airline never reports it: an hour after
    /// the gate arrival was due. `nil` before touchdown. Matches `presumedGateArrival` in worker/src/status.ts.
    public var presumedGateArrival: Date? {
        landing.actual.map { max($0, gateArrival.best).addingTimeInterval(60 * 60) }
    }

    public var isAirborne: Bool { takeoff.actual != nil && landing.actual == nil }
}

public struct GeoPoint: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct Endpoint: Codable, Hashable, Sendable {
    public var code: String
    public var icao: String?
    public var name: String?
    public var city: String?
    public var timezone: String?
    public var latitude: Double?
    public var longitude: Double?
    public var terminal: String?
    public var gate: String?
    public var baggageClaim: String?

    public init(
        code: String,
        icao: String? = nil,
        name: String? = nil,
        city: String? = nil,
        timezone: String? = nil,
        coordinate: GeoPoint? = nil,
        terminal: String? = nil,
        gate: String? = nil,
        baggageClaim: String? = nil
    ) {
        self.code = code
        self.icao = icao
        self.name = name
        self.city = city
        self.timezone = timezone
        latitude = coordinate?.latitude
        longitude = coordinate?.longitude
        self.terminal = terminal
        self.gate = gate
        self.baggageClaim = baggageClaim
    }

    enum CodingKeys: String, CodingKey {
        case code, icao, name, city, timezone, latitude, longitude, terminal, gate
        case baggageClaim = "baggage_claim"
    }

    public var coordinate: GeoPoint? {
        guard let latitude, let longitude else { return nil }
        return GeoPoint(latitude: latitude, longitude: longitude)
    }

    public var timeZone: TimeZone? { timezone.flatMap(TimeZone.init(identifier:)) }
    public var displayCity: String { city ?? name ?? code }
}

public struct AircraftPosition: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var altitudeFeet: Int?
    public var groundspeedKnots: Int?
    public var heading: Int?
    public var timestamp: Date

    public init(coordinate: GeoPoint, altitudeFeet: Int? = nil, groundspeedKnots: Int? = nil, heading: Int? = nil, timestamp: Date) {
        latitude = coordinate.latitude
        longitude = coordinate.longitude
        self.altitudeFeet = altitudeFeet
        self.groundspeedKnots = groundspeedKnots
        self.heading = heading
        self.timestamp = timestamp
    }

    enum CodingKeys: String, CodingKey {
        case latitude, longitude, heading, timestamp
        case altitudeFeet = "altitude_ft"
        case groundspeedKnots = "groundspeed_kts"
    }

    public var coordinate: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
}

public struct FlightStatus: Codable, Hashable, Sendable {
    public var faFlightID: String?
    public var ident: String
    public var identICAO: String?
    public var airlineIATA: String?
    public var flightNumber: String?
    public var aircraftType: String?
    public var registration: String?
    public var statusText: String?
    public var cancelled: Bool
    public var diverted: Bool
    public var progressPercent: Int?
    public var inboundFAFlightID: String?
    public var scheduleOnly: Bool
    public var origin: Endpoint
    public var destination: Endpoint
    public var times: FlightTimes
    /// When the airline says boarding starts. `nil` when it publishes none.
    public var airlineBoardingTime: Date?
    public var position: AircraftPosition?

    public init(
        faFlightID: String? = nil,
        ident: String,
        identICAO: String? = nil,
        airlineIATA: String? = nil,
        flightNumber: String? = nil,
        aircraftType: String? = nil,
        registration: String? = nil,
        statusText: String? = nil,
        cancelled: Bool = false,
        diverted: Bool = false,
        progressPercent: Int? = nil,
        inboundFAFlightID: String? = nil,
        scheduleOnly: Bool = false,
        origin: Endpoint,
        destination: Endpoint,
        times: FlightTimes,
        airlineBoardingTime: Date? = nil,
        position: AircraftPosition? = nil
    ) {
        self.faFlightID = faFlightID
        self.ident = ident
        self.identICAO = identICAO
        self.airlineIATA = airlineIATA
        self.flightNumber = flightNumber
        self.aircraftType = aircraftType
        self.registration = registration
        self.statusText = statusText
        self.cancelled = cancelled
        self.diverted = diverted
        self.progressPercent = progressPercent
        self.inboundFAFlightID = inboundFAFlightID
        self.scheduleOnly = scheduleOnly
        self.origin = origin
        self.destination = destination
        self.times = times
        self.airlineBoardingTime = airlineBoardingTime
        self.position = position
    }

    enum CodingKeys: String, CodingKey {
        case ident, registration, cancelled, diverted, origin, destination, times, position
        case faFlightID = "fa_flight_id"
        case identICAO = "ident_icao"
        case airlineIATA = "airline_iata"
        case flightNumber = "flight_number"
        case aircraftType = "aircraft_type"
        case statusText = "status_text"
        case progressPercent = "progress_percent"
        case inboundFAFlightID = "inbound_fa_flight_id"
        case scheduleOnly = "schedule_only"
        case airlineBoardingTime = "boarding_time"
    }

    public func phase(at now: Date) -> FlightPhase {
        FlightPhase(status: self, at: now)
    }

    public var departure: Date { times.gateDeparture.best }
    public var arrival: Date { times.gateArrival.best }
    public var boarding: Boarding { Boarding(airline: airlineBoardingTime, departure: times.gateDeparture.projected) }
    public var airlineName: String { Airlines.name(for: airlineIATA ?? String(ident.prefix(2))) }

    public func progress(at now: Date) -> Double {
        switch phase(at: now) {
        case .arrived, .landed:
            return 1
        case .enRoute, .diverted:
            if let progressPercent, progressPercent > 0 {
                return min(max(Double(progressPercent) / 100, 0), 1)
            }
            let start = times.takeoff.best
            let end = times.landing.best
            guard end > start else { return 0 }
            return min(max(now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
        case .scheduled, .boarding, .taxiing, .cancelled:
            return 0
        }
    }
}
