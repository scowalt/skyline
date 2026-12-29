import Foundation
import Testing
@testable import SkylineCore

private let now = Date.iso("2026-12-01T18:00:00Z")

@Test func delayStatusCategorizesEarlyOnTimeAndDelayed() {
    #expect(DelayStatus(scheduled: now, estimatedOrActual: nil) == .onTime)
    #expect(DelayStatus(scheduled: now, estimatedOrActual: now.addingTimeInterval(240)) == .onTime)
    #expect(DelayStatus(scheduled: now, estimatedOrActual: now.addingTimeInterval(900)) == .delayed(minutes: 15))
    #expect(DelayStatus(scheduled: now, estimatedOrActual: now.addingTimeInterval(-600)) == .early(minutes: 10))
    #expect(DelayStatus.delayed(minutes: 95).label == "1h 35m late")
    #expect(DelayStatus.early(minutes: 60).label == "1h early")
}

@Test func compactDurations() {
    #expect(DurationText.compact(minutes: 0) == "0m")
    #expect(DurationText.compact(minutes: 59) == "59m")
    #expect(DurationText.compact(minutes: 120) == "2h")
    #expect(DurationText.compact(minutes: -125) == "2h 5m")
    #expect(DurationText.compact(minutes: 36 * 60 + 20) == "1d 12h")
    #expect(DurationText.compact(minutes: 48 * 60) == "2d")
}

@Test func greatCircleEndpointsAndMidpoint() {
    let sfo = SampleAirports.sfo.coordinate!
    let jfk = SampleAirports.jfk.coordinate!
    let path = Geo.greatCircle(sfo, jfk, segments: 10)
    #expect(path.count == 11)
    #expect(abs(path.first!.latitude - sfo.latitude) < 1e-9)
    #expect(abs(path.last!.longitude - jfk.longitude) < 1e-9)
    let distance = Geo.distanceMiles(sfo, jfk)
    #expect(abs(distance - 2580) < 15)
    let mid = Geo.interpolate(sfo, jfk, fraction: 0.5)
    #expect(mid.latitude > max(sfo.latitude, jfk.latitude))
    #expect(abs(Geo.distanceMiles(sfo, mid) - distance / 2) < 1)
}

@Test func bearingPointsEastboundAcrossTheUS() {
    let bearing = Geo.bearing(SampleAirports.sfo.coordinate!, SampleAirports.jfk.coordinate!)
    #expect(bearing > 60 && bearing < 75)
}

@Test func aircraftFixPrefersReportedPosition() {
    let flight = SampleFlights.inFlight(now: now)
    let fix = AircraftFix(status: flight.status!, at: now)
    #expect(fix.heading == 96)
    guard case .reported = fix.source else {
        Issue.record("expected a reported fix")
        return
    }
}

@Test func aircraftFixEstimatesAlongTheRouteWithoutPosition() {
    var status = SampleFlights.inFlight(now: now).status!
    status.position = nil
    status.progressPercent = 50
    let fix = AircraftFix(status: status, at: now)
    #expect(fix.source == .estimated)
    let expected = Geo.interpolate(SampleAirports.sea.coordinate!, SampleAirports.jfk.coordinate!, fraction: 0.5)
    #expect(abs(fix.coordinate.latitude - expected.latitude) < 1e-9)
}

@Test func progressFallsBackToElapsedTimeWhenProgressIsMissing() {
    var status = SampleFlights.inFlight(now: now).status!
    status.progressPercent = nil
    let takeoff = status.times.takeoff.best
    let landing = status.times.landing.best
    let halfway = takeoff.addingTimeInterval(landing.timeIntervalSince(takeoff) / 2)
    #expect(abs(status.progress(at: halfway) - 0.5) < 1e-9)
    #expect(SampleFlights.landed(now: now).status!.progress(at: now) == 1)
    #expect(SampleFlights.tomorrow(now: now).status!.progress(at: now) == 0)
}

