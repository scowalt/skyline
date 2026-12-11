import Foundation
import Testing
@testable import SkylineCore

private let scheduledDeparture = Date.iso("2026-12-10T18:00:00Z")
private let scheduledArrival = Date.iso("2026-12-10T21:00:00Z")
private let publishedBoarding = scheduledDeparture.addingTimeInterval(-35 * 60)

private func makeContent(
    phase: FlightPhase,
    departureTerminal: String? = "Terminal 1, Concourse B",
    departureGate: String? = "B10",
    arrivalTerminal: String? = "Terminal 4, Concourse A",
    arrivalGate: String? = "B32",
    baggageClaim: String? = "6",
    departureDelayMinutes: Int = 0,
    arrivalDelayMinutes: Int = 0,
    airlineBoardingTime: Date? = publishedBoarding
) -> FlightActivityContent {
    let depDate = scheduledDeparture.addingTimeInterval(TimeInterval(departureDelayMinutes * 60))
    let arrDate = scheduledArrival.addingTimeInterval(TimeInterval(arrivalDelayMinutes * 60))
    let takeoffScheduled = scheduledDeparture.addingTimeInterval(15 * 60)
    let landingScheduled = scheduledArrival.addingTimeInterval(-10 * 60)

    var times = FlightTimes(
        gateDeparture: EventTimes(scheduled: scheduledDeparture, estimated: depDate),
        takeoff: EventTimes(scheduled: takeoffScheduled, estimated: depDate.addingTimeInterval(15 * 60)),
        landing: EventTimes(scheduled: landingScheduled, estimated: arrDate.addingTimeInterval(-10 * 60)),
        gateArrival: EventTimes(scheduled: scheduledArrival, estimated: arrDate)
    )

    var cancelled = false
    var diverted = false
    var now = scheduledDeparture.addingTimeInterval(-2 * 60 * 60)

    switch phase {
    case .scheduled:
        now = depDate.addingTimeInterval(-2 * 60 * 60)
    case .boarding:
        now = depDate.addingTimeInterval(-15 * 60)
    case .taxiing:
        times.gateDeparture.actual = depDate
        now = depDate.addingTimeInterval(5 * 60)
    case .enRoute:
        times.gateDeparture.actual = depDate
        times.takeoff.actual = depDate.addingTimeInterval(15 * 60)
        now = depDate.addingTimeInterval(60 * 60)
    case .diverted:
        diverted = true
        times.gateDeparture.actual = depDate
        times.takeoff.actual = depDate.addingTimeInterval(15 * 60)
        now = depDate.addingTimeInterval(60 * 60)
    case .landed:
        times.gateDeparture.actual = depDate
        times.takeoff.actual = depDate.addingTimeInterval(15 * 60)
        times.landing.actual = arrDate.addingTimeInterval(-5 * 60)
        now = arrDate.addingTimeInterval(-2 * 60)
    case .arrived:
        times.gateDeparture.actual = depDate
        times.takeoff.actual = depDate.addingTimeInterval(15 * 60)
        times.landing.actual = arrDate.addingTimeInterval(-10 * 60)
        times.gateArrival.actual = arrDate
        now = arrDate.addingTimeInterval(5 * 60)
    case .cancelled:
        cancelled = true
    }

    let status = FlightStatus(
        ident: "UA123",
        cancelled: cancelled,
        diverted: diverted,
        origin: Endpoint(code: "ORD", terminal: departureTerminal, gate: departureGate),
        destination: Endpoint(code: "JFK", terminal: arrivalTerminal, gate: arrivalGate, baggageClaim: baggageClaim),
        times: times,
        airlineBoardingTime: airlineBoardingTime
    )

    let content = FlightActivityContent(status: status, at: now)
    precondition(content.phase == phase, "Fixture produced \(content.phase) instead of \(phase)")
    return content
}

private func present(
    _ content: FlightActivityContent,
    ident: String = "UA 123",
    scheduledDepartureTime: String = "5:45 PM",
    departureTime: String = "5:45 PM",
    arrivalTime: String = "8:30 PM",
    boardingTime: String = "5:10 PM"
) -> LockScreenPresentation {
    LockScreenPresentation(
        content: content,
        ident: ident,
        scheduledDepartureTime: scheduledDepartureTime,
        departureTime: departureTime,
        arrivalTime: arrivalTime,
        boardingTime: boardingTime
    )
}

