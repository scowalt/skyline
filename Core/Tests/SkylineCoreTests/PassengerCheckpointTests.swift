import Foundation
import Testing
@testable import SkylineCore

struct CheckpointCase: Sendable, CustomTestStringConvertible {
    var code: String
    var gate: String
    var terminal: String
    /// Bundled checkpoints that serve the gate, nearest first. Empty means the bundle has none.
    var serving: [GeoPoint] = []

    var testDescription: String { "\(code) \(gate)" }
}

private func point(_ latitude: Double, _ longitude: Double) -> GeoPoint {
    GeoPoint(latitude: latitude, longitude: longitude)
}

private func departurePlan(
    code: String, gate: String, terminal: String?, at coordinate: GeoPoint,
    layout: AirportLayout? = nil, extraPOIs: [AirportPOI] = []
) throws -> WayfindingPlan {
    let now = Date()
    var status = try #require(SampleFlights.delayedInbound(now: now).status)
    status.origin = Endpoint(code: code, name: code, coordinate: coordinate, terminal: terminal, gate: gate)
    return try #require(Wayfinding.plan(for: status, userLocation: nil, at: now, layout: layout, extraPOIs: extraPOIs))
}

private func security(_ plan: WayfindingPlan) -> [AirportPOI] {
    plan.items.map(\.poi).filter { $0.kind == .security }
}

private func mapKitSecurity(_ title: String, at coordinate: GeoPoint) -> AirportPOI {
    AirportPOI(id: title, kind: .security, title: title, coordinate: coordinate, source: .mapKit)
}

@Test(arguments: [
    CheckpointCase(code: "BOS", gate: "B15", terminal: "B", serving: [point(42.36146, -71.01909), point(42.36229, -71.01775)]),
    CheckpointCase(code: "BOS", gate: "C10", terminal: "C"),
    CheckpointCase(code: "DCA", gate: "A1", terminal: "1"),
    CheckpointCase(code: "DCA", gate: "B15", terminal: "2", serving: [point(38.8523, -77.04275), point(38.85495, -77.04384)]),
    CheckpointCase(code: "DTW", gate: "A1", terminal: "EM"),
    CheckpointCase(code: "DTW", gate: "D14", terminal: "N", serving: [point(42.22509, -83.34879), point(42.22648, -83.34776)]),
    CheckpointCase(code: "HNL", gate: "G10", terminal: "2"),
    CheckpointCase(code: "SAN", gate: "122", terminal: "1", serving: [point(32.73159, -117.19438)]),
    CheckpointCase(code: "DFW", gate: "C27", terminal: "C"),
    CheckpointCase(code: "LAX", gate: "41", terminal: "4"),
    CheckpointCase(code: "SFO", gate: "F14", terminal: "3", serving: [point(37.61827, -122.38653)]),
    CheckpointCase(code: "SJC", gate: "17", terminal: "B", serving: [point(37.36514, -121.92461)]),
], [true, false])
func bundledSecurityServesTheDepartureGate(_ checkpoint: CheckpointCase, hasTerminal: Bool) throws {
    let gate = try #require(AirportLayoutStore.layout(for: checkpoint.code)?.gate(matching: checkpoint.gate))
    let plan = try departurePlan(
        code: checkpoint.code, gate: checkpoint.gate,
        terminal: hasTerminal ? checkpoint.terminal : nil, at: gate.coordinate
    )
    let pins = security(plan)

    #expect(pins.first?.coordinate == checkpoint.serving.first)
    #expect(pins.filter { !checkpoint.serving.contains($0.coordinate) }.map(\.title) == [])
    #expect(plan.missingKinds.contains(.security) == checkpoint.serving.isEmpty)
}

private let phxA24 = point(33.43775, -112.00225)

