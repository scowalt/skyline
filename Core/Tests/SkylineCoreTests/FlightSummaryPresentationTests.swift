import Foundation
import Testing
@testable import SkylineCore

struct FlightSummaryPresentationTests {
    let now = Date.iso("2026-07-25T16:40:00Z")

    private func summary(_ flight: TrackedFlight, at date: Date? = nil) -> FlightSummaryPresentation {
        FlightSummaryPresentation(flight: flight, now: date ?? now, locale: Locale(identifier: "en_US"))
    }

    @Test func postedBoardingAndBothGateTimesUseAirportLocalTime() {
        let presentation = summary(SampleFlights.delayedInbound(now: now))
        #expect(presentation.event.label == "Boarding in 1h 25m")
        #expect(presentation.event.clock?.normalizedSpaces == "11:05 AM")
        #expect(presentation.delay == .delayed(minutes: 20))
        #expect(presentation.metrics.map(\.label) == ["Gate", "Seat", "Departs", "Arrives"])
        #expect(presentation.metrics.map { String($0.value.characters).normalizedSpaces } == ["F14", "7A", "11:50 AM", "6:05 PM"])
        #expect(presentation.inboundRisk == "Inbound delay risk · 30m")
        #expect(presentation.rowDetails == "Sat, Jul 25 · Gate F14 · Seat 7A")
    }

    @Test func boardingEstimateStaysApproximateAndNeverConfirmsBoarding() {
        let flight = SampleFlights.tomorrow(now: now)
        let upcoming = summary(flight)
        #expect(upcoming.event.label == "Boarding in ~1d 1h")
        #expect(upcoming.event.clock?.normalizedSpaces == "~1:00 PM")
        #expect(upcoming.event.rowLabel == "Boarding")
        let due = summary(flight, at: .iso("2026-07-26T18:01:00Z"))
        #expect(due.event.label == "Boarding due")
        #expect(due.event.clock?.normalizedSpaces == "~1:00 PM")
    }

    @Test func midnightDepartureShowsThePreviousBoardingDayAndTheFullGate() {
        var flight = SampleFlights.tomorrow(now: now)
        flight.status?.times.gateDeparture.scheduled = .iso("2026-07-26T05:20:00Z")
        flight.status?.origin.gate = "B10 South"
        let presentation = FlightSummaryPresentation(flight: flight, now: now, locale: Locale(identifier: "en_GB"))
        #expect(presentation.event.clock == "~23:40")
        #expect(presentation.rowDetails.contains("Sat"))
        #expect(presentation.rowDetails.contains("Gate B10 South"))
        #expect(presentation.metrics.first?.value == AttributedString("B10 South"))
    }

    @Test func boardingWaitsOnTheInboundPlaneUntilTouchdown() {
        var flight = SampleFlights.delayedInbound(now: now)
        let posted = Date.iso("2026-07-25T18:05:00Z")
        #expect(summary(flight, at: posted).event.label == "Boarding delayed")
        flight.inbound?.times.landing.actual = posted
        #expect(summary(flight, at: posted).event.label == "Boarding due")
        flight.inbound?.cancelled = true
        #expect(summary(flight).inboundRisk == "Inbound flight cancelled")
    }

    @Test func inFlightCountsDownToGateArrivalNotTouchdown() {
        let flight = SampleFlights.inFlight(now: now)
        let presentation = summary(flight)
        #expect(presentation.event.label == "At the gate in 2h 42m")
        #expect(presentation.event.clock?.normalizedSpaces == "3:22 PM ET")
        #expect(presentation.delay == .early(minutes: 8))
        #expect(presentation.metrics.map(\.label) == ["Terminal", "Arrival gate", "Landing"])
        #expect(presentation.metrics.map { String($0.value.characters).normalizedSpaces } == ["4", "B32", "3:08 PM"])
        #expect(presentation.rowDetails == "Sat, Jul 25 · Gate B32 · Seat 21C")
        let overdue = summary(flight, at: .iso("2026-07-25T19:23:00Z"))
        #expect(overdue.event.label == "In flight · gate ETA passed")
        #expect(overdue.delay == nil)
    }

    @Test func taxiingOutDoesNotShowBagsAndTouchdownDoes() {
        var flight = SampleFlights.inFlight(now: now)
        flight.status?.times.takeoff.actual = nil
        #expect(summary(flight).event.label == "Taxiing · gate arrival")
        #expect(summary(flight).metrics.last?.label == "Landing")
        flight.status?.times.takeoff.actual = .iso("2026-07-25T14:48:00Z")
        let landing = Date.iso("2026-07-25T19:10:00Z")
        flight.status?.times.landing.actual = landing
        let landed = summary(flight, at: landing)
        #expect(landed.event.label == "Landed · gate arrival")
        #expect(landed.metrics.last?.label == "Bags")
        #expect(landed.metrics.last?.value == AttributedString("6"))
        let later = Date.iso("2026-07-25T20:30:00Z")
        let presumed = summary(flight, at: later)
        #expect(presumed.event.label == "Arrived · landed at")
        #expect(presumed.event.clock?.normalizedSpaces == "3:10 PM ET")
        flight.status?.times.gateArrival.actual = .iso("2026-07-25T19:25:00Z")
        let arrived = summary(flight, at: later)
        #expect(arrived.event.label == "Arrived at gate")
        #expect(arrived.event.clock?.normalizedSpaces == "3:25 PM ET")
    }

    @Test func disruptedOrUnknownFlightsDoNotDirectYouToTheGate() {
        var flight = SampleFlights.delayedInbound(now: now)
        flight.status?.cancelled = true
        let cancelled = summary(flight)
        #expect(cancelled.event.label == "Cancelled")
        #expect(cancelled.event.clock?.normalizedSpaces == "11:30 AM")
        #expect(cancelled.metrics.isEmpty)
        #expect(cancelled.inboundRisk == nil)
        flight = SampleFlights.inFlight(now: now)
        flight.status?.diverted = true
        let diverted = summary(flight)
        #expect(diverted.event.label == "Diverted")
        #expect(diverted.event.clock?.normalizedSpaces == "Departed 7:30 AM")
        #expect(diverted.metrics.isEmpty)
        flight.status = nil
        let waiting = summary(flight)
        #expect(waiting.event.label == "Waiting for the airline")
        #expect(waiting.event.clock == nil)
        #expect(waiting.rowDetails == "Sat, Jul 25 · Seat 21C")
    }
}

private extension String {
    var normalizedSpaces: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
