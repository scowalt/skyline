import ActivityKit
import Foundation
import SkylineCore

public struct FlightActivityAttributes: ActivityAttributes {
    public typealias ContentState = FlightActivityContent

    public var flightID: String
    public var ident: String
    public var originCode: String
    public var destinationCode: String

    public init(flightID: String, ident: String, originCode: String, destinationCode: String) {
        self.flightID = flightID
        self.ident = ident
        self.originCode = originCode
        self.destinationCode = destinationCode
    }

    public init(flight: TrackedFlight, status: FlightStatus) {
        self.init(flightID: flight.id.rawValue, ident: flight.displayIdent, originCode: status.origin.code, destinationCode: status.destination.code)
    }
}