@Test func normalizesTerminalsAndMatchesTerminalKey() {
    #expect(Endpoint.normalizeTerminal("Terminal 1, Concourse B") == "1")
    #expect(Endpoint.normalizeTerminal("terminal 4") == "4")
    #expect(Endpoint.normalizeTerminal("  Terminal   s , North ") == "S")
    #expect(Endpoint.normalizeTerminal("4") == "4")
    #expect(Endpoint.normalizeTerminal("b") == "B")
    #expect(Endpoint.normalizeTerminal(nil) == nil)
    #expect(Endpoint.normalizeTerminal("") == nil)
    #expect(Endpoint.normalizeTerminal("   \n\t ") == nil)
    #expect(Endpoint.normalizeTerminal("Terminal") == nil)
    #expect(Endpoint.normalizeTerminal("Terminal ") == nil)
    #expect(Endpoint.normalizeTerminal("Terminal , Concourse B") == nil)

    for raw in ["Terminal 1, Concourse B", "4", "  terminal s ", "Terminal", "Terminal ", "Terminal , Concourse B", "", nil] {
        #expect(Endpoint(code: "ORD", terminal: raw).terminalKey == Endpoint.normalizeTerminal(raw))
    }
}

@Test func scheduledPhaseShowsPublishedAndApproximateBoarding() {
    let published = makeContent(phase: .scheduled, airlineBoardingTime: publishedBoarding)
    let p = present(published)
    #expect(p.left == .init(label: "Boards 5:10 PM", value: .countdown(target: published.boarding.start, prefix: "in ")))
    #expect(p.right == .init(label: "Terminal 1", value: .text("Gate B10")))
    #expect(p.bannerLeading == "5:45 PM → 8:30 PM")
    #expect(p.bannerDirection == .departure)
    #expect(p.bannerStatus == "ON TIME")
    #expect(p.bannerTone == .green)

    let approximate = makeContent(phase: .scheduled, airlineBoardingTime: nil)
    let a = present(approximate, boardingTime: "5:05 PM")
    #expect(approximate.boarding.isApproximate)
    #expect(a.left == .init(label: "Boards ~5:05 PM", value: .countdown(target: approximate.boarding.start, prefix: "in ")))
    #expect(a.right == .init(label: "Terminal 1", value: .text("Gate B10")))
}

@Test func boardingPhaseCountsDownToDepartureWithDepartureGate() {
    let content = makeContent(phase: .boarding)
    let p = present(content)
    #expect(p.left == .init(label: "Boarding · departs", value: .countdown(target: content.departureDate, prefix: "in ")))
    #expect(p.right == .init(label: "Terminal 1", value: .text("Gate B10")))
    #expect(p.bannerLeading == "5:45 PM → 8:30 PM")
    #expect(p.bannerDirection == .departure)
    #expect(p.bannerStatus == "ON TIME")
    #expect(p.bannerTone == .green)
}

@Test func taxiingEnRouteAndDivertedCountDownToArrival() {
    let taxiing = makeContent(phase: .taxiing)
    let tp = present(taxiing)
    #expect(tp.left == .init(label: "Taxiing · lands", value: .countdown(target: taxiing.arrivalDate, prefix: "in ")))
    #expect(tp.right == .init(label: "Arr T4 · Bags 6", value: .text("Gate B32")))
    #expect(tp.bannerLeading == "5:45 PM → 8:30 PM")
    #expect(tp.bannerDirection == .arrival)
    #expect(tp.bannerStatus == "ON TIME")
    #expect(tp.bannerTone == .blue)

    let enRoute = makeContent(phase: .enRoute)
    let ep = present(enRoute)
    #expect(ep.left == .init(label: "In flight · lands", value: .countdown(target: enRoute.arrivalDate, prefix: "in ")))
    #expect(ep.right == .init(label: "Arr T4 · Bags 6", value: .text("Gate B32")))
    #expect(ep.bannerLeading == "5:45 PM → 8:30 PM")
    #expect(ep.bannerDirection == .arrival)
    #expect(ep.bannerStatus == "ON TIME")
    #expect(ep.bannerTone == .blue)

    let diverted = makeContent(phase: .diverted)
    let dp = present(diverted)
    #expect(dp.left == .init(label: "Diverted · lands", value: .countdown(target: diverted.arrivalDate, prefix: "in ")))
    #expect(dp.right == .init(label: "Arr T4 · Bags 6", value: .text("Gate B32")))
    #expect(dp.bannerLeading == "5:45 PM → 8:30 PM")
    #expect(dp.bannerDirection == .arrival)
    #expect(dp.bannerStatus == "ON TIME")
    #expect(dp.bannerTone == .red)
}

