import Foundation
import Testing
@testable import SkylineCore

private let sampleLayout = AirportLayout(
    code: "SFO",
    gates: [
        AirportGate(ref: "F2", lat: 37.6172, lon: -122.3855, level: 2),
        AirportGate(ref: "F14", lat: 37.6195, lon: -122.3812, level: 2),
        AirportGate(ref: "B4", lat: 37.6140, lon: -122.3870, level: 2),
    ],
    security: [
        AirportNamedPOI(name: "T3 Security Checkpoint", lat: 37.6165, lon: -122.3880, level: 2),
    ],
    lounges: [
        AirportNamedPOI(name: "American Express Centurion Lounge", lat: 37.6173, lon: -122.3852, level: 2),
    ],
    baggage: [
        AirportBaggageClaim(name: "Baggage Claim 6", ref: "6", lat: 37.6155, lon: -122.3895, level: 1),
    ],
    nodes: [
        [37.6165, -122.3880], // 0: security
        [37.6172, -122.3855], // 1: F2 / lounge
        [37.6172, -122.3812], // 2: corner
        [37.6195, -122.3812], // 3: F14
    ],
    edges: [
        [0, 1],
        [1, 2],
        [2, 3],
    ]
)

@Test func gateNormalizationHandlesPrefixesAndLeadingZeros() {
    #expect(sampleLayout.gate(matching: "F14")?.ref == "F14")
    #expect(sampleLayout.gate(matching: "Gate f-14")?.ref == "F14")
    #expect(sampleLayout.gate(matching: "B04")?.ref == "B4")
    #expect(sampleLayout.gate(matching: "Z99") == nil)
}

@Test func contextDetectsAtAirportVsPreview() {
    let now = Date()
    let departing = SampleFlights.delayedInbound(now: now).status! // SFO -> ORD
    let nearSFO = GeoPoint(latitude: 37.6165, longitude: -122.3880)
    let nearORD = GeoPoint(latitude: 41.9750, longitude: -87.9060)
    let farAway = GeoPoint(latitude: 30.2672, longitude: -97.7431)

    let atDep = AirportContext.resolve(for: departing, userLocation: nearSFO, at: now)
    #expect(atDep?.isAtAirport == true)
    #expect(atDep?.role == .departure)
    #expect(atDep?.endpoint.code == "SFO")

    let atArr = AirportContext.resolve(for: departing, userLocation: nearORD, at: now)
    #expect(atArr?.isAtAirport == true)
    #expect(atArr?.role == .arrival)
    #expect(atArr?.endpoint.code == "ORD")

    let previewDep = AirportContext.resolve(for: departing, userLocation: farAway, at: now)
    #expect(previewDep?.isAtAirport == false)
    #expect(previewDep?.role == .departure)
    #expect(previewDep?.endpoint.code == "SFO")

    let inFlight = SampleFlights.inFlight(now: now).status! // SEA -> JFK
    let previewArr = AirportContext.resolve(for: inFlight, userLocation: nil, at: now)
    #expect(previewArr?.isAtAirport == false)
    #expect(previewArr?.role == .arrival)
    #expect(previewArr?.endpoint.code == "JFK")
}

@Test func contextNeverSendsUserToOriginAfterFlightLeavesGate() {
    let now = Date()
    let nearSFO = GeoPoint(latitude: 37.6165, longitude: -122.3880)
    let departing = SampleFlights.delayedInbound(now: now).status! // SFO -> ORD
    var diverted = departing
    diverted.diverted = true
    let leftGate = [\FlightTimes.gateDeparture, \.takeoff, \.landing, \.gateArrival].map { event in
        var status = departing
        status.times[keyPath: event].actual = now.addingTimeInterval(-60)
        return status
    } + [diverted]

    #expect(Set(leftGate.map { $0.phase(at: now) }) == [.taxiing, .enRoute, .landed, .arrived, .diverted])
    for status in leftGate {
        let context = AirportContext.resolve(for: status, userLocation: nearSFO, at: now)
        #expect(context?.role == .arrival, "\(status.phase(at: now))")
        #expect(context?.endpoint.code == "ORD", "\(status.phase(at: now))")
        #expect(context?.isAtAirport == false, "\(status.phase(at: now))")
    }
}

@Test func corridorRouterFollowsCorridorAndFallsBackWhenNoGraph() {
    let start = GeoPoint(latitude: 37.6165, longitude: -122.3880)
    let end = GeoPoint(latitude: 37.6195, longitude: -122.3812)

    let routed = AirportRouter.estimateWalk(from: start, to: end, layout: sampleLayout)
    #expect(routed.method == .corridorGraph)
    #expect(routed.path.count >= 4)
    #expect(routed.distanceMeters > Geo.distanceMeters(start, end))
    #expect(routed.minutes >= 5)

    let fallback = AirportRouter.estimateWalk(from: start, to: end, layout: nil)
    #expect(fallback.method == .terminalFactor)
    #expect(fallback.path == [start, end])
    #expect(abs(fallback.distanceMeters - Geo.distanceMeters(start, end) * WalkEstimate.terminalDetourFactor) < 1.0)

    let here = AirportRouter.estimateWalk(from: start, to: start, layout: sampleLayout)
    #expect(here.isHere)
    #expect(here.timeLabel == "Here")
}