@Test func inboundAssessmentFlagsTheLateInboundInDemoData() throws {
    let flight = SampleFlights.delayedInbound(now: now)
    let assessment = try #require(flight.inboundAssessment(at: now))
    #expect(assessment.readiness.verdict == .likelyDelay(minutes: 30))
    #expect(assessment.readiness.phase == .enRoute)
    #expect(assessment.readiness.headline == "Your plane is running 30m behind")
    let report = try #require(assessment.reportedPosition)
    let takeoff = try #require(assessment.inbound.times.takeoff.actual)
    #expect(takeoff < report.timestamp && report.timestamp <= now)
    #expect(report.reportAge(at: now) == "2 min ago")
}

@Test func inboundPositionUsesTheLatestReportAndItsOwnTimestamp() throws {
    var flight = SampleFlights.delayedInbound(now: now)
    flight.inbound?.times.gateDeparture.actual = now.addingTimeInterval(-55 * 60)
    flight.inbound?.times.takeoff.actual = now.addingTimeInterval(-40 * 60)
    flight.inbound?.position = AircraftPosition(
        coordinate: GeoPoint(latitude: 35.1, longitude: -119.5),
        heading: 302,
        timestamp: now.addingTimeInterval(-20 * 60)
    )
    let first = try #require(flight.inboundAssessment(at: now)?.reportedPosition)
    #expect(first.coordinate == GeoPoint(latitude: 35.1, longitude: -119.5))
    #expect(first.heading(toward: SampleAirports.sfo.coordinate) == 302)
    #expect(first.reportAge(at: now) == "20 min ago")
    #expect(first.reportAge(at: now.addingTimeInterval(45 * 60)) == "1h 5m ago")

    flight.inbound?.position = AircraftPosition(
        coordinate: GeoPoint(latitude: 36.2, longitude: -120.7),
        timestamp: now.addingTimeInterval(-30)
    )
    let latest = try #require(flight.inboundAssessment(at: now)?.reportedPosition)
    #expect(latest.coordinate == GeoPoint(latitude: 36.2, longitude: -120.7))
    #expect(latest.reportAge(at: now) == "just now")
    #expect(latest.reportAge(at: now.addingTimeInterval(90)) == "2 min ago")
    #expect((310...320).contains(latest.heading(toward: SampleAirports.sfo.coordinate)))
}

@Test func inboundPositionRequiresAnAirborneReportButReadinessDoesNot() throws {
    let flight = SampleFlights.delayedInbound(now: now)
    func withoutMarker(_ change: (inout FlightStatus) -> Void) throws {
        var inbound = try #require(flight.inbound)
        change(&inbound)
        var copy = flight
        copy.inbound = inbound
        let assessment = try #require(copy.inboundAssessment(at: now))
        #expect(assessment.reportedPosition == nil)
    }

    try withoutMarker { $0.position = nil }
    try withoutMarker { $0.times.takeoff.actual = nil }
    try withoutMarker { $0.times.landing.actual = now }
    try withoutMarker { $0.times.gateArrival.actual = now }
    try withoutMarker { $0.cancelled = true }
}

@Test func inboundAssessmentAtGateAndOnTrack() {
    let flight = SampleFlights.delayedInbound(now: now)
    var inbound = flight.inbound!
    inbound.times.gateArrival.actual = now
    #expect(InboundAssessment(flight: flight.status!, inbound: inbound, at: now).readiness.verdict == .atGate)
    inbound.times.gateArrival.actual = nil
    inbound.times.gateArrival.estimated = flight.status!.times.gateDeparture.projected.addingTimeInterval(-60 * 60)
    #expect(InboundAssessment(flight: flight.status!, inbound: inbound, at: now).readiness.verdict == .onTrack(slackMinutes: 25))
    inbound.cancelled = true
    #expect(InboundAssessment(flight: flight.status!, inbound: inbound, at: now).readiness.verdict == .cancelled)
}

