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
    departing.origin.terminal = "2" // SFO Centurion Lounge is in T2 in lounges.json
    let userAtSFO = GeoPoint(latitude: 37.6165, longitude: -122.3880)

    let plan = Wayfinding.plan(for: departing, userLocation: userAtSFO, at: now, layout: sampleLayout)!
    #expect(plan.context.role == .departure)
    #expect(plan.primary?.poi.kind == .gate)
    #expect(plan.primary?.poi.title == "Gate F14")
    #expect(plan.primary?.walk?.method == .corridorGraph)
    #expect(plan.items.contains { $0.poi.kind == .security })
    #expect(plan.items.contains { $0.poi.kind == .lounge && $0.poi.title.contains("Centurion") })
    #expect(plan.items.contains { $0.poi.kind == .gate })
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