@Test func wayfindingPlanBuildsDepartureAndArrivalItems() {
    let now = Date()
    var departing = SampleFlights.delayedInbound(now: now).status! // SFO -> ORD
    let userAtSFO = GeoPoint(latitude: 37.6165, longitude: -122.3880)

    let plan = Wayfinding.plan(for: departing, userLocation: userAtSFO, at: now, layout: sampleLayout)!
    #expect(plan.context.role == .departure)
    #expect(plan.primary?.poi.kind == .gate)
    #expect(plan.primary?.poi.title == "Gate F14")
    #expect(plan.primary?.walk?.method == .corridorGraph)
    #expect(plan.items.contains { $0.poi.kind == .security })
    #expect(plan.items.contains { $0.poi.kind == .gate })

    departing.origin.terminal = "2" // The lounge is in T2, but F14 and its checkpoint are in T3.
    let conflicting = Wayfinding.plan(for: departing, userLocation: userAtSFO, at: now, layout: sampleLayout)!
    #expect(conflicting.items.contains { $0.poi.kind == .lounge && $0.poi.title.contains("Centurion") })
    #expect(!conflicting.items.contains { $0.poi.kind == .security })
}

@Test func wayfindingMergesMapKitFallbackWhenBundledLacksPOI() {
    let now = Date()
    var status = SampleFlights.delayedInbound(now: now).status!
    status.origin = Endpoint(code: "BOI", name: "Boise", coordinate: GeoPoint(latitude: 43.5644, longitude: -116.2228), terminal: "1", gate: "B7")
    let userAtBOI = GeoPoint(latitude: 43.5646, longitude: -116.2240)
    let mkGate = AirportPOI(
        id: "mk-gate-B7",
        kind: .gate,
        title: "Gate B7",
        coordinate: GeoPoint(latitude: 43.5650, longitude: -116.2215),
        source: .mapKit
    )

    let plan = Wayfinding.plan(for: status, userLocation: userAtBOI, at: now, layout: nil, extraPOIs: [mkGate])!
    #expect(plan.hasBundledLayout == false)
    #expect(plan.primary?.poi == mkGate)
    #expect(plan.primary?.walk?.method == .terminalFactor)
}

@Test func bundledWayfindingDataDecodesCleanly() {
    #expect(!AirportLayoutStore.byCode.isEmpty)
    for (code, layout) in AirportLayoutStore.byCode {
        #expect(code.count == 3)
        #expect(layout.code == code)
    }
}

@Test func wayfindingExcludesSecurityCheckpointsInOtherTerminals() {
    let now = Date()
    var status = SampleFlights.delayedInbound(now: now).status!
    status.origin = Endpoint(
        code: "ORD",
        name: "Chicago O'Hare",
        coordinate: GeoPoint(latitude: 41.9742, longitude: -87.9073),
        terminal: "1",
        gate: "B14"
    )
    let userNearB14 = GeoPoint(latitude: 41.9809, longitude: -87.9065)

    let plan = Wayfinding.plan(for: status, userLocation: userNearB14, at: now)!
    #expect(plan.primary?.poi.title == "Gate B14")
    #expect(!plan.items.contains { $0.poi.kind == .security })
    #expect(plan.missingKinds.contains(.security))
}

@Test(arguments: ["3", nil] as [String?])
func ordK6ExcludesBundledTerminalFiveSecurity(terminal: String?) {
    let now = Date()
    var status = SampleFlights.delayedInbound(now: now).status!
    status.origin = SampleAirports.ord
    status.origin.gate = "K6"
    status.origin.terminal = terminal

    let plan = Wayfinding.plan(for: status, userLocation: nil, at: now)!
    #expect(plan.primary?.poi.title == "Gate K6")
    #expect(plan.items.filter { $0.poi.kind == .security }.map(\.poi.title) == [])
    #expect(plan.missingKinds.contains(.security))
}

