import Foundation
import SkylineCore

public protocol FlightService: Sendable {
    func flights() async throws(SkylineAPIError) -> [TrackedFlight]
    func search(ident: String, date: FlightDate) async throws(SkylineAPIError) -> [FlightStatus]
    func add(_ request: AddFlightRequest) async throws(SkylineAPIError) -> TrackedFlight
    func move(_ id: FlightID, to request: MoveFlightRequest) async throws(SkylineAPIError) -> TrackedFlight
    func refreshFlight(_ id: FlightID) async throws(SkylineAPIError) -> TrackedFlight
    func delete(_ id: FlightID) async throws(SkylineAPIError)
    func registerDevice(_ registration: DeviceRegistration) async throws(SkylineAPIError)
    func registerLiveActivity(flight: FlightID, deviceID: String, pushToken: String) async throws(SkylineAPIError)
}

public struct LiveFlightService: FlightService {
    public let api: SkylineAPI
    private let transport: HTTPTransport

    public init(config: ServerConfig, transport: HTTPTransport = HTTPTransport()) {
        api = SkylineAPI(baseURL: config.baseURL, token: config.token)
        self.transport = transport
    }

    private func decode<T: Decodable>(_ type: T.Type, from request: HTTPRequest) async throws(SkylineAPIError) -> T {
        let response = try await transport.send(request)
        do throws(SkylineAPIError) {
            return try SkylineAPI.decode(type, from: response)
        } catch {
            if error == .undecodable { NativeFailure.responseDecode.report() }
            throw error
        }
    }

    public func flights() async throws(SkylineAPIError) -> [TrackedFlight] {
        try await decode(FlightsResponse.self, from: api.listFlights()).flights
    }

    public func search(ident: String, date: FlightDate) async throws(SkylineAPIError) -> [FlightStatus] {
        try await decode(SearchResponse.self, from: api.search(ident: ident, date: date)).matches
    }

    public func add(_ request: AddFlightRequest) async throws(SkylineAPIError) -> TrackedFlight {
        try await decode(FlightResponse.self, from: api.addFlight(request)).flight
    }

    public func move(_ id: FlightID, to request: MoveFlightRequest) async throws(SkylineAPIError) -> TrackedFlight {
        try await decode(FlightResponse.self, from: api.moveFlight(id, to: request)).flight
    }

    public func refreshFlight(_ id: FlightID) async throws(SkylineAPIError) -> TrackedFlight {
        try await decode(FlightResponse.self, from: api.refreshFlight(id)).flight
    }

    public func delete(_ id: FlightID) async throws(SkylineAPIError) {
        try SkylineAPI.check(await transport.send(api.deleteFlight(id)))
    }

    public func registerDevice(_ registration: DeviceRegistration) async throws(SkylineAPIError) {
        try SkylineAPI.check(await transport.send(api.registerDevice(registration), registrationFailure: .deviceRegistration))
    }

    public func registerLiveActivity(flight: FlightID, deviceID: String, pushToken: String) async throws(SkylineAPIError) {
        let request = api.registerLiveActivity(flight: flight, deviceID: deviceID, pushToken: pushToken)
        try SkylineAPI.check(await transport.send(request, registrationFailure: .activityRegistration))
    }

    public static func refreshIfStale(maxAge: TimeInterval, writer: SnapshotStore.Writer) async -> FlightSnapshot? {
        let store = SnapshotStore.shared
        let cached = store?.latestWithPendingChanges()
        if let cached, Date.now.timeIntervalSince(cached.fetchedAt) < maxAge { return cached }
        guard let config = KeychainVault().serverConfig else { return cached }
        do {
            let snapshot = FlightSnapshot(fetchedAt: .now, flights: try await LiveFlightService(config: config).flights())
            try? store?.save(snapshot, as: writer)
            return store?.latestWithPendingChanges() ?? snapshot
        } catch {
            return cached
        }
    }
}

public actor DemoFlightService: FlightService {
    private var stored: [TrackedFlight]
    /// Fails every request as if the phone had no network (`-demo -offline`).
    private let offline: Bool

    public init(now: Date = .now, offline: Bool = false) {
        stored = SampleFlights.all(now: now)
        self.offline = offline
    }

    public func flights() async throws(SkylineAPIError) -> [TrackedFlight] {
        if offline { throw .offline }
        return stored
    }

    public func search(ident: String, date: FlightDate) async throws(SkylineAPIError) -> [FlightStatus] {
        if offline { throw .offline }
        guard let parsed = FlightIdent(ident) else { throw .invalidRequest("Enter an airline code and flight number, like UA 123.") }
        var status = SampleFlights.tomorrow(now: date.startOfDayUTC.addingTimeInterval(-10 * 3600)).status!
        status.ident = parsed.normalized
        status.identICAO = nil
        status.airlineIATA = parsed.airline
        status.flightNumber = parsed.number
        status.faFlightID = "\(parsed.normalized)-\(date)-demo"
        return [status]
    }

    public func add(_ request: AddFlightRequest) async throws(SkylineAPIError) -> TrackedFlight {
        if offline { throw .offline }
        let matches = try await search(ident: request.ident, date: request.date)
        let now = Date.now
        let flight = TrackedFlight(
            id: FlightID("flt_demo_\(stored.count)"),
            ident: matches[0].ident,
            flightDate: request.date,
            source: request.source,
            confirmationCode: request.confirmationCode,
            seat: request.seat,
            notes: request.notes,
            status: matches[0],
            createdAt: now,
            updatedAt: now
        )
        stored.append(flight)
        return flight
    }

    public func move(_ id: FlightID, to request: MoveFlightRequest) async throws(SkylineAPIError) -> TrackedFlight {
        if offline { throw .offline }
        guard let index = stored.firstIndex(where: { $0.id == id }) else { throw .notFound }
        let match = try await search(ident: request.ident, date: request.date)[0]
        var flight = stored[index]
        guard flight.ident != match.ident || flight.flightDate != request.date else { return flight }
        flight.movedFrom.append(PreviousFlight(ident: flight.ident, flightDate: flight.flightDate))
        flight.ident = match.ident
        flight.flightDate = request.date
        flight.seat = nil
        flight.status = match
        flight.inbound = nil
        flight.updatedAt = .now
        stored[index] = flight
        return flight
    }

    public func refreshFlight(_ id: FlightID) async throws(SkylineAPIError) -> TrackedFlight {
        if offline { throw .offline }
        guard let flight = stored.first(where: { $0.id == id }) else { throw .notFound }
        return flight
    }

    public func delete(_ id: FlightID) async throws(SkylineAPIError) {
        if offline { throw .offline }
        stored.removeAll { $0.id == id }
    }

    public func registerDevice(_ registration: DeviceRegistration) async throws(SkylineAPIError) {}

    public func registerLiveActivity(flight: FlightID, deviceID: String, pushToken: String) async throws(SkylineAPIError) {}
}