@Test func inboundAssessmentHeadlineReflectsInboundPhase() {
    let flight = SampleFlights.delayedInbound(now: now)
    var inbound = flight.inbound!
    inbound.times.gateArrival.actual = nil
    inbound.times.landing.actual = nil
    inbound.times.takeoff.actual = nil
    inbound.times.gateDeparture.actual = nil
    inbound.times.gateArrival.estimated = flight.status!.times.gateDeparture.projected.addingTimeInterval(-60 * 60)

    // Scheduled in the future (e.g., 2 days away)
    inbound.times.gateDeparture.scheduled = now.addingTimeInterval(48 * 3600)
    inbound.times.gateDeparture.estimated = nil
    let scheduled = InboundAssessment(flight: flight.status!, inbound: inbound, at: now)
    #expect(scheduled.readiness.phase == .scheduled)
    #expect(scheduled.readiness.headline == "Inbound plane scheduled")

    // Boarding
    inbound.times.gateDeparture.scheduled = now.addingTimeInterval(20 * 60)
    let boarding = InboundAssessment(flight: flight.status!, inbound: inbound, at: now)
    #expect(boarding.readiness.phase == .boarding)
    #expect(boarding.readiness.headline == "Your plane is due to board")

    // En route
    inbound.times.gateDeparture.actual = now.addingTimeInterval(-30 * 60)
    inbound.times.takeoff.actual = now.addingTimeInterval(-20 * 60)
    let enRoute = InboundAssessment(flight: flight.status!, inbound: inbound, at: now)
    #expect(enRoute.readiness.phase == .enRoute)
    #expect(enRoute.readiness.headline == "Your plane is on its way")

    // Landed (not yet at gate)
    inbound.times.landing.actual = now.addingTimeInterval(-5 * 60)
    let landed = InboundAssessment(flight: flight.status!, inbound: inbound, at: now)
    #expect(landed.readiness.phase == .landed)
    #expect(landed.readiness.headline == "Your plane has landed")
}

@Test func inboundAssessmentIsNilOnceFlightDepartsOrCancels() throws {
    let base = SampleFlights.delayedInbound(now: now)
    var inbound = try #require(base.inbound)
    inbound.times.gateArrival.actual = now.addingTimeInterval(-45 * 60)

    func flight(mutating mutate: (inout FlightStatus) -> Void) -> TrackedFlight {
        var copy = base
        var status = copy.status!
        mutate(&status)
        copy.status = status
        copy.inbound = inbound
        return copy
    }

    // Pre-departure: scheduled and boarding keep the assessment.
    let scheduled = flight { _ in }
    #expect(scheduled.phase(at: now) == .scheduled)
    #expect(scheduled.inboundAssessment(at: now)?.readiness.verdict == .atGate)

    let boarding = flight { status in
        status.airlineBoardingTime = nil
        status.times.gateDeparture.scheduled = now.addingTimeInterval(20 * 60)
        status.times.gateDeparture.estimated = nil
    }
    #expect(boarding.phase(at: now) == .boarding)
    #expect(boarding.inboundAssessment(at: now)?.readiness.verdict == .atGate)

    // Once departed or cancelled, inbound plane status is no longer relevant.
    let taxiing = flight { $0.times.gateDeparture.actual = now.addingTimeInterval(-5 * 60) }
    #expect(taxiing.phase(at: now) == .taxiing)
    #expect(taxiing.inboundAssessment(at: now) == nil)

    let enRoute = flight {
        $0.times.gateDeparture.actual = now.addingTimeInterval(-30 * 60)
        $0.times.takeoff.actual = now.addingTimeInterval(-20 * 60)
    }
    #expect(enRoute.phase(at: now) == .enRoute)
    #expect(enRoute.inboundAssessment(at: now) == nil)

    let landed = flight {
        $0.times.gateDeparture.actual = now.addingTimeInterval(-90 * 60)
        $0.times.takeoff.actual = now.addingTimeInterval(-80 * 60)
        $0.times.landing.actual = now.addingTimeInterval(-5 * 60)
    }
    #expect(landed.phase(at: now) == .landed)
    #expect(landed.inboundAssessment(at: now) == nil)

    let arrived = flight {
        $0.times.gateDeparture.actual = now.addingTimeInterval(-90 * 60)
        $0.times.takeoff.actual = now.addingTimeInterval(-80 * 60)
        $0.times.landing.actual = now.addingTimeInterval(-10 * 60)
        $0.times.gateArrival.actual = now.addingTimeInterval(-2 * 60)
    }
    #expect(arrived.phase(at: now) == .arrived)
    #expect(arrived.inboundAssessment(at: now) == nil)

    let cancelled = flight { $0.cancelled = true }
    #expect(cancelled.phase(at: now) == .cancelled)
    #expect(cancelled.inboundAssessment(at: now) == nil)

    let diverted = flight { $0.diverted = true }
    #expect(diverted.phase(at: now) == .diverted)
    #expect(diverted.inboundAssessment(at: now) == nil)
}

