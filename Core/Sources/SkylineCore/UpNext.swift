import Foundation

public enum UpNext {
    public static let recentArrivalWindow: TimeInterval = 60 * 60

    public static func flight(in flights: [TrackedFlight], at now: Date) -> TrackedFlight? {
        let sorted = flights.sorted { $0.sortDate < $1.sortDate }
        if let active = sorted.first(where: { $0.phase(at: now)?.isInProgress == true }) {
            return active
        }
        if let upcoming = sorted.first(where: { flight in
            guard let status = flight.status else { return flight.flightDate >= FlightDate(date: now, in: TimeZone(identifier: "UTC")!) }
            return status.phase(at: now) == .scheduled
        }) {
            return upcoming
        }
        return sorted.last { flight in
            guard let arrived = flight.status?.times.arrivalActual else { return false }
            return now.timeIntervalSince(arrived) < recentArrivalWindow
        }
    }

    public static func entryDates(for flights: [TrackedFlight], from now: Date, horizon: TimeInterval = 24 * 60 * 60) -> [Date] {
        let end = now.addingTimeInterval(horizon)
        let transitions = flights.compactMap(\.status).flatMap { status -> [Date?] in
            [
                status.boarding.start,
                status.departure,
                status.times.takeoff.best,
                status.arrival,
                (status.times.arrivalActual ?? status.arrival).addingTimeInterval(recentArrivalWindow),
                status.times.presumedGateArrival,
            ]
        }
        let upcoming = transitions.compactMap(\.self).filter { $0 > now && $0 <= end }
        return [now] + Array(Set(upcoming)).sorted()
    }

    public static func sections(_ flights: [TrackedFlight], at now: Date) -> (active: [TrackedFlight], upcoming: [TrackedFlight], past: [TrackedFlight]) {
        var active: [TrackedFlight] = []
        var upcoming: [TrackedFlight] = []
        var past: [TrackedFlight] = []
        for flight in flights.sorted(by: { $0.sortDate < $1.sortDate }) {
            switch flight.phase(at: now) {
            case .some(let phase) where phase.isInProgress: active.append(flight)
            case .some(.arrived), .some(.cancelled): past.append(flight)
            case .some(.scheduled), .none: upcoming.append(flight)
            case .some: upcoming.append(flight)
            }
        }
        return (active, upcoming, past.reversed())
    }
}
