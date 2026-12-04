import ActivityKit
import Foundation
import SkylineCore

public struct FlightActivityAttributes: ActivityAttributes {
    public typealias ContentState = FlightActivityContent

    public var flightID: String
    public var ident: String
    public var originCode: String
    public var destinationCode: String
    public var originTimezone: String?
    public var destinationTimezone: String?

    public init(
        flightID: String,
        ident: String,
        originCode: String,
        destinationCode: String,
        originTimezone: String? = nil,
        destinationTimezone: String? = nil
    ) {
        self.flightID = flightID
        self.ident = ident
        self.originCode = originCode
        self.destinationCode = destinationCode
        self.originTimezone = originTimezone
        self.destinationTimezone = destinationTimezone
    }

    public init(flight: TrackedFlight, status: FlightStatus) {
        self.init(
            flightID: flight.id.rawValue,
            ident: flight.displayIdent,
            originCode: status.origin.code,
            destinationCode: status.destination.code,
            originTimezone: status.origin.timezone,
            destinationTimezone: status.destination.timezone
        )
    }

    public var originTimeZone: TimeZone? { originTimezone.flatMap(TimeZone.init(identifier:)) }
    public var destinationTimeZone: TimeZone? { destinationTimezone.flatMap(TimeZone.init(identifier:)) }
}