@Test(arguments: ["Terminal 3", "Terminal 4 Security Exit", "Security Checkpoint", "Terminal 3 Security Checkpoint"])
func phxRejectsUnusableMapKitSecurity(title: String) throws {
    let plan = try departurePlan(
        code: "PHX", gate: "A24", terminal: "4", at: phxA24,
        extraPOIs: [mapKitSecurity(title, at: phxA24)]
    )
    #expect(security(plan).map(\.title) == [])
    #expect(plan.missingKinds.contains(.security))
}

@Test func phxPicksItsTerminalCheckpointOverCloserMapKitResults() throws {
    let closer = ["Terminal 3", "Terminal 4 Security Exit", "Security Checkpoint", "Terminal 3 Security Checkpoint"]
        .map { mapKitSecurity($0, at: phxA24) }
    let correct = mapKitSecurity("Terminal 4 Security Checkpoint", at: point(33.4358, -111.9998))
    let plan = try departurePlan(
        code: "PHX", gate: "A24", terminal: "4", at: phxA24, extraPOIs: closer + [correct]
    )
    #expect(security(plan) == [correct])
}

@Test(arguments: [("AUS", "15"), ("DEN", "B15"), ("PDX", "C4"), ("SEA", "B1")])
func sharedSecurityRemainsAvailable(code: String, gate: String) throws {
    let layout = try #require(AirportLayoutStore.layout(for: code))
    let location = try #require(layout.gate(matching: gate)?.coordinate)
    let plan = try departurePlan(code: code, gate: gate, terminal: nil, at: location)
    #expect(!security(plan).isEmpty)
}

@Test(arguments: [
    ("JAX", point(30.492469, -81.687813), point(30.4915848, -81.6852618)),
    ("CVG", point(39.048801, -84.667801), point(39.054947, -84.6561648)),
], ["A1", nil] as [String?])
func sharedPassengerCheckpointNeedsNoTerminalLabel(
    _ sample: (String, GeoPoint, GeoPoint), gate: String?
) throws {
    let (code, airport, entrance) = sample
    let now = Date()
    var status = try #require(SampleFlights.delayedInbound(now: now).status)
    status.origin = Endpoint(code: code, name: code, coordinate: airport, gate: gate)
    let checkpoint = mapKitSecurity("Security Checkpoint", at: entrance)
    let plan = try #require(Wayfinding.plan(
        for: status, userLocation: nil, at: now,
        extraPOIs: [mapKitSecurity("Security Exit", at: airport), checkpoint]
    ))
    #expect(security(plan) == [checkpoint])
}

@Test func mapKitRanksEligibleCheckpointsByDistance() throws {
    let far = mapKitSecurity("Terminal 4 Security Checkpoint", at: point(33.4358, -111.9998))
    let near = mapKitSecurity("T4 Security", at: phxA24)
    let plan = try departurePlan(code: "PHX", gate: "A24", terminal: nil, at: phxA24, extraPOIs: [far, near])
    #expect(security(plan) == [near])
}

@Test(arguments: [true, false])
func otherAirportsRejectWrongTerminalsAndExits(bundled: Bool) throws {
    let gate = point(40.0010, -74.0010)
    let named = [
        ("Terminal 1 Security Checkpoint", gate),
        ("Terminal 2 Security Exit", gate),
        ("Terminal 2 Security Checkpoint", point(40.0020, -74.0020)),
    ]
    let layout = AirportLayout(
        code: "TST",
        gates: [AirportGate(ref: "12", lat: gate.latitude, lon: gate.longitude)],
        security: bundled ? named.map { AirportNamedPOI(name: $0.0, lat: $0.1.latitude, lon: $0.1.longitude) } : []
    )
    let plan = try departurePlan(
        code: "TST", gate: "12", terminal: "2", at: gate, layout: layout,
        extraPOIs: bundled ? [] : named.map { mapKitSecurity($0.0, at: $0.1) }
    )
    #expect(security(plan).map(\.title) == ["Terminal 2 Security Checkpoint"])
}