@Test(arguments: [
    ("B14", "Security Checkpoint 2"), ("C10", "Terminal 1 Security"),
    ("E1", "Security Checkpoint 5"), ("F2", "T2 Security Checkpoint"),
    ("G2", "Security Checkpoint 6"), ("H4", "Security Checkpoint 7 - Terminal 3"),
    ("Gate k-6", "Terminal 3 Security Checkpoint"), ("L5", "Security Checkpoint 9"),
])
func ordGateOnlyAcceptsMatchingMapKitSecurity(gate: String, title: String) throws {
    let now = Date()
    var status = SampleFlights.delayedInbound(now: now).status!
    status.origin = SampleAirports.ord
    status.origin.gate = gate
    let point = try #require(AirportLayoutStore.layout(for: "ORD")?.gate(matching: gate)?.coordinate)
    let candidates = [
        "Security Checkpoint", "Security Checkpoint 10", "Terminal 5 Security",
        "Terminal 3 Security Checkpoint 10", "Terminal 3", title,
    ].map {
        AirportPOI(id: $0, kind: .security, title: $0, coordinate: point, source: .mapKit)
    }
    let plan = Wayfinding.plan(for: status, userLocation: nil, at: now, extraPOIs: candidates)!
    #expect(plan.items.filter { $0.poi.kind == .security }.map(\.poi.title) == [title])
}

@Test func ordMGatesKeepBundledTerminalFiveSecurity() {
    let now = Date()
    var status = SampleFlights.delayedInbound(now: now).status!
    status.origin = SampleAirports.ord
    status.origin.gate = "M10"
    let plan = Wayfinding.plan(for: status, userLocation: nil, at: now)!
    let titles = plan.items.filter { $0.poi.kind == .security }.map(\.poi.title)
    #expect(Set(titles) == ["Security Checkpoint 10", "Security Checkpoint 11"])
}

@Test func wayfindingAnchorsSecurityToDepartureGateNotUserLocation() {
    let now = Date()
    var status = SampleFlights.delayedInbound(now: now).status!
    status.origin = Endpoint(
        code: "TST",
        name: "Test Hub",
        coordinate: GeoPoint(latitude: 41.9800, longitude: -87.9000),
        terminal: "1",
        gate: "B14"
    )
    let layout = AirportLayout(
        code: "TST",
        gates: [AirportGate(ref: "B14", lat: 41.9810, lon: -87.9065, level: 1)],
        security: [
            AirportNamedPOI(name: "T1 Security", lat: 41.9795, lon: -87.9060, level: 1),
            AirportNamedPOI(name: "T5 Security", lat: 41.9747, lon: -87.8910, level: 1),
        ]
    )
    let userAtT5 = GeoPoint(latitude: 41.9748, longitude: -87.8912)

    let plan = Wayfinding.plan(for: status, userLocation: userAtT5, at: now, layout: layout)!
    let securityTitles = plan.items.filter { $0.poi.kind == .security }.map(\.poi.title)
    #expect(securityTitles == ["T1 Security"])
}

@Test func wayfindingExcludesBaggageClaimsInOtherTerminals() {
    let now = Date()
    var status = SampleFlights.inFlight(now: now).status!
    status.destination = Endpoint(
        code: "EWR",
        name: "Newark Liberty",
        coordinate: GeoPoint(latitude: 40.6895, longitude: -74.1745),
        terminal: "A",
        gate: "A15",
        baggageClaim: "Carousel 3"
    )
    let userNearA15 = GeoPoint(latitude: 40.6834, longitude: -74.1832)

    let plan = Wayfinding.plan(for: status, userLocation: userNearA15, at: now)!
    #expect(plan.context.role == .arrival)
    #expect(plan.primary?.poi.title == "Gate A15")
    #expect(!plan.items.contains { $0.poi.kind == .baggage })
    #expect(plan.missingKinds.contains(.baggage))
}

@Test func wayfindingAnchorsBaggageToArrivalGateNotUserLocation() {
    let now = Date()
    var status = SampleFlights.inFlight(now: now).status!
    status.destination = Endpoint(
        code: "TST",
        name: "Test Hub",
        coordinate: GeoPoint(latitude: 41.9800, longitude: -87.9000),
        terminal: "1",
        gate: "B14",
        baggageClaim: "3"
    )
    let layout = AirportLayout(
        code: "TST",
        gates: [AirportGate(ref: "B14", lat: 41.9810, lon: -87.9065, level: 1)],
        baggage: [
            AirportBaggageClaim(name: "T5 Baggage Claim", ref: "3", lat: 41.9747, lon: -87.8910, level: 0),
            AirportBaggageClaim(name: "T1 Baggage Claim", ref: "3", lat: 41.9795, lon: -87.9060, level: 0),
        ]
    )
    let userAtT5 = GeoPoint(latitude: 41.9748, longitude: -87.8912)

    let plan = Wayfinding.plan(for: status, userLocation: userAtT5, at: now, layout: layout)!
    let baggageSubtitles = plan.items.filter { $0.poi.kind == .baggage }.compactMap(\.poi.subtitle)
    #expect(baggageSubtitles == ["T1 Baggage Claim"])
}

