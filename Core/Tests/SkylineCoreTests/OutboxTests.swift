import Foundation
import Testing
@testable import SkylineCore

private let now = Date.iso("2026-12-01T18:00:00Z")
private let date = FlightDate(year: 2026, month: 12, day: 3)!

private func request(_ ident: String = "UA431") -> AddFlightRequest {
    AddFlightRequest(ident: ident, date: date, seat: "12A")
}

@Test func queuedAddShowsAPlaceholderUntilTheWorkerListsTheFlight() {
    var outbox = Outbox()
    let placeholder = outbox.add(request(), status: nil, at: now, id: "a")
    #expect(placeholder.id == FlightID("local_a"))
    #expect(placeholder.seat == "12A")
    #expect(outbox.applied(to: []) == [placeholder])
    #expect(outbox.isPending(placeholder.id))

    let stored = TrackedFlight(id: FlightID("flt_1"), ident: "UA431", flightDate: date, source: .app, createdAt: now, updatedAt: now)
    #expect(outbox.applied(to: [stored]) == [stored])
}

@Test func queuedAddsForceTheWorkerToStoreTheFlight() {
    var outbox = Outbox()
    outbox.add(request(), status: nil, at: now, id: "a")
    guard case .add(let sent, _) = outbox.changes[0] else { Issue.record(); return }
    #expect(sent.force == true)
}

@Test func deletingALocalFlightCancelsItsAdd() {
    var outbox = Outbox()
    let placeholder = outbox.add(request(), status: nil, at: now, id: "a")
    outbox.delete(placeholder.id)
    #expect(outbox.isEmpty)
}

@Test func queuedDeleteHidesTheFlightAndIsQueuedOnce() {
    var outbox = Outbox()
    let stored = TrackedFlight(id: FlightID("flt_1"), ident: "UA431", flightDate: date, source: .app, createdAt: now, updatedAt: now)
    outbox.delete(stored.id)
    outbox.delete(stored.id)
    #expect(outbox.changes == [.delete(stored.id)])
    #expect(outbox.applied(to: [stored]).isEmpty)
}

@Test func outboxSurvivesEncoding() throws {
    var outbox = Outbox()
    outbox.add(request(), status: SampleFlights.tomorrow(now: now).status, at: now, id: "a")
    outbox.delete(FlightID("flt_9"))
    let data = try SkylineAPI.encoder.encode(outbox)
    #expect(try SkylineAPI.decoder.decode(Outbox.self, from: data) == outbox)
}

@Test func drainStopsAtTheFirstChangeThatCanSucceedLater() async {
    let changes: [PendingChange] = [.delete(FlightID("a")), .delete(FlightID("b")), .delete(FlightID("c"))]
    let drain = await Outbox.drain(changes) { change throws(SkylineAPIError) in
        if change == .delete(FlightID("b")) { throw .offline }
    }
    #expect(drain.sent == [.delete(FlightID("a"))])
    #expect(drain.stalled == .offline)
}

@Test func drainCountsAMissingFlightAsDeletedAndDropsRefusedAdds() async {
    var outbox = Outbox()
    outbox.add(request("ZZ1"), status: nil, at: now, id: "a")
    let add = outbox.changes[0]
    let drain = await Outbox.drain([.delete(FlightID("gone")), add]) { change throws(SkylineAPIError) in
        if case .delete = change { throw .notFound }
        throw .invalidRequest("Unknown airline.")
    }
    #expect(drain.sent == [.delete(FlightID("gone"))])
    #expect(drain.rejected == [add])
    #expect(drain.lastRejection == .invalidRequest("Unknown airline."))
    #expect(drain.stalled == nil)
}
