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
    airlineBoardingTime: Date? = publishedBoarding,
    seat: String? = nil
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

    let content = FlightActivityContent(status: status, inbound: nil, seat: seat, at: now)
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

@Test func scheduledPhaseSendsYouToTheGate() {
    let published = makeContent(phase: .scheduled, airlineBoardingTime: publishedBoarding)
    let p = present(published)
    #expect(p.left == .init(label: "Boards 5:10 PM", value: .countdown(target: published.boarding.start, prefix: "in ")))
    #expect(p.right == .init(label: "Terminal 1 · departs", value: .text("5:45 PM")))
    #expect(p.bannerSymbol == .walk)
    #expect(p.bannerLeading == "Go to Gate B10")
    #expect(p.bannerDirection == .departure)
    #expect(p.bannerStatus == "ON TIME")
    #expect(p.bannerTone == .green)

    let approximate = makeContent(phase: .scheduled, airlineBoardingTime: nil)
    let a = present(approximate, boardingTime: "5:05 PM")
    #expect(approximate.boarding.isApproximate)
    #expect(a.left == .init(label: "Boards ~5:05 PM", value: .countdown(target: approximate.boarding.start, prefix: "in ")))
    #expect(a.bannerLeading == "Go to Gate B10")
}

@Test func passedBoardingTimeIsDueNotUnderWay() {
    let content = makeContent(phase: .boarding)
    let p = present(content)
    #expect(p.left == .init(label: "Boarding due 5:10 PM · departs", value: .countdown(target: content.departureDate, prefix: "in ")))
    #expect(p.right == .init(label: "Terminal 1 · departs", value: .text("5:45 PM")))
    #expect(p.bannerSymbol == .walk)
    #expect(p.bannerLeading == "Go to Gate B10")
    #expect(p.bannerDirection == .departure)
    #expect(p.bannerStatus == "ON TIME")
    #expect(p.bannerTone == .green)

    let approximate = present(makeContent(phase: .boarding, airlineBoardingTime: nil), boardingTime: "5:05 PM")
    #expect(approximate.left.label == "Boarding due ~5:05 PM · departs")
}

@Test func bannerNamesYourSeatOnlyWhileBoarding() {
    for gate in ["B10", nil] {
        let banner = present(makeContent(phase: .boarding, departureGate: gate)).bannerLeading
        #expect(present(makeContent(phase: .boarding, departureGate: gate, seat: " 3E ")).bannerLeading == "\(banner) · Seat 3E")
        #expect(present(makeContent(phase: .boarding, departureGate: gate, seat: "  ")).bannerLeading == banner)
    }
    for phase in FlightPhase.allCases where phase != .boarding {
        #expect(present(makeContent(phase: phase, seat: "3E")) == present(makeContent(phase: phase)))
    }
}

@Test func taxiingEnRouteAndDivertedPointAtTheArrivalGate() {
    for (phase, label, tone) in [(FlightPhase.taxiing, "Taxiing · lands", LockScreenPresentation.BannerTone.blue), (.enRoute, "In flight · lands", .blue), (.diverted, "Diverted · lands", .red)] {
        let content = makeContent(phase: phase)
        let p = present(content)
        #expect(p.left == .init(label: label, value: .countdown(target: content.arrivalDate, prefix: "in ")))
        #expect(p.right == .init(label: "Arr Terminal 4", value: .text("8:30 PM")))
        #expect(p.bannerSymbol == .arrival)
        #expect(p.bannerLeading == "Arrives Gate B32")
        #expect(p.bannerDirection == .arrival)
        #expect(p.bannerStatus == "ON TIME")
        #expect(p.bannerTone == tone)
    }
}

