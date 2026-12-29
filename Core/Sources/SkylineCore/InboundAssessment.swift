import Foundation

/// Whether the plane flying in to operate a flight will be ready in time for it.
public struct InboundReadiness: Hashable, Sendable {
    public enum Verdict: Hashable, Sendable {
        case atGate
        case onTrack(slackMinutes: Int)
        case likelyDelay(minutes: Int)
        case cancelled
    }

    public static let minimumTurn: TimeInterval = 35 * 60
    public static let alertThresholdMinutes = 10

    public let phase: FlightPhase
    public let readyAt: Date
    public let verdict: Verdict

    /// `arrival` is the inbound flight's gate arrival; `departure` is the outbound flight's projected gate departure.
    public init(phase: FlightPhase, arrival: Date, departure: Date) {
        self.phase = phase
        readyAt = arrival.addingTimeInterval(Self.minimumTurn)
        let slack = Int((departure.timeIntervalSince(readyAt) / 60).rounded())
        if phase == .cancelled {
            verdict = .cancelled
        } else if phase == .arrived {
            verdict = .atGate
        } else if -slack >= Self.alertThresholdMinutes {
            verdict = .likelyDelay(minutes: -slack)
        } else {
            verdict = .onTrack(slackMinutes: max(slack, 0))
        }
    }

    /// The plane hasn't landed, so nobody can be boarding the flight it will operate.
    /// Landing decides it because Flightradar24, Southwest's source, never reports a gate arrival.
    public var isYetToLand: Bool {
        switch phase {
        case .scheduled, .boarding, .taxiing, .enRoute: true
        case .landed, .arrived, .cancelled, .diverted: false
        }
    }

    public var headline: String {
        switch verdict {
        case .atGate: "Your plane is at the gate"
        case .onTrack:
            switch phase {
            case .scheduled: "Inbound plane scheduled"
            case .boarding: "Your plane is due to board"
            case .taxiing, .enRoute: "Your plane is on its way"
            case .landed: "Your plane has landed"
            case .diverted: "Inbound flight diverted"
            case .arrived: "Your plane is at the gate"
            case .cancelled: "Inbound flight cancelled"
            }
        case .likelyDelay(let minutes): "Your plane is running \(DurationText.compact(minutes: minutes)) behind"
        case .cancelled: "Inbound flight cancelled"
        }
    }

    public var symbolName: String {
        switch verdict {
        case .atGate: "checkmark.circle.fill"
        case .onTrack:
            switch phase {
            case .scheduled: "clock"
            case .boarding: "figure.walk"
            case .diverted: "arrow.triangle.branch"
            default: "airplane.arrival"
            }
        case .likelyDelay: "exclamationmark.triangle.fill"
        case .cancelled: "xmark.octagon.fill"
        }
    }
}

public struct InboundAssessment: Hashable, Sendable {
    public let inbound: FlightStatus
    public let readiness: InboundReadiness

    public var reportedPosition: AircraftPosition? {
        guard !inbound.cancelled, inbound.times.isAirborne, inbound.times.gateArrival.actual == nil else { return nil }
        return inbound.position
    }

    public init(flight: FlightStatus, inbound: FlightStatus, at now: Date) {
        self.inbound = inbound
        readiness = InboundReadiness(
            phase: inbound.phase(at: now),
            arrival: inbound.arrival,
            departure: flight.times.gateDeparture.projected
        )
    }
}
