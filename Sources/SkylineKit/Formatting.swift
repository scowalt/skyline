import Foundation
import SkylineCore
import SwiftUI

extension Endpoint {
    public func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone ?? .current))
    }

    public func day(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: timeZone ?? .current).weekday(.abbreviated).month(.abbreviated).day())
    }

    public func weekday(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: timeZone ?? .current).weekday(.abbreviated))
    }
}

extension FlightActivityAttributes {
    public func originTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: originTimeZone ?? .current))
    }

    public func destinationTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: destinationTimeZone ?? .current))
    }
}

extension FlightStatus {
    /// The boarding start at the origin, "~5:45 PM" when the airline hasn't published one.
    public var boardingClock: String {
        (boarding.isApproximate ? "~" : "") + origin.time(boarding.start)
    }

    public static let approximateBoardingHelp = "The airline hasn't published a boarding time yet, so this is 40 minutes before departure, when boarding usually starts."
}

extension DelayStatus {
    public var tint: Color {
        switch self {
        case .onTime, .early: FlightColors.green
        case .delayed(let minutes) where minutes < 15: FlightColors.amber
        case .delayed: FlightColors.red
        }
    }
}

extension FlightPhase {
    public var tint: Color {
        switch self {
        case .scheduled: FlightColors.muted
        case .boarding, .taxiing: FlightColors.amber
        case .enRoute: FlightColors.accent
        case .landed, .arrived: FlightColors.green
        case .cancelled, .diverted: FlightColors.red
        }
    }
}

extension TrackedFlight {
    public func headline(at now: Date) -> String {
        guard let status else { return "Waiting for the airline" }
        let phase = status.phase(at: now)
        switch phase {
        case .scheduled:
            let boarding = status.boarding
            return "Boards in \(boarding.isApproximate ? "~" : "")\(DurationText.compact(boarding.start.timeIntervalSince(now)))"
        case .boarding:
            let boarding = Boarding.overdueLabel(plane: inboundAssessment(at: now)?.readiness)
            let until = status.departure.timeIntervalSince(now)
            return until > 0 ? "\(boarding) · departs in \(DurationText.compact(until))" : boarding
        case .taxiing:
            return "Taxiing · \(status.destination.code) at \(status.destination.time(status.arrival))"
        case .enRoute, .diverted:
            let remaining = status.arrival.timeIntervalSince(now)
            return remaining > 0 ? "\(phase.label) · lands in \(DurationText.compact(remaining))" : phase.label
        case .landed:
            return status.destination.gate.map { "Landed · taxiing to gate \($0)" } ?? "Landed"
        case .arrived:
            return status.destination.baggageClaim.map { "Arrived · bags at carousel \($0)" } ?? "Arrived"
        case .cancelled:
            return "Cancelled"
        }
    }
}
