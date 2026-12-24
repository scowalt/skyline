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

    /// The icon in front of the banner's next step.
    public enum BannerSymbol: Equatable, Sendable {
        case walk
        case waiting
        case arrival
        case baggage
        case cancelled
    }

    public var left: Metric
    public var right: Metric
    /// What to do next, such as "Go to Gate 15".
    public var bannerLeading: String
    public var bannerSymbol: BannerSymbol
    public var bannerStatus: String?
    public var bannerDirection: BannerDirection
    public var bannerTone: BannerTone
    /// Whether the plane for this flight will be ready in time. Once boarding is due, shown only if the plane has yet to land.
    public var inbound: InboundReadiness?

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
        bannerStatus = activeDelay.label.uppercased()
        inbound = nil
        let postedBoarding = (content.boarding.isApproximate ? "~" : "") + boardingTime

        switch content.phase {
        case .scheduled:
            left = Metric(
                label: "Boards \(postedBoarding)",
                value: .countdown(target: content.boarding.start, prefix: "in ")
            )
            right = Self.departureMetric(terminal: depTerminal, departureTime: departureTime)
            (bannerSymbol, bannerLeading) = Self.gateStep(depGate)
            bannerDirection = .departure
            inbound = content.inboundReadiness

        case .boarding:
            let plane = content.inboundReadiness
            left = Metric(
                label: "\(Boarding.overdueLabel(plane: plane, time: postedBoarding)) · departs",
                value: .countdown(target: content.departureDate, prefix: "in ")
            )
            right = Self.departureMetric(terminal: depTerminal, departureTime: departureTime)
            (bannerSymbol, bannerLeading) = Self.gateStep(depGate)
            bannerDirection = .departure
            inbound = plane?.isYetToLand == true ? plane : nil
            if let seat = Self.trimmed(content.seat) { bannerLeading += " · Seat \(seat)" }

        case .taxiing, .enRoute, .diverted:
            let label = switch content.phase {
            case .taxiing: "Taxiing · lands"
            case .diverted: "Diverted · lands"
            default: "In flight · lands"
            }
            left = Metric(label: label, value: .countdown(target: content.arrivalDate, prefix: "in "))
            right = Metric(label: arrTerminal.map { "Arr Terminal \($0)" } ?? "Arrives", value: .text(arrivalTime))
            bannerSymbol = .arrival
            bannerLeading = arrGate.map { "Arrives Gate \($0)" } ?? "Arrival gate not posted yet"
            bannerDirection = .arrival

        case .landed:
            // A clock time, not a countdown: half of flights reach the gate after the airline's last estimate, so a countdown would sit at 0:00.
            left = Metric(label: "Taxiing · arrives", value: .text(arrivalTime))
            right = Self.arrivalLocationMetric(terminal: arrTerminal, gate: arrGate, fallback: Metric(label: "Arrival gate", value: .text("Not posted")))
            (bannerSymbol, bannerLeading) = Self.baggageStep(bags)
            bannerDirection = .arrival

        case .arrived:
            left = Metric(label: "Arrived", value: .text(arrivalTime))
            right = Self.arrivalLocationMetric(terminal: arrTerminal, gate: arrGate, fallback: Metric(label: "Arrival", value: .text("At gate")))
            (bannerSymbol, bannerLeading) = Self.baggageStep(bags)
            bannerDirection = .arrival

        case .cancelled:
            let airlineName = FlightIdent(ident).map { Airlines.name(for: $0.airline) } ?? "the airline"
            left = Metric(label: "Status", value: .text("Cancelled"))
            right = Metric(label: "Originally", value: .text(scheduledDepartureTime))
            bannerSymbol = .cancelled
            bannerLeading = "Check with \(airlineName)"
            bannerDirection = .none
            bannerStatus = nil
        }
    }

    private static func gateStep(_ gate: String?) -> (BannerSymbol, String) {
        gate.map { (.walk, "Go to Gate \($0)") } ?? (.waiting, "Gate not posted yet")
    }

    private static func baggageStep(_ bags: String?) -> (BannerSymbol, String) {
        (.baggage, bags.map { "Bags at Claim \($0)" } ?? "Bag claim not posted yet")
    }

    private static func departureMetric(terminal: String?, departureTime: String) -> Metric {
        Metric(label: terminal.map { "Terminal \($0) · departs" } ?? "Departs", value: .text(departureTime))
    }

    private static func arrivalLocationMetric(terminal: String?, gate: String?, fallback: Metric) -> Metric {
        if let gate {
            return Metric(label: terminal.map { "Terminal \($0)" } ?? "Arrival", value: .text("Gate \(gate)"))
        }
        if let terminal {
            return Metric(label: "Arrival", value: .text("Terminal \(terminal)"))
        }
        return fallback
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
