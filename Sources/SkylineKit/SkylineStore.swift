import Foundation
import SkylineCore

public enum SkylineAppGroup {
    public static let identifier = "group.com.scowalt.skyline"
}

public struct SkylineSnapshot: Codable, Sendable {
    public let updatedAt: Date
    public let flights: [Flight]

    public init(updatedAt: Date = Date(), flights: [Flight] = []) {
        self.updatedAt = updatedAt
        self.flights = flights
    }
}