@Test func landedPhaseOmitsArrPrefixAndShowsTaxiing() {
    let p = present(makeContent(phase: .landed))
    #expect(p.left == .init(label: "Landed", value: .text("Taxiing")))
    #expect(p.right == .init(label: "T4 · Bags 6", value: .text("Gate B32")))
    #expect(p.bannerLeading == "5:45 PM → 8:30 PM")
    #expect(p.bannerDirection == .arrival)
    #expect(p.bannerStatus == "ON TIME")
    #expect(p.bannerTone == .green)
}

@Test func arrivedPhaseAdaptsLayoutToBaggagePresence() {
    let withBags = present(makeContent(phase: .arrived, arrivalTerminal: "Terminal 4", arrivalGate: "B32", baggageClaim: "6"))
    #expect(withBags.left == .init(label: "Terminal 4", value: .text("Gate B32")))
    #expect(withBags.right == .init(label: "Baggage", value: .text("Claim 6")))
    #expect(withBags.bannerLeading == "Arrived 8:30 PM")
    #expect(withBags.bannerDirection == .arrival)
    #expect(withBags.bannerStatus == "ON TIME")
    #expect(withBags.bannerTone == .green)

    let withoutBags = present(makeContent(phase: .arrived, arrivalTerminal: "Terminal 4", arrivalGate: "B32", baggageClaim: nil))
    #expect(withoutBags.left == .init(label: "Gate arrival", value: .text("8:30 PM")))
    #expect(withoutBags.right == .init(label: "Terminal 4", value: .text("Gate B32")))
    #expect(withoutBags.bannerLeading == "Arrived")
    #expect(withoutBags.bannerDirection == .arrival)
    #expect(withoutBags.bannerStatus == "ON TIME")
    #expect(withoutBags.bannerTone == .green)
}

@Test func cancelledPhaseResolvesAirlineNameAndOmitsBannerStatus() {
    let content = makeContent(phase: .cancelled, departureDelayMinutes: 20)
    #expect(content.scheduledDepartureDate == scheduledDeparture)
    #expect(content.departureDate == scheduledDeparture.addingTimeInterval(20 * 60))

    let united = present(
        content,
        ident: "UA 123",
        scheduledDepartureTime: "5:45 PM",
        departureTime: "6:05 PM"
    )
    #expect(united.left == .init(label: "Status", value: .text("Cancelled")))
    #expect(united.right == .init(label: "Originally", value: .text("5:45 PM")))
    #expect(united.bannerLeading == "Check with United")
    #expect(united.bannerDirection == .none)
    #expect(united.bannerStatus == nil)
    #expect(united.bannerTone == .red)

    let compactIdent = present(content, ident: "DL456")
    #expect(compactIdent.bannerLeading == "Check with Delta")

    let unknownCode = present(content, ident: "ZZ 99")
    #expect(unknownCode.bannerLeading == "Check with ZZ")

    let unparseable = present(content, ident: "???")
    #expect(unparseable.bannerLeading == "Check with the airline")
}

