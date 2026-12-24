import Foundation

public struct FlightActivityContent: Codable, Hashable, Sendable {
    /// The plane flying in to operate this flight. Matches `FlightActivityInbound` in worker/src/liveActivity.ts.
    public struct Inbound: Codable, Hashable, Sendable {
        public var phase: FlightPhase
        /// The inbound flight's gate arrival, in Unix seconds.
        public var arrival: Int
    }

    /// How long before departure a flight's Live Activity starts. Matches `LIVE_ACTIVITY_START_WINDOW` in worker/src/poller.ts.
    public static let startWindow: TimeInterval = 4 * 60 * 60

    public var phase: FlightPhase
    public var departureGate: String?
    public var departureTerminal: String?
    public var arrivalGate: String?
    public var arrivalTerminal: String?
    public var baggageClaim: String?
    public var seat: String?
    public var scheduledDeparture: Int
    public var departure: Int
    /// `boarding_time` from the airline, or `nil` when it publishes none.
    public var airlineBoarding: Int?
    public var scheduledArrival: Int
    public var arrival: Int
    public var progress: Double
    /// Set only before departure, when the inbound flight is known.
    public var inbound: Inbound?
    public var updatedAt: Int

    public init(status: FlightStatus, inbound: FlightStatus?, seat: String?, at now: Date) {
        phase = status.phase(at: now)
        departureGate = status.origin.gate
        departureTerminal = status.origin.terminal
        arrivalGate = status.destination.gate
        arrivalTerminal = status.destination.terminal
        baggageClaim = status.destination.baggageClaim
        self.seat = seat
        scheduledDeparture = Self.seconds(status.times.gateDeparture.scheduled)
        departure = Self.seconds(status.departure)
        airlineBoarding = status.airlineBoardingTime.map(Self.seconds)
        scheduledArrival = Self.seconds(status.times.gateArrival.scheduled)
        arrival = Self.seconds(status.arrival)
        progress = min(max(Double(status.progressPercent ?? 0) / 100, 0), 1)
        self.inbound = phase.isPreDeparture ? inbound.map { Inbound(phase: $0.phase(at: now), arrival: Self.seconds($0.arrival)) } : nil
        updatedAt = Self.seconds(now)
    }

    public var scheduledDepartureDate: Date { Date(timeIntervalSince1970: TimeInterval(scheduledDeparture)) }
    public var departureDate: Date { Date(timeIntervalSince1970: TimeInterval(departure)) }
    public var arrivalDate: Date { Date(timeIntervalSince1970: TimeInterval(arrival)) }
    public var boarding: Boarding {
        Boarding(airline: airlineBoarding.map { Date(timeIntervalSince1970: TimeInterval($0)) }, departure: departureDate)
    }
    public var inboundReadiness: InboundReadiness? {
        inbound.map {
            InboundReadiness(phase: $0.phase, arrival: Date(timeIntervalSince1970: TimeInterval($0.arrival)), departure: departureDate)
        }
    }

    public var updatedDate: Date { Date(timeIntervalSince1970: TimeInterval(updatedAt)) }

    public var departureDelay: DelayStatus {
        DelayStatus(scheduled: scheduledDepartureDate, estimatedOrActual: departureDate)
    }

    public var arrivalDelay: DelayStatus {
        DelayStatus(scheduled: Date(timeIntervalSince1970: TimeInterval(scheduledArrival)), estimatedOrActual: arrivalDate)
    }

    public func progress(at now: Date) -> Double {
        switch phase {
        case .landed, .arrived: return 1
        case .enRoute, .diverted:
            let span = arrivalDate.timeIntervalSince(departureDate)
            guard span > 0 else { return progress }
            let elapsed = min(max(now.timeIntervalSince(departureDate) / span, 0), 1)
            return max(progress, elapsed)
        default: return 0
        }
    }

    private static func seconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970.rounded())
    }
}
