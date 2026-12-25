import Foundation

public enum FlightPhase: String, Codable, Hashable, Sendable, CaseIterable {
    case scheduled
    /// The posted boarding time has passed. Boarding may not have started: see `Boarding.overdueLabel`.
    case boarding
    case taxiing
    case enRoute
    case landed
    case arrived
    case cancelled
    case diverted

    public init(status: FlightStatus, at now: Date) {
        let times = status.times
        if status.cancelled {
            self = .cancelled
        } else if status.diverted {
            self = .diverted
        } else if times.gateArrival.actual != nil {
            self = .arrived
        } else if let presumedGateArrival = times.presumedGateArrival {
            self = now >= presumedGateArrival ? .arrived : .landed
        } else if times.takeoff.actual != nil {
            self = .enRoute
        } else if times.gateDeparture.actual != nil {
            self = .taxiing
        } else if now >= status.boarding.start {
            self = .boarding
        } else {
            self = .scheduled
        }
    }

    public var isPreDeparture: Bool {
        self == .scheduled || self == .boarding
    }

    public var isInProgress: Bool {
        switch self {
        case .boarding, .taxiing, .enRoute, .landed, .diverted: true
        case .scheduled, .arrived, .cancelled: false
        }
    }

    public var isFinished: Bool {
        self == .arrived || self == .cancelled
    }

    public var label: String {
        switch self {
        case .scheduled: "Scheduled"
        case .boarding: "Boarding due"
        case .taxiing: "Departed gate"
        case .enRoute: "In flight"
        case .landed: "Landed"
        case .arrived: "Arrived"
        case .cancelled: "Cancelled"
        case .diverted: "Diverted"
        }
    }

    public var symbolName: String {
        switch self {
        case .scheduled: "clock"
        case .boarding: "figure.walk"
        case .taxiing: "arrow.right.to.line"
        case .enRoute: "airplane"
        case .landed: "airplane.arrival"
        case .arrived: "checkmark.circle.fill"
        case .cancelled: "xmark.octagon.fill"
        case .diverted: "arrow.triangle.branch"
        }
    }
}