@Test func departureLocationHandlesMissingAndWhitespaceFields() {
    for phase in [FlightPhase.scheduled, .boarding] {
        let both = present(makeContent(phase: phase, departureTerminal: " Terminal 3 ", departureGate: " F14 "))
        #expect(both.right == .init(label: "Terminal 3", value: .text("Gate F14")))

        let gateOnly = present(makeContent(phase: phase, departureTerminal: "   ", departureGate: "F14"))
        #expect(gateOnly.right == .init(label: "Departure", value: .text("Gate F14")))

        let terminalOnly = present(makeContent(phase: phase, departureTerminal: "Terminal 3", departureGate: "  "))
        #expect(terminalOnly.right == .init(label: "Terminal 3", value: .text("Gate TBA")))

        let neither = present(makeContent(phase: phase, departureTerminal: nil, departureGate: nil))
        #expect(neither.right == .init(label: "Departure", value: .text("Gate TBA")))
    }
}

@Test func arrivalLocationCoversAllEightFieldCombinations() {
    let cases: [(terminal: String?, gate: String?, bags: String?, prefixed: LockScreenPresentation.Metric, plain: LockScreenPresentation.Metric)] = [
        ("Terminal 4", "B32", "6", .init(label: "Arr T4 · Bags 6", value: .text("Gate B32")), .init(label: "T4 · Bags 6", value: .text("Gate B32"))),
        ("Terminal 4", "B32", nil, .init(label: "Arr Terminal 4", value: .text("Gate B32")), .init(label: "Terminal 4", value: .text("Gate B32"))),
        (nil, "B32", "6", .init(label: "Bags 6", value: .text("Gate B32")), .init(label: "Bags 6", value: .text("Gate B32"))),
        (nil, "B32", nil, .init(label: "Arrival", value: .text("Gate B32")), .init(label: "Arrival", value: .text("Gate B32"))),
        ("Terminal 4", nil, "6", .init(label: "Arr Terminal 4", value: .text("Claim 6")), .init(label: "Terminal 4", value: .text("Claim 6"))),
        (nil, nil, "6", .init(label: "Baggage", value: .text("Claim 6")), .init(label: "Baggage", value: .text("Claim 6"))),
        ("Terminal 4", nil, nil, .init(label: "Arrival", value: .text("Terminal 4")), .init(label: "Arrival", value: .text("Terminal 4"))),
        (nil, nil, nil, .init(label: "Arrival", value: .text("Gate TBA")), .init(label: "Arrival", value: .text("Gate TBA"))),
    ]

    for entry in cases {
        for phase in [FlightPhase.taxiing, .enRoute, .diverted] {
            let p = present(makeContent(phase: phase, arrivalTerminal: entry.terminal, arrivalGate: entry.gate, baggageClaim: entry.bags))
            #expect(p.right == entry.prefixed)
        }
        let landed = present(makeContent(phase: .landed, arrivalTerminal: entry.terminal, arrivalGate: entry.gate, baggageClaim: entry.bags))
        #expect(landed.right == entry.plain)
    }

    let trimmed = present(makeContent(phase: .enRoute, arrivalTerminal: " Terminal 2, North ", arrivalGate: " ", baggageClaim: " 12 "))
    #expect(trimmed.right == .init(label: "Arr Terminal 2", value: .text("Claim 12")))
}