@Test func demoDataCoversEveryHeadlineState() {
    let phases = SampleFlights.all(now: now).map { $0.phase(at: now) }
    #expect(phases == [.enRoute, .scheduled, .scheduled, .arrived])
}

@Test func upNextPrefersTheFlightInProgress() {
    let flights = SampleFlights.all(now: now)
    #expect(UpNext.flight(in: flights, at: now)?.ident == "DL2410")
    let withoutActive = flights.filter { $0.ident != "DL2410" }
    #expect(UpNext.flight(in: withoutActive, at: now)?.ident == "UA431")
    #expect(UpNext.flight(in: [SampleFlights.landed(now: now)], at: now)?.ident == "WN1402")
    #expect(UpNext.flight(in: [SampleFlights.landed(now: now)], at: now.addingTimeInterval(2 * 3600)) == nil)
}

@Test func upNextSectionsSplitActiveUpcomingAndPast() {
    let sections = UpNext.sections(SampleFlights.all(now: now), at: now)
    #expect(sections.active.map(\.ident) == ["DL2410"])
    #expect(sections.upcoming.map(\.ident) == ["UA431", "AA2299"])
    #expect(sections.past.map(\.ident) == ["WN1402"])
}

@Test func widgetEntriesLandOnPhaseTransitions() {
    let flight = SampleFlights.delayedInbound(now: now)
    let dates = UpNext.entryDates(for: [flight], from: now)
    let status = flight.status!
    #expect(dates.first == now)
    #expect(dates.contains(status.boarding.start))
    #expect(dates.contains(status.departure))
    #expect(dates.contains(status.arrival))
    #expect(dates == dates.sorted())
    #expect(Set(dates).count == dates.count)
}

@Test func aLandedFlightWithNoGateArrivalMovesToPast() {
    var flight = SampleFlights.landed(now: now)
    flight.status!.times.landing.actual = now
    flight.status!.times.gateArrival = EventTimes(scheduled: now.addingTimeInterval(10 * 60), estimated: now.addingTimeInterval(38 * 60))
    let done = now.addingTimeInterval(98 * 60)

    #expect(UpNext.sections([flight], at: done.addingTimeInterval(-1)).active.map(\.ident) == ["WN1402"])
    #expect(UpNext.sections([flight], at: done).past.map(\.ident) == ["WN1402"])
    #expect(UpNext.entryDates(for: [flight], from: now).contains(done))
}

@Test func phaseFlagsGroupInProgressAndFinished() {
    #expect(FlightPhase.allCases.filter(\.isInProgress) == [.boarding, .taxiing, .enRoute, .landed, .diverted])
    #expect(FlightPhase.allCases.filter(\.isFinished) == [.arrived, .cancelled])
}