@Test func wayfindingNormalizesBaggageClaimCarouselPrefix() {
    let now = Date()
    let matchedLayout = AirportLayout(
        code: "TST",
        gates: [AirportGate(ref: "A1", lat: 40.0010, lon: -74.0010, level: 1)],
        baggage: [
            AirportBaggageClaim(name: "Baggage Claim Carousel 12", ref: nil, lat: 40.0012, lon: -74.0012, level: 0),
            AirportBaggageClaim(name: "Baggage Claim Carousel 2", ref: nil, lat: 40.0013, lon: -74.0013, level: 0),
            AirportBaggageClaim(name: "Baggage Claim 3", ref: "3", lat: 40.0014, lon: -74.0014, level: 0),
        ]
    )
    let genericLayout = AirportLayout(
        code: "TST",
        gates: [AirportGate(ref: "A1", lat: 40.0010, lon: -74.0010, level: 1)],
        baggage: [
            AirportBaggageClaim(name: "Baggage Claim", ref: nil, lat: 40.0014, lon: -74.0014, level: 0),
        ]
    )

    func arrivalPlan(baggageClaim: String?, layout: AirportLayout) -> WayfindingPlan {
        var status = SampleFlights.inFlight(now: now).status!
        status.destination = Endpoint(
            code: "TST",
            name: "Test Hub",
            coordinate: GeoPoint(latitude: 40.0000, longitude: -74.0000),
            terminal: "A",
            gate: "A1",
            baggageClaim: baggageClaim
        )
        return Wayfinding.plan(for: status, userLocation: nil, at: now, layout: layout)!
    }

    for raw in ["3", "Carousel 3", "carousel 3", "CAROUSEL 3", "  Carousel   3  ", "Carousel Carousel 3"] {
        let matched = arrivalPlan(baggageClaim: raw, layout: matchedLayout).primary!.poi
        #expect(matched.kind == .baggage)
        #expect(matched.title == "Carousel 3")
        #expect(matched.shortPinLabel == "BAG 3")
        #expect(matched.subtitle == "Baggage Claim 3")

        let generic = arrivalPlan(baggageClaim: raw, layout: genericLayout).primary!.poi
        #expect(generic.kind == .baggage)
        #expect(generic.title == "Carousel 3")
        #expect(generic.shortPinLabel == "BAG 3")
    }

    let carousel2 = arrivalPlan(baggageClaim: "Carousel 2", layout: matchedLayout).primary!.poi
    #expect(carousel2.title == "Carousel 2")
    #expect(carousel2.shortPinLabel == "BAG 2")
    #expect(carousel2.subtitle == "Baggage Claim Carousel 2")

    let emptyPrefix = arrivalPlan(baggageClaim: "Carousel", layout: genericLayout).primary!.poi
    #expect(emptyPrefix.title == "Baggage Claim")
    #expect(emptyPrefix.shortPinLabel == "Baggage Claim")
}

@Test func baggageClaimTitleAndPinLabelAvoidDuplicatePrefixes() {
    #expect(Wayfinding.baggageClaimTitle("3") == "Carousel 3")
    #expect(Wayfinding.baggageClaimTitle("Carousel 3") == "Carousel 3")
    #expect(Wayfinding.baggageClaimTitle("Carousel D4") == "Carousel D4")
    #expect(Wayfinding.baggageClaimTitle("  carousel   31  ") == "Carousel 31")
    #expect(Wayfinding.baggageClaimTitle("Carousel Carousel 3") == "Carousel 3")
    #expect(Wayfinding.baggageClaimTitle("Carousel") == nil)
    #expect(Wayfinding.baggageClaimTitle("   ") == nil)

    let point = GeoPoint(latitude: 40.0, longitude: -74.0)
    #expect(AirportPOI(id: "1", kind: .baggage, title: "Carousel 3", coordinate: point, source: .bundledOSM).shortPinLabel == "BAG 3")
    #expect(AirportPOI(id: "2", kind: .baggage, title: "Carousel Carousel 3", coordinate: point, source: .mapKit).shortPinLabel == "BAG 3")
    #expect(AirportPOI(id: "3", kind: .baggage, title: "Baggage Claim", coordinate: point, source: .bundledOSM).shortPinLabel == "Baggage Claim")
    #expect(AirportPOI(id: "4", kind: .gate, title: "Gate F14", coordinate: point, source: .bundledOSM).shortPinLabel == "F14")
    #expect(AirportPOI(id: "5", kind: .security, title: "T3 Security", coordinate: point, source: .bundledOSM).shortPinLabel == "SEC")
    #expect(AirportPOI(id: "6", kind: .lounge, title: "Centurion Lounge", coordinate: point, source: .bundledOSM).shortPinLabel == "LOUNGE")
}