@Test func normalizesUnitedBaggageClaimStrings() {
    let enRouteWithGate = present(makeContent(
        phase: .enRoute,
        arrivalTerminal: "Terminal 2",
        arrivalGate: "E4",
        baggageClaim: "Carousel 31"
    ))
    #expect(enRouteWithGate.right == .init(label: "Arr T2 · Bags 31", value: .text("Gate E4")))

    let enRouteNoGate = present(makeContent(
        phase: .enRoute,
        arrivalTerminal: "Terminal 2",
        arrivalGate: nil,
        baggageClaim: "Carousel 31"
    ))
    #expect(enRouteNoGate.right == .init(label: "Arr Terminal 2", value: .text("Claim 31")))

    let arrivedNumeric = present(makeContent(
        phase: .arrived,
        arrivalTerminal: "Terminal 2",
        arrivalGate: "E4",
        baggageClaim: "Carousel 31"
    ))
    #expect(arrivedNumeric.left == .init(label: "Terminal 2", value: .text("Gate E4")))
    #expect(arrivedNumeric.right == .init(label: "Baggage", value: .text("Claim 31")))
    #expect(arrivedNumeric.bannerLeading == "Arrived 8:30 PM")

    let arrivedAlphanumeric = present(makeContent(
        phase: .arrived,
        arrivalTerminal: "Terminal 2",
        arrivalGate: "E4",
        baggageClaim: "Carousel D4"
    ))
    #expect(arrivedAlphanumeric.right == .init(label: "Baggage", value: .text("Claim D4")))

    let arrivedBareCarousel = present(makeContent(
        phase: .arrived,
        arrivalTerminal: "Terminal 2",
        arrivalGate: "E4",
        baggageClaim: "Carousel"
    ))
    #expect(arrivedBareCarousel.left == .init(label: "Gate arrival", value: .text("8:30 PM")))
    #expect(arrivedBareCarousel.right == .init(label: "Terminal 2", value: .text("Gate E4")))
    #expect(arrivedBareCarousel.bannerLeading == "Arrived")

    let enRouteBareCarousel = present(makeContent(
        phase: .enRoute,
        arrivalTerminal: "Terminal 2",
        arrivalGate: "E4",
        baggageClaim: "Carousel"
    ))
    #expect(enRouteBareCarousel.right == .init(label: "Arr Terminal 2", value: .text("Gate E4")))
}

@Test func arrivedPhaseHandlesMissingGateAndTerminalWithAndWithoutBaggage() {
    let cases: [(terminal: String?, gate: String?, expected: LockScreenPresentation.Metric)] = [
        ("Terminal 4", "B32", .init(label: "Terminal 4", value: .text("Gate B32"))),
        (nil, "B32", .init(label: "Arrival", value: .text("Gate B32"))),
        ("Terminal 4", nil, .init(label: "Arrival", value: .text("Terminal 4"))),
        (nil, nil, .init(label: "Arrival", value: .text("At gate"))),
    ]

    for entry in cases {
        let withBags = present(makeContent(phase: .arrived, arrivalTerminal: entry.terminal, arrivalGate: entry.gate, baggageClaim: " 9 "))
        #expect(withBags.left == entry.expected)
        #expect(withBags.right == .init(label: "Baggage", value: .text("Claim 9")))
        #expect(withBags.bannerLeading == "Arrived 8:30 PM")

        let noBags = present(makeContent(phase: .arrived, arrivalTerminal: entry.terminal, arrivalGate: entry.gate, baggageClaim: "  "))
        #expect(noBags.left == .init(label: "Gate arrival", value: .text("8:30 PM")))
        #expect(noBags.right == entry.expected)
        #expect(noBags.bannerLeading == "Arrived")
    }
}

@Test func delayTonesFollowActiveDelayThresholds() {
    let schedMinor = present(makeContent(phase: .scheduled, departureDelayMinutes: 14, arrivalDelayMinutes: 40))
    #expect(schedMinor.bannerTone == .amber)
    #expect(schedMinor.bannerStatus == "14M LATE")

    let schedMajor = present(makeContent(phase: .scheduled, departureDelayMinutes: 15, arrivalDelayMinutes: 0))
    #expect(schedMajor.bannerTone == .red)
    #expect(schedMajor.bannerStatus == "15M LATE")

    let boardingEarly = present(makeContent(phase: .boarding, departureDelayMinutes: -10, arrivalDelayMinutes: 30))
    #expect(boardingEarly.bannerTone == .green)
    #expect(boardingEarly.bannerStatus == "10M EARLY")

    let taxiingOnTime = present(makeContent(phase: .taxiing, departureDelayMinutes: 30, arrivalDelayMinutes: 0))
    #expect(taxiingOnTime.bannerTone == .blue)
    #expect(taxiingOnTime.bannerStatus == "ON TIME")

    let enRouteEarly = present(makeContent(phase: .enRoute, departureDelayMinutes: 25, arrivalDelayMinutes: -12))
    #expect(enRouteEarly.bannerTone == .blue)
    #expect(enRouteEarly.bannerStatus == "12M EARLY")

    let enRouteMinor = present(makeContent(phase: .enRoute, departureDelayMinutes: 0, arrivalDelayMinutes: 10))
    #expect(enRouteMinor.bannerTone == .amber)
    #expect(enRouteMinor.bannerStatus == "10M LATE")

    let enRouteMajor = present(makeContent(phase: .enRoute, departureDelayMinutes: 0, arrivalDelayMinutes: 15))
    #expect(enRouteMajor.bannerTone == .red)
    #expect(enRouteMajor.bannerStatus == "15M LATE")

    let landedMinor = present(makeContent(phase: .landed, departureDelayMinutes: 40, arrivalDelayMinutes: 8))
    #expect(landedMinor.bannerTone == .amber)
    #expect(landedMinor.bannerStatus == "8M LATE")

    let arrivedOnTime = present(makeContent(phase: .arrived, departureDelayMinutes: 45, arrivalDelayMinutes: 0))
    #expect(arrivedOnTime.bannerTone == .green)
    #expect(arrivedOnTime.bannerStatus == "ON TIME")

    let divertedEarly = present(makeContent(phase: .diverted, arrivalDelayMinutes: -10))
    #expect(divertedEarly.bannerTone == .red)
    #expect(divertedEarly.bannerStatus == "10M EARLY")

    let cancelledOnTime = present(makeContent(phase: .cancelled, departureDelayMinutes: 0))
    #expect(cancelledOnTime.bannerTone == .red)
    #expect(cancelledOnTime.bannerStatus == nil)
}

