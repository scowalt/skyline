import Foundation
import Testing
@testable import SkylineCore

private let lounges = [
    Lounge(airport: "JFK", name: "The Centurion Lounge", terminal: "4", location: "Gate B32", networks: [.amex]),
    Lounge(airport: "JFK", name: "Delta Sky Club", terminal: "4", location: "Gate B31", networks: [.amex], amexRequiresAirline: "DL"),
    Lounge(airport: "JFK", name: "Primeclass Lounge", terminal: "1", location: "Gate 7", networks: [.priorityPass]),
    Lounge(airport: "LAS", name: "The Centurion Lounge", terminal: nil, location: "Concourse D", networks: [.amex]),
]

private func departing(_ code: String, terminal: String?, airline: String) -> FlightStatus {
    var status = SampleFlights.all(now: Date())[0].status!
    status.origin = Endpoint(code: code, terminal: terminal)
    status.airlineIATA = airline
    return status
}

@Test func loungesInTheDepartureTerminalOnly() {
    let result = Lounges.departing(departing("JFK", terminal: "Terminal 4, Concourse B", airline: "UA"), in: lounges)
    #expect(result == .lounges(terminal: "4", [lounges[0]]))
}

@Test func skyClubCountsForAmexOnlyWhenFlyingDelta() {
    let result = Lounges.departing(departing("JFK", terminal: "4", airline: "DL"), in: lounges)
    #expect(result == .lounges(terminal: "4", [lounges[1], lounges[0]]))
    #expect(lounges[1].networks(flying: "UA").isEmpty)
}

@Test func connectedAirsideLoungesMatchAnyTerminal() {
    #expect(Lounges.departing(departing("LAS", terminal: "1", airline: "DL"), in: lounges) == .lounges(terminal: "1", [lounges[3]]))
}

@Test func internationalOnlyLoungesNeedAnInternationalFlight() {
    let vipOne = Lounge(airport: "JFK", name: "VIP ONE Lounge", terminal: "1", location: "Terminal 1", networks: [.amex, .priorityPass], internationalOnly: true)
    var status = departing("JFK", terminal: "1", airline: "TK")
    status.destination = Endpoint(code: "IST", icao: "LTFM")
    #expect(Lounges.departing(status, in: lounges + [vipOne]) == .lounges(terminal: "1", [lounges[2], vipOne]))
    for icao in ["KSFO", "PHNL", "TJSJ", nil] {
        status.destination = Endpoint(code: "XXX", icao: icao)
        #expect(Lounges.departing(status, in: lounges + [vipOne]) == .lounges(terminal: "1", [lounges[2]]))
    }
}

@Test func unknownTerminalWaitsAtMultiTerminalAirports() {
    #expect(Lounges.departing(departing("JFK", terminal: nil, airline: "AA"), in: lounges) == .awaitingTerminal)
}

@Test func unknownTerminalListsConnectedAirsideLounges() {
    #expect(Lounges.departing(departing("LAS", terminal: nil, airline: "AA"), in: lounges) == .lounges(terminal: nil, [lounges[3]]))
}

@Test func airportsOutsideTheDataset() {
    #expect(Lounges.departing(departing("BOI", terminal: "1", airline: "DL"), in: lounges) == .unknownAirport)
}

@Test func bundledDataIsWellFormed() {
    #expect(!LoungeData.all.isEmpty)
    for lounge in LoungeData.all {
        #expect(lounge.airport.count == 3 && !lounge.networks.isEmpty, "\(lounge.name)")
        #expect(lounge.terminal == Endpoint(code: lounge.airport, terminal: lounge.terminal).terminalKey, "\(lounge.name)")
    }
}
