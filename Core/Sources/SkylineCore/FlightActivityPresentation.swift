import Foundation

public struct LockScreenPresentation: Equatable, Sendable {
    public struct Metric: Equatable, Sendable {
        public var label: String
        public var value: Value

        public enum Value: Equatable, Sendable {
            case text(String)
            case countdown(target: Date, prefix: String?)
        }

        public init(label: String, value: Value) {
            self.label = label
            self.value = value
        }
    }

    public enum BannerTone: Equatable, Sendable {
        case green
        case blue
        case amber
        case red
    }

    public enum BannerDirection: Equatable, Sendable {
        case departure
        case arrival
        case none
    }

    public var left: Metric
    public var right: Metric
    public var bannerLeading: String
    public var bannerStatus: String?
    public var bannerDirection: BannerDirection
    public var bannerTone: BannerTone

    public init(
        content: FlightActivityContent,
        ident: String,
        scheduledDepartureTime: String,
        departureTime: String,
        arrivalTime: String,
        boardingTime: String
    ) {
        let depTerminal = Endpoint.normalizeTerminal(content.departureTerminal)
        let depGate = Self.trimmed(content.departureGate)
        let arrTerminal = Endpoint.normalizeTerminal(content.arrivalTerminal)
        let arrGate = Self.trimmed(content.arrivalGate)
        let bags = content.baggageClaim.flatMap(Wayfinding.normalizeBaggageClaim)

        let activeDelay: DelayStatus = switch content.phase {
        case .scheduled, .boarding, .cancelled:
            content.departureDelay
        case .taxiing, .enRoute, .diverted, .landed, .arrived:
            content.arrivalDelay
        }

        bannerTone = Self.tone(for: content.phase, delay: activeDelay)

        switch content.phase {
        case .scheduled:
            let boarding = content.boarding
            left = Metric(
                label: "Boards \(boarding.isApproximate ? "~" : "")\(boardingTime)",
                value: .countdown(target: boarding.start, prefix: "in ")
            )
            right = Self.departureLocationMetric(terminal: depTerminal, gate: depGate)
            bannerLeading = "\(departureTime) → \(arrivalTime)"
            bannerDirection = .departure
            bannerStatus = activeDelay.label.uppercased()

        case .boarding:
            left = Metric(
                label: "Boarding · departs",
                value: .countdown(target: content.departureDate, prefix: "in ")
            )
            right = Self.departureLocationMetric(terminal: depTerminal, gate: depGate)
            bannerLeading = "\(departureTime) → \(arrivalTime)"
            bannerDirection = .departure
            bannerStatus = activeDelay.label.uppercased()

        case .taxiing:
            left = Metric(
                label: "Taxiing · lands",
                value: .countdown(target: content.arrivalDate, prefix: "in ")
            )
            right = Self.arrivalLocationMetric(terminal: arrTerminal, gate: arrGate, baggageClaim: bags, prefixArr: true)
            bannerLeading = "\(departureTime) → \(arrivalTime)"
            bannerDirection = .arrival
            bannerStatus = activeDelay.label.uppercased()

        case .enRoute:
            left = Metric(
                label: "In flight · lands",
                value: .countdown(target: content.arrivalDate, prefix: "in ")
            )
            right = Self.arrivalLocationMetric(terminal: arrTerminal, gate: arrGate, baggageClaim: bags, prefixArr: true)
            bannerLeading = "\(departureTime) → \(arrivalTime)"
            bannerDirection = .arrival
            bannerStatus = activeDelay.label.uppercased()

        case .diverted:
            left = Metric(
                label: "Diverted · lands",
                value: .countdown(target: content.arrivalDate, prefix: "in ")
            )
            right = Self.arrivalLocationMetric(terminal: arrTerminal, gate: arrGate, baggageClaim: bags, prefixArr: true)
            bannerLeading = "\(departureTime) → \(arrivalTime)"
            bannerDirection = .arrival
            bannerStatus = activeDelay.label.uppercased()

        case .landed:
            left = Metric(label: "Landed", value: .text("Taxiing"))
            right = Self.arrivalLocationMetric(terminal: arrTerminal, gate: arrGate, baggageClaim: bags, prefixArr: false)
            bannerLeading = "\(departureTime) → \(arrivalTime)"
            bannerDirection = .arrival
            bannerStatus = activeDelay.label.uppercased()

        case .arrived:
            let gateMetric = Self.arrivedLocationMetric(terminal: arrTerminal, gate: arrGate)
            if let bags {
                left = gateMetric
                right = Metric(label: "Baggage", value: .text("Claim \(bags)"))
                bannerLeading = "Arrived \(arrivalTime)"
            } else {
                left = Metric(label: "Gate arrival", value: .text(arrivalTime))
                right = gateMetric
                bannerLeading = "Arrived"
            }
            bannerDirection = .arrival
            bannerStatus = activeDelay.label.uppercased()

        case .cancelled:
            let airlineName = FlightIdent(ident).map { Airlines.name(for: $0.airline) } ?? "the airline"
            left = Metric(label: "Status", value: .text("Cancelled"))
            right = Metric(label: "Originally", value: .text(scheduledDepartureTime))
            bannerLeading = "Check with \(airlineName)"
            bannerDirection = .none
            bannerStatus = nil
        }
    }

    private static func departureLocationMetric(terminal: String?, gate: String?) -> Metric {
        Metric(
            label: terminal.map { "Terminal \($0)" } ?? "Departure",
            value: .text(gate.map { "Gate \($0)" } ?? "Gate TBA")
        )
    }

    private static func arrivalLocationMetric(
        terminal: String?,
        gate: String?,
        baggageClaim: String?,
        prefixArr: Bool
    ) -> Metric {
        let termPrefix = prefixArr ? "Arr Terminal " : "Terminal "
        let compactTermPrefix = prefixArr ? "Arr T" : "T"

        if let gate {
            let label: String = switch (terminal, baggageClaim) {
            case (let terminal?, let bags?):
                "\(compactTermPrefix)\(terminal) · Bags \(bags)"
            case (let terminal?, nil):
                "\(termPrefix)\(terminal)"
            case (nil, let bags?):
                "Bags \(bags)"
            case (nil, nil):
                "Arrival"
            }
            return Metric(label: label, value: .text("Gate \(gate)"))
        }

        if let bags = baggageClaim {
            return Metric(
                label: terminal.map { "\(termPrefix)\($0)" } ?? "Baggage",
                value: .text("Claim \(bags)")
            )
        }

        if let terminal {
            return Metric(label: "Arrival", value: .text("Terminal \(terminal)"))
        }

        return Metric(label: "Arrival", value: .text("Gate TBA"))
    }

    private static func arrivedLocationMetric(terminal: String?, gate: String?) -> Metric {
        if let gate {
            return Metric(
                label: terminal.map { "Terminal \($0)" } ?? "Arrival",
                value: .text("Gate \(gate)")
            )
        }
        if let terminal {
            return Metric(label: "Arrival", value: .text("Terminal \(terminal)"))
        }
        return Metric(label: "Arrival", value: .text("At gate"))
    }

    private static func tone(for phase: FlightPhase, delay: DelayStatus) -> BannerTone {
        if phase == .cancelled || phase == .diverted {
            return .red
        }
        switch delay {
        case .delayed(let minutes) where minutes >= 15:
            return .red
        case .delayed:
            return .amber
        case .onTime, .early:
            switch phase {
            case .taxiing, .enRoute:
                return .blue
            case .scheduled, .boarding, .landed, .arrived, .cancelled, .diverted:
                return .green
            }
        }
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
