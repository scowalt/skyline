import Foundation

/// When boarding starts: the airline's time when it publishes one, else the usual lead before gate departure.
public struct Boarding: Hashable, Sendable {
    /// Matches `BOARDING_LEAD` in worker/src/status.ts.
    public static let usualLead: TimeInterval = 40 * 60

    public var start: Date
    /// The airline published no boarding time, so `start` is `usualLead` before departure.
    public var isApproximate: Bool

    public init(airline: Date?, departure: Date) {
        start = airline ?? departure.addingTimeInterval(-Self.usualLead)
        isApproximate = airline == nil
    }
}
