import Foundation

public struct FlightSummaryPresentation: Sendable {
    public struct Metric: Sendable {
        public let label: String
        public let value: AttributedString

        init(_ label: String, _ value: String?) {
            self.label = label
            self.value = AttributedString(value ?? "—")
        }

        init(_ label: String, _ time: Date, at airport: Endpoint, locale: Locale) {
            self.label = label
            let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: airport.timeZone ?? .current)
            value = time.formatted(style.attributedStyle)
        }
    }

    public struct Event: Sendable {
        public let label: String
        public let rowLabel: String
        public let clock: String?
        public let isWarning: Bool

        init(_ label: String, rowLabel: String? = nil, clock: String? = nil, warning: Bool = false) {
            self.label = label
            self.rowLabel = rowLabel ?? label
            self.clock = clock
            isWarning = warning
        }
    }

    public let event: Event
    public let delay: DelayStatus?
    public let metrics: [Metric]
    public let rowDetails: String
    public let inboundRisk: String?

    public init(flight: TrackedFlight, now: Date, locale: Locale = .current) {
        let seat = flight.seat.map { "Seat \($0)" }
        func day(_ date: Date, in zone: TimeZone) -> String {
            date.formatted(Date.FormatStyle(locale: locale, timeZone: zone).weekday(.abbreviated).month(.abbreviated).day())
        }
        guard let status = flight.status else {
            event = Event("Waiting for the airline")
            delay = nil
            metrics = []
            let date = day(flight.flightDate.startOfDayUTC, in: .gmt)
            rowDetails = [date, seat].compactMap { $0 }.joined(separator: " · ")
            inboundRisk = nil
            return
        }

        let phase = status.phase(at: now)
        let inbound = flight.inboundAssessment(at: now)
        inboundRisk = Self.risk(inbound, boarding: status.boarding)
        let origin = status.origin
        let destination = status.destination
        let eventTime: Date
        let airport: Endpoint
        let gate: String?

        switch phase {
        case .scheduled, .boarding:
            let boarding = status.boarding
            let prefix = boarding.isApproximate ? "~" : ""
            let clock = prefix + Self.clock(boarding.start, at: origin, locale: locale)
            if phase == .scheduled {
                let remaining = Self.remaining(until: boarding.start, now: now)
                event = Event("Boarding in \(prefix)\(remaining)", rowLabel: "Boarding", clock: clock)
            } else {
                let plane = inbound?.readiness
                event = Event(Boarding.overdueLabel(plane: plane), clock: clock, warning: plane?.isYetToLand == true)
            }
            eventTime = boarding.start
            airport = origin
            gate = origin.gate
            delay = status.scheduleOnly || now >= status.departure ? nil : status.times.gateDeparture.delay
            metrics = [
                Metric("Gate", gate),
                Metric("Seat", flight.seat),
                Metric(now < status.departure ? "Departs" : "Departure due", status.departure, at: origin, locale: locale),
                Metric("Arrives", status.arrival, at: destination, locale: locale),
            ]

        case .cancelled:
            eventTime = status.times.gateDeparture.scheduled
            airport = origin
            gate = nil
            event = Event("Cancelled", clock: Self.clock(eventTime, at: origin, locale: locale), warning: true)
            delay = nil
            metrics = []

        case .diverted:
            let departure = status.times.gateDeparture
            eventTime = departure.actual ?? departure.scheduled
            airport = origin
            gate = nil
            let label = departure.actual == nil ? "Scheduled" : "Departed"
            let time = Self.clock(eventTime, at: origin, locale: locale)
            event = Event("Diverted", clock: "\(label) \(time)", warning: true)
            delay = nil
            metrics = []

        case .taxiing, .enRoute, .landed, .arrived:
            airport = destination
            gate = destination.gate
            let overdue = phase != .arrived && now >= status.arrival
            let presumed = phase == .arrived && status.times.gateArrival.actual == nil
            eventTime = presumed ? status.times.landing.best : status.arrival
            let clock = Self.clock(eventTime, at: destination, locale: locale, showZone: true)
            if presumed {
                event = Event("Arrived · landed at", rowLabel: "Landed", clock: clock)
            } else if phase == .arrived {
                event = Event("Arrived at gate", rowLabel: "Arrived", clock: clock)
            } else if overdue {
                let phaseName = phase == .taxiing ? "Taxiing" : phase.label
                event = Event("\(phaseName) · gate ETA passed", clock: clock, warning: true)
            } else if phase == .landed || phase == .taxiing {
                let name = phase == .landed ? "Landed" : "Taxiing"
                event = Event("\(name) · gate arrival", rowLabel: "\(name) · gate ETA", clock: clock)
            } else {
                let remaining = Self.remaining(until: status.arrival, now: now)
                event = Event("At the gate in \(remaining)", rowLabel: "In flight · gate ETA", clock: clock)
            }
            delay = overdue || presumed ? nil : status.times.gateArrival.delay
            let lastMetric = phase == .landed || phase == .arrived
                ? Metric("Bags", destination.baggageClaim.flatMap(Wayfinding.normalizeBaggageClaim))
                : Metric("Landing", status.times.landing.best, at: destination, locale: locale)
            metrics = [Metric("Terminal", destination.terminalKey), Metric("Arrival gate", gate), lastMetric]
        }

        let date = day(eventTime, in: airport.timeZone ?? .current)
        rowDetails = [date, gate.map { "Gate \($0)" }, seat].compactMap { $0 }.joined(separator: " · ")
    }

    private static func clock(_ date: Date, at airport: Endpoint, locale: Locale, showZone: Bool = false) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: airport.timeZone ?? .current)
        return date.formatted(showZone ? style.timeZone(.genericName(.short)) : style)
    }

    private static func remaining(until date: Date, now: Date) -> String {
        let interval = date.timeIntervalSince(now)
        return interval < 60 ? "<1m" : DurationText.compact(interval)
    }

    private static func risk(_ assessment: InboundAssessment?, boarding: Boarding) -> String? {
        guard let assessment else { return nil }
        let plane = assessment.readiness
        if plane.phase == .diverted { return "Inbound flight diverted" }
        switch plane.verdict {
        case .cancelled: return "Inbound flight cancelled"
        case .likelyDelay(let minutes): return "Inbound delay risk · \(DurationText.compact(minutes: minutes))"
        case .onTrack where plane.isYetToLand && assessment.inbound.arrival > boarding.start:
            return "Boarding may be delayed"
        case .atGate, .onTrack: return nil
        }
    }
}
