import Foundation
import Testing
@testable import SkylineCore

@Test func decodesTheWorkerFlightsResponse() throws {
    let response = try Fixtures.decode(FlightsResponse.self, "flights-response.json")
    let flight = try #require(response.flights.first)
    #expect(flight.id == FlightID("flt_3k9x2m"))
    #expect(flight.flightDate == FlightDate(year: 2026, month: 12, day: 1))
    #expect(flight.source == .scobot)
    #expect(flight.seat == "14C")
    #expect(flight.displayIdent == "UA 123")
    let status = try #require(flight.status)
    #expect(status.airlineName == "United")
    #expect(status.origin.gate == "F12")
    #expect(status.destination.baggageClaim == "4")
    #expect(status.origin.coordinate == GeoPoint(latitude: 37.6189, longitude: -122.375))
    #expect(status.times.gateDeparture.actual == .iso("2026-12-01T18:05:00Z"))
    #expect(status.times.gateArrival.estimated == .iso("2026-12-01T20:55:00Z"))
    #expect(status.position?.altitudeFeet == 36000)
    #expect(status.inboundFAFlightID == "UAL456-1795990000-airline-0456")
    #expect(status.phase(at: .iso("2026-12-01T19:10:00Z")) == .enRoute)
    #expect(status.boarding.start == .iso("2026-12-01T17:20:00Z"))
    #expect(!status.boarding.isApproximate)
}

@Test func statusStoredBeforeBoardingTimeExistedDecodes() throws {
    var object = try #require(try JSONSerialization.jsonObject(with: Fixtures.data("flights-response.json")) as? [String: Any])
    var flights = try #require(object["flights"] as? [[String: Any]])
    var status = try #require(flights[0]["status"] as? [String: Any])
    status.removeValue(forKey: "boarding_time")
    flights[0]["status"] = status
    object["flights"] = flights
    let response = try SkylineAPI.decoder.decode(FlightsResponse.self, from: JSONSerialization.data(withJSONObject: object))
    let boarding = try #require(response.flights.first?.status?.boarding)
    #expect(boarding.start == .iso("2026-12-01T17:25:00Z"))
    #expect(boarding.isApproximate)
}

@Test func liveActivityContentMatchesSharedFixture() throws {
    struct Fixture: Decodable {
        var now: Date
        var status: FlightStatus
        var seat: String
        var content: FlightActivityContent
    }
    let fixture = try Fixtures.decode(Fixture.self, "live-activity-content.json")
    #expect(FlightActivityContent(status: fixture.status, inbound: nil, seat: fixture.seat, at: fixture.now) == fixture.content)
}

@Test func liveActivityContentCarriesTheInboundPlaneFromTheSharedFixture() throws {
    struct Fixture: Decodable {
        var now: Date
        var status: FlightStatus
        var inbound: FlightStatus
        var seat: String
        var content: FlightActivityContent
    }
    let fixture = try Fixtures.decode(Fixture.self, "live-activity-inbound.json")
    let content = FlightActivityContent(status: fixture.status, inbound: fixture.inbound, seat: fixture.seat, at: fixture.now)
    #expect(content == fixture.content)
    #expect(content.inboundReadiness?.verdict == .onTrack(slackMinutes: 25))
}

@Test func liveActivityContentDecodesWithActivityKitDefaultDecoder() throws {
    let data = try Fixtures.data("live-activity-content.json")
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let contentData = try JSONSerialization.data(withJSONObject: try #require(object["content"]))
    let content = try JSONDecoder().decode(FlightActivityContent.self, from: contentData)
    #expect(content.departureDate == .iso("2026-12-01T18:05:00Z"))
    #expect(content.departureDelay == .delayed(minutes: 5))
    #expect(content.arrivalDelay == .early(minutes: 5))
    #expect(content.boarding.start == .iso("2026-12-01T17:20:00Z"))
    #expect(!content.boarding.isApproximate)
}

@Test func liveActivityContentFromBeforeBoardingTimeAndSeatExistedFallsBack() throws {
    let data = try Fixtures.data("live-activity-content.json")
    let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    var content = try #require(object["content"] as? [String: Any])
    content.removeValue(forKey: "airlineBoarding")
    content.removeValue(forKey: "seat")
    let decoded = try JSONDecoder().decode(FlightActivityContent.self, from: JSONSerialization.data(withJSONObject: content))
    #expect(decoded.boarding.start == .iso("2026-12-01T17:25:00Z"))
    #expect(decoded.boarding.isApproximate)
    #expect(decoded.seat == nil)
}

@Test func trackedFlightRoundTripsThroughTheAPICoders() throws {
    let flights = SampleFlights.all(now: .iso("2026-12-01T18:00:00Z"))
    let data = try SkylineAPI.encoder.encode(flights)
    #expect(try SkylineAPI.decoder.decode([TrackedFlight].self, from: data) == flights)
}

@Test func unresolvedFlightsDecodeWithNullStatus() throws {
    let json = """
    {"id":"flt_x","ident":"AA100","flight_date":"2027-01-05","source":"email","confirmation_code":null,"seat":null,"notes":null,"archived":false,"status":null,"inbound":null,"last_polled_at":null,"created_at":"2026-11-20T03:12:00Z","updated_at":"2026-11-20T03:12:00Z"}
    """
    let flight = try SkylineAPI.decoder.decode(TrackedFlight.self, from: Data(json.utf8))
    #expect(flight.status == nil)
    #expect(flight.source == .other("email"))
    #expect(flight.airlineName == "American")
    #expect(flight.sortDate == .iso("2027-01-05T00:00:00Z"))
}

@Test func flightDateRejectsImpossibleDates() {
    #expect(FlightDate("2026-02-29") == nil)
    #expect(FlightDate("2028-02-29") != nil)
    #expect(FlightDate("2026-13-01") == nil)
    #expect(FlightDate("2026-1-01") == nil)
    #expect(FlightDate("2026-12-01")?.description == "2026-12-01")
}

@Test func flightDateUsesTheOriginTimeZone() {
    let lateEvening = Date.iso("2026-12-02T06:30:00Z")
    #expect(FlightDate(date: lateEvening, in: TimeZone(identifier: "America/Los_Angeles")!).description == "2026-12-01")
    #expect(FlightDate(date: lateEvening, in: TimeZone(identifier: "UTC")!).description == "2026-12-02")
}

@Test(arguments: [
    ("UA123", "UA", "123"),
    ("ua 123", "UA", "123"),
    ("UAL123", "UAL", "123"),
    ("B6 615", "B6", "615"),
    ("9E-3301", "9E", "3301"),
    ("DL2410", "DL", "2410"),
])
func parsesFlightIdents(raw: String, airline: String, number: String) throws {
    let ident = try #require(FlightIdent(raw))
    #expect(ident.airline == airline)
    #expect(ident.number == number)
}

@Test(arguments: ["", "UA", "123", "UA12345", "U$123", "UA12A"])
func rejectsMalformedIdents(raw: String) {
    #expect(FlightIdent(raw) == nil)
}
