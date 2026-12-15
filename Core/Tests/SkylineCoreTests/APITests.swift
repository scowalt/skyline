import Foundation
import Testing
@testable import SkylineCore

private let api = SkylineAPI(baseURL: URL(string: "https://skyline.example.workers.dev")!, token: "secret")

@Test func listRequestIsAuthenticated() {
    let request = api.listFlights()
    #expect(request.method == .get)
    #expect(request.url.absoluteString == "https://skyline.example.workers.dev/v1/flights")
    #expect(request.headers["Authorization"] == "Bearer secret")
    #expect(request.body == nil)
}

@Test func searchEncodesIdentAndDate() {
    let request = api.search(ident: "UA 123", date: FlightDate("2026-12-01")!)
    #expect(request.url.absoluteString == "https://skyline.example.workers.dev/v1/flights/search?ident=UA%20123&date=2026-12-01")
}

@Test func addFlightBodyUsesSnakeCaseContract() throws {
    let request = api.addFlight(AddFlightRequest(ident: "UA123", date: FlightDate("2026-12-01")!, faFlightID: "UAL123-1", seat: "14C"))
    #expect(request.method == .post)
    #expect(request.headers["Content-Type"] == "application/json")
    let body = try #require(request.body)
    #expect(String(decoding: body, as: UTF8.self) == #"{"date":"2026-12-01","fa_flight_id":"UAL123-1","ident":"UA123","seat":"14C","source":"app"}"#)
}

@Test func deviceRegistrationBodyUsesSnakeCaseContract() throws {
    let request = api.registerDevice(DeviceRegistration(deviceID: "dev-1", apnsToken: "abcd", liveActivityStartToken: nil, environment: .sandbox))
    let body = try #require(request.body)
    #expect(String(decoding: body, as: UTF8.self) == #"{"apns_token":"abcd","device_id":"dev-1","environment":"sandbox"}"#)
}

@Test func liveActivityRegistrationTargetsTheFlight() throws {
    let request = api.registerLiveActivity(flight: FlightID("flt_1"), deviceID: "dev-1", pushToken: "ff00")
    #expect(request.url.path == "/v1/flights/flt_1/live-activity")
    #expect(String(decoding: try #require(request.body), as: UTF8.self) == #"{"device_id":"dev-1","push_token":"ff00"}"#)
}

@Test func moveFlightPatchesTheFlightWithSnakeCaseBody() throws {
    let request = api.moveFlight(FlightID("flt_1"), to: MoveFlightRequest(ident: "UA1659", date: FlightDate("2026-12-04")!, faFlightID: "UA1659:2026-12-04:ORD:EWR"))
    #expect(request.method == .patch)
    #expect(request.url.path == "/v1/flights/flt_1")
    #expect(String(decoding: try #require(request.body), as: UTF8.self) == #"{"date":"2026-12-04","fa_flight_id":"UA1659:2026-12-04:ORD:EWR","ident":"UA1659"}"#)
}

@Test func refreshFlightPostsToRefreshEndpoint() {
    let request = api.refreshFlight(FlightID("flt_1"))
    #expect(request.method == .post)
    #expect(request.url.path == "/v1/flights/flt_1/refresh")
    #expect(request.body == nil)
}

@Test func deleteTargetsTheFlight() {
    let request = api.deleteFlight(FlightID("flt_1"))
    #expect(request.method == .delete)
    #expect(request.url.path == "/v1/flights/flt_1")
}

@Test func baseURLWithTrailingSlashStillBuildsCleanPaths() {
    let api = SkylineAPI(baseURL: URL(string: "https://skyline.example.workers.dev/")!, token: "t")
    #expect(api.listFlights().url.absoluteString == "https://skyline.example.workers.dev/v1/flights")
}

@Test(arguments: [
    (401, #"{"error":"unauthorized"}"#, SkylineAPIError.unauthorized),
    (404, #"{"error":"flight_not_found"}"#, .flightNotFound),
    (404, #"{"error":"not_found"}"#, .notFound),
    (400, #"{"error":"invalid_request","message":"date must be YYYY-MM-DD"}"#, .invalidRequest("date must be YYYY-MM-DD")),
    (422, #"{"error":"unsupported_airline","message":"Skyline can't look up DL flights yet."}"#, .invalidRequest("Skyline can't look up DL flights yet.")),
    (409, #"{"error":"already_tracked","message":"UA456 on 2026-12-01 is already tracked."}"#, .invalidRequest("UA456 on 2026-12-01 is already tracked.")),
    (502, #"{"error":"upstream_unavailable","message":"The airline did not answer."}"#, .airlineSlow),
    (502, #"{"error":"bad_gateway","message":"Nope."}"#, .invalidRequest("Nope.")),
    (503, "upstream", .server(status: 503)),
])
func mapsErrorResponses(status: Int, body: String, expected: SkylineAPIError) {
    #expect(throws: expected) {
        try SkylineAPI.check(HTTPResponse(status: status, body: Data(body.utf8)))
    }
}

@Test func garbageSuccessBodyIsUndecodable() {
    #expect(throws: SkylineAPIError.undecodable) {
        try SkylineAPI.decode(FlightsResponse.self, from: HTTPResponse(status: 200, body: Data("nope".utf8)))
    }
}

@Test func trackedFlightDecodesMoveHistoryAndToleratesItsAbsence() throws {
    let previous = try JSONDecoder().decode([PreviousFlight].self, from: Data(#"[{"ident":"UA1659","flight_date":"2026-12-04"}]"#.utf8))
    #expect(previous == [PreviousFlight(ident: "UA1659", flightDate: FlightDate("2026-12-04")!)])
    #expect(previous[0].displayIdent == "UA 1659")
    var flight = SampleFlights.all(now: .now)[0]
    #expect(flight.movedLabel == nil)
    flight.movedFrom = [PreviousFlight(ident: "AA2299", flightDate: FlightDate("2026-11-30")!)] + previous
    #expect(flight.movedLabel == "Moved from UA 1659 Dec 4")
}
