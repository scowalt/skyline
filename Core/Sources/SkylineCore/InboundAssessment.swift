import Foundation

public struct InboundAssessment: Hashable, Sendable {
    public enum Verdict: Hashable, Sendable {
        case atGate
        case onTrack(slackMinutes: Int)
        case likelyDelay(minutes: Int)
        case cancelled
    }

    public static let minimumTurn: TimeInterval = 35 * 60
    public static let alertThresholdMinutes = 10

    public let inbound: FlightStatus
    public let inboundPhase: FlightPhase
    public let readyAt: Date
    public let verdict: Verdict

    public init(flight: FlightStatus, inbound: FlightStatus, at now: Date) {
        self.inbound = inbound
        inboundPhase = inbound.phase(at: now)
        readyAt = inbound.arrival.addingTimeInterval(Self.minimumTurn)
        let slack = Int((flight.times.gateDeparture.projected.timeIntervalSince(readyAt) / 60).rounded())
        if inboundPhase == .cancelled {
            verdict = .cancelled
        } else if inboundPhase == .arrived {
            verdict = .atGate
        } else if -slack >= Self.alertThresholdMinutes {
            verdict = .likelyDelay(minutes: -slack)
        } else {
            verdict = .onTrack(slackMinutes: max(slack, 0))
        }
    }

    public var headline: String {
        switch verdict {
        case .atGate: "Your plane is at the gate"
        case .onTrack:
            switch inboundPhase {
            case .scheduled: "Inbound plane scheduled"
            case .boarding: "Your plane is boarding"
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
}