@Test func noFlightFactIsDuplicatedAcrossSlotsInAnyPhase() {
    let depTerminal = "North"
    let depGate = "D14"
    let arrTerminal = "West"
    let arrGate = "E27"
    let bags = "9"
    let schedDepTime = "5:25 PM"
    let depTime = "5:45 PM"
    let arrTime = "8:30 PM"
    let boardTime = "4:55 PM"

    func allStrings(in presentation: LockScreenPresentation) -> [String] {
        var result = [presentation.left.label, presentation.right.label, presentation.bannerLeading]
        if case .text(let value) = presentation.left.value { result.append(value) }
        if case .text(let value) = presentation.right.value { result.append(value) }
        if let status = presentation.bannerStatus { result.append(status) }
        return result
    }

    func occurrences(of token: String, in strings: [String]) -> Int {
        strings.reduce(0) { total, text in
            var count = 0
            var searchRange = text.startIndex..<text.endIndex
            while let range = text.range(of: token, options: .caseInsensitive, range: searchRange) {
                count += 1
                searchRange = range.upperBound..<text.endIndex
            }
            return total + count
        }
    }

    let scenarios: [(phase: FlightPhase, bags: String?)] =
        FlightPhase.allCases.map { ($0, bags) } + [(.arrived, nil)]

    for scenario in scenarios {
        let content = makeContent(
            phase: scenario.phase,
            departureTerminal: "Terminal \(depTerminal), Concourse D",
            departureGate: depGate,
            arrivalTerminal: "Terminal \(arrTerminal), Concourse E",
            arrivalGate: arrGate,
            baggageClaim: scenario.bags
        )
        let presentation = present(
            content,
            scheduledDepartureTime: schedDepTime,
            departureTime: depTime,
            arrivalTime: arrTime,
            boardingTime: boardTime
        )
        let strings = allStrings(in: presentation)
        let context = "phase=\(scenario.phase) bags=\(scenario.bags ?? "nil") strings=\(strings)"

        #expect(occurrences(of: depTerminal, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: depGate, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: arrTerminal, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: arrGate, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: "Claim \(bags)", in: strings) + occurrences(of: "Bags \(bags)", in: strings) <= 1, "\(context)")
        #expect(occurrences(of: schedDepTime, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: depTime, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: arrTime, in: strings) <= 1, "\(context)")
        #expect(occurrences(of: boardTime, in: strings) <= 1, "\(context)")

        for phaseWord in ["Boards", "Boarding", "Taxiing", "In flight", "Diverted", "Landed", "Arrived", "Cancelled"] {
            #expect(occurrences(of: phaseWord, in: strings) <= 1, "\(phaseWord) duplicated in \(context)")
        }
    }
}
