import Foundation
import Testing
@testable import SkylineCore

enum Fixtures {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "fixtures")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appending(path: name))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try SkylineAPI.decoder.decode(T.self, from: data(name))
    }
}

struct ScheduleCase: Decodable, CustomTestStringConvertible {
    struct Inbound: Decodable {
        var arrived: Bool
    }

    struct Poll: Decodable {
        var archive: Bool?
        var afterSeconds: Double?
        var includeInbound: Bool?

        enum CodingKeys: String, CodingKey {
            case archive
            case afterSeconds = "after_seconds"
            case includeInbound = "include_inbound"
        }

        var decision: PollDecision {
            archive == true ? .archive : .poll(after: afterSeconds!, includeInbound: includeInbound!)
        }
    }

    var name: String
    var now: Date
    var flightDate: FlightDate
    var cancelled: Bool
    var diverted: Bool
    var times: FlightTimes?
    var boarding: Date?
    var inbound: Inbound?
    var phase: FlightPhase?
    var poll: Poll

    enum CodingKeys: String, CodingKey {
        case name, now, cancelled, diverted, times, boarding, inbound, phase, poll
        case flightDate = "flight_date"
    }

    var testDescription: String { name }

    var status: FlightStatus? {
        guard let times else { return nil }
        return FlightStatus(
            ident: "UA123",
            cancelled: cancelled,
            diverted: diverted,
            inboundFAFlightID: inbound == nil ? nil : "UAL456-inbound",
            origin: Endpoint(code: "SFO"),
            destination: Endpoint(code: "EWR"),
            times: times,
            airlineBoardingTime: boarding
        )
    }

    var inboundStatus: FlightStatus? {
        guard let inbound, let times else { return nil }
        let arrival = times.gateDeparture.scheduled.addingTimeInterval(-60 * 60)
        return FlightStatus(
            ident: "UA456",
            origin: Endpoint(code: "LAX"),
            destination: Endpoint(code: "SFO"),
            times: FlightTimes(
                gateDeparture: EventTimes(scheduled: arrival.addingTimeInterval(-90 * 60)),
                takeoff: EventTimes(scheduled: arrival.addingTimeInterval(-80 * 60)),
                landing: EventTimes(scheduled: arrival.addingTimeInterval(-10 * 60)),
                gateArrival: EventTimes(scheduled: arrival, actual: inbound.arrived ? arrival : nil)
            )
        )
    }

    static func all() throws -> [ScheduleCase] {
        try Fixtures.decode([ScheduleCase].self, "schedule-cases.json")
    }
}

extension Date {
    static func iso(_ string: String) -> Date {
        try! Date(string, strategy: .iso8601)
    }
}