@Test func landedAndArrivedSendYouToBaggageClaim() {
    let landed = present(makeContent(phase: .landed))
    #expect(landed.left == .init(label: "Taxiing · arrives", value: .text("8:30 PM")))
    #expect(landed.right == .init(label: "Terminal 4", value: .text("Gate B32")))
    #expect(landed.bannerSymbol == .baggage)
    #expect(landed.bannerLeading == "Bags at Claim 6")
    #expect(landed.bannerDirection == .arrival)
    #expect(landed.bannerTone == .green)

    let arrived = present(makeContent(phase: .arrived))
    #expect(arrived.left == .init(label: "Arrived", value: .text("8:30 PM")))
    #expect(arrived.right == .init(label: "Terminal 4", value: .text("Gate B32")))
    #expect(arrived.bannerSymbol == .baggage)
    #expect(arrived.bannerLeading == "Bags at Claim 6")

    let noBags = present(makeContent(phase: .arrived, baggageClaim: "  "))
    #expect(noBags.bannerLeading == "Bag claim not posted yet")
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
    #expect(united.bannerSymbol == .cancelled)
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

@Test func departureStepsHandleMissingAndWhitespaceFields() {
    let cases: [(terminal: String?, gate: String?, right: String, symbol: LockScreenPresentation.BannerSymbol, banner: String)] = [
        (" Terminal 3 ", " F14 ", "Terminal 3 · departs", .walk, "Go to Gate F14"),
        ("   ", "F14", "Departs", .walk, "Go to Gate F14"),
        ("Terminal 3", "  ", "Terminal 3 · departs", .waiting, "Gate not posted yet"),
        (nil, nil, "Departs", .waiting, "Gate not posted yet"),
    ]
    for entry in cases {
        for phase in [FlightPhase.scheduled, .boarding] {
            let p = present(makeContent(phase: phase, departureTerminal: entry.terminal, departureGate: entry.gate))
            #expect(p.right == .init(label: entry.right, value: .text("5:45 PM")))
            #expect(p.bannerSymbol == entry.symbol)
            #expect(p.bannerLeading == entry.banner)
        }
    }
}

@Test func inFlightBannerNamesTheGateAndNeverTheBaggageClaim() {
    let cases: [(terminal: String?, gate: String?, bags: String?, right: String, banner: String)] = [
        ("Terminal 4", "B32", "6", "Arr Terminal 4", "Arrives Gate B32"),
        ("Terminal 4", "B32", nil, "Arr Terminal 4", "Arrives Gate B32"),
        (nil, nil, "6", "Arrives", "Arrival gate not posted yet"),
        (nil, nil, nil, "Arrives", "Arrival gate not posted yet"),
        (" Terminal 2, North ", " ", " 12 ", "Arr Terminal 2", "Arrival gate not posted yet"),
    ]
    for entry in cases {
        let p = present(makeContent(phase: .enRoute, arrivalTerminal: entry.terminal, arrivalGate: entry.gate, baggageClaim: entry.bags))
        #expect(p.right == .init(label: entry.right, value: .text("8:30 PM")))
        #expect(p.bannerLeading == entry.banner)
    }
}

@Test func normalizesUnitedBaggageClaimStrings() {
    let landed = present(makeContent(phase: .landed, arrivalTerminal: "Terminal 2", arrivalGate: "E4", baggageClaim: "Carousel 31"))
    #expect(landed.bannerLeading == "Bags at Claim 31")

    let arrivedAlphanumeric = present(makeContent(phase: .arrived, arrivalTerminal: "Terminal 2", arrivalGate: "E4", baggageClaim: "Carousel D4"))
    #expect(arrivedAlphanumeric.bannerLeading == "Bags at Claim D4")

    let arrivedBareCarousel = present(makeContent(phase: .arrived, arrivalTerminal: "Terminal 2", arrivalGate: "E4", baggageClaim: "Carousel"))
    #expect(arrivedBareCarousel.bannerLeading == "Bag claim not posted yet")
}

@Test func arrivalLocationFallsBackWhenGateOrTerminalIsMissing() {
    let cases: [(terminal: String?, gate: String?, landed: LockScreenPresentation.Metric, arrived: LockScreenPresentation.Metric)] = [
        ("Terminal 4", "B32", .init(label: "Terminal 4", value: .text("Gate B32")), .init(label: "Terminal 4", value: .text("Gate B32"))),
        (nil, "B32", .init(label: "Arrival", value: .text("Gate B32")), .init(label: "Arrival", value: .text("Gate B32"))),
        ("Terminal 4", nil, .init(label: "Arrival", value: .text("Terminal 4")), .init(label: "Arrival", value: .text("Terminal 4"))),
        (nil, nil, .init(label: "Arrival gate", value: .text("Not posted")), .init(label: "Arrival", value: .text("At gate"))),
    ]
    for entry in cases {
        let landed = present(makeContent(phase: .landed, arrivalTerminal: entry.terminal, arrivalGate: entry.gate))
        #expect(landed.left == .init(label: "Taxiing · arrives", value: .text("8:30 PM")))
        #expect(landed.right == entry.landed)
        let arrived = present(makeContent(phase: .arrived, arrivalTerminal: entry.terminal, arrivalGate: entry.gate))
        #expect(arrived.right == entry.arrived)
    }
}

@Test func boardingIsDelayedUntilTheInboundPlaneLands() {
    func inbound(phase: FlightPhase, arrivalMinutesBeforeDeparture: Int) -> FlightActivityContent.Inbound {
        let arrival = scheduledDeparture.addingTimeInterval(TimeInterval(-arrivalMinutesBeforeDeparture * 60))
        return .init(phase: phase, arrival: Int(arrival.timeIntervalSince1970))
    }

    var content = makeContent(phase: .scheduled)
    #expect(present(content).inbound == nil)

    content.inbound = inbound(phase: .arrived, arrivalMinutesBeforeDeparture: 60)
    #expect(present(content).inbound?.headline == "Your plane is at the gate")

    content.inbound = inbound(phase: .enRoute, arrivalMinutesBeforeDeparture: 5)
    #expect(present(content).inbound?.verdict == .likelyDelay(minutes: 30))
    #expect(present(content).inbound?.headline == "Your plane is running 30m behind")

    var boarding = makeContent(phase: .boarding)
    for phase in FlightPhase.allCases {
        boarding.inbound = inbound(phase: phase, arrivalMinutesBeforeDeparture: 10)
        let p = present(boarding)
        let yetToLand = [.scheduled, .boarding, .taxiing, .enRoute].contains(phase)
        #expect(p.left.label == (yetToLand ? "Boarding delayed · departs" : "Boarding due 5:10 PM · departs"), "\(phase)")
        #expect(p.inbound?.headline == (yetToLand ? "Your plane is running 25m behind" : nil), "\(phase)")
        #expect(p.bannerLeading == "Go to Gate B10")
    }
}

@Test func contentCarriesTheInboundPlaneOnlyBeforeDeparture() {
    let inboundTimes = FlightTimes(
        gateDeparture: EventTimes(scheduled: scheduledDeparture.addingTimeInterval(-4 * 60 * 60), actual: scheduledDeparture.addingTimeInterval(-4 * 60 * 60)),
        takeoff: EventTimes(scheduled: scheduledDeparture.addingTimeInterval(-3.75 * 60 * 60), actual: scheduledDeparture.addingTimeInterval(-3.75 * 60 * 60)),
        landing: EventTimes(scheduled: scheduledDeparture.addingTimeInterval(-1.25 * 60 * 60)),
        gateArrival: EventTimes(scheduled: scheduledDeparture.addingTimeInterval(-60 * 60))
    )
    let inbound = FlightStatus(
        ident: "UA77",
        origin: Endpoint(code: "DEN"),
        destination: Endpoint(code: "ORD"),
        times: inboundTimes
    )
    let flight = FlightStatus(
        ident: "UA123",
        origin: Endpoint(code: "ORD"),
        destination: Endpoint(code: "JFK"),
        times: FlightTimes(
            gateDeparture: EventTimes(scheduled: scheduledDeparture),
            takeoff: EventTimes(scheduled: scheduledDeparture.addingTimeInterval(15 * 60)),
            landing: EventTimes(scheduled: scheduledArrival.addingTimeInterval(-10 * 60)),
            gateArrival: EventTimes(scheduled: scheduledArrival)
        )
    )

    let before = FlightActivityContent(status: flight, inbound: inbound, seat: nil, at: scheduledDeparture.addingTimeInterval(-2 * 60 * 60))
    #expect(before.inbound == .init(phase: .enRoute, arrival: Int(scheduledDeparture.addingTimeInterval(-60 * 60).timeIntervalSince1970)))
    #expect(before.inboundReadiness?.verdict == .onTrack(slackMinutes: 25))

    var departed = flight
    departed.times.gateDeparture.actual = scheduledDeparture
    let after = FlightActivityContent(status: departed, inbound: inbound, seat: nil, at: scheduledDeparture.addingTimeInterval(5 * 60))
    #expect(after.inbound == nil)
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
    let seat = "31K"
    let schedDepTime = "5:25 PM"
    let depTime = "5:45 PM"
    let arrTime = "8:30 PM"
    let boardTime = "4:55 PM"

    func allStrings(in presentation: LockScreenPresentation) -> [String] {
        var result = [presentation.left.label, presentation.right.label, presentation.bannerLeading]
        if let inbound = presentation.inbound { result.append(inbound.headline) }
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
            baggageClaim: scenario.bags,
            seat: seat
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
        #expect(occurrences(of: seat, in: strings) <= 1, "\(context)")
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
