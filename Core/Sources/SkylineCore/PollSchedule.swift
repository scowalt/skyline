import Foundation

public enum PollDecision: Hashable, Sendable {
    case poll(after: TimeInterval, includeInbound: Bool)
    case archive
}

public enum PollSchedule {
    public static let farInterval: TimeInterval = 6 * 60 * 60
    public static let watchInterval: TimeInterval = 60 * 60
    public static let watchWindow: TimeInterval = 72 * 60 * 60
    public static let nearInterval: TimeInterval = 30 * 60
    public static let activeInterval: TimeInterval = 5 * 60
    public static let farWindow: TimeInterval = 24 * 60 * 60
    public static let activeWindow: TimeInterval = 3 * 60 * 60
    public static let archiveAfterArrival: TimeInterval = 30 * 60
    public static let staleAfterScheduledArrival: TimeInterval = 12 * 60 * 60
    public static let unresolvedHorizon: TimeInterval = 48 * 60 * 60

    public static func decision(status: FlightStatus?, inbound: FlightStatus?, flightDate: FlightDate, now: Date) -> PollDecision {
        guard let status else { return unresolved(flightDate: flightDate, now: now) }
        if status.cancelled { return .archive }
        if let archiveAt = status.times.gateArrival.actual?.addingTimeInterval(archiveAfterArrival) ?? status.times.presumedGateArrival {
            return now >= archiveAt ? .archive : .poll(after: activeInterval, includeInbound: false)
        }
        if now.timeIntervalSince(status.times.gateArrival.scheduled) >= staleAfterScheduledArrival { return .archive }
        let untilDeparture = status.departure.timeIntervalSince(now)
        if untilDeparture > watchWindow {
            return .poll(after: min(farInterval, untilDeparture - watchWindow), includeInbound: false)
        }
        if untilDeparture > farWindow {
            return .poll(after: min(watchInterval, untilDeparture - farWindow), includeInbound: false)
        }
        let inboundPending = status.inboundFAFlightID != nil && inbound?.times.gateArrival.actual == nil
        if untilDeparture > activeWindow {
            return .poll(after: min(nearInterval, untilDeparture - activeWindow), includeInbound: inboundPending)
        }
        return .poll(after: activeInterval, includeInbound: inboundPending)
    }

    private static func unresolved(flightDate: FlightDate, now: Date) -> PollDecision {
        let untilDay = flightDate.startOfDayUTC.timeIntervalSince(now)
        if -untilDay >= unresolvedHorizon { return .archive }
        return .poll(after: untilDay > unresolvedHorizon ? farInterval : nearInterval, includeInbound: false)
    }
}
