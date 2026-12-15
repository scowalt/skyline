import Foundation

public enum SkylineAPIError: Error, Hashable, Sendable {
    case notConfigured
    case unauthorized
    case notFound
    case flightNotFound
    case invalidRequest(String)
    case server(status: Int)
    case offline
    /// The airline didn't answer in time; asking again shortly usually works.
    case airlineSlow
    case undecodable
    case transport(String)

    public var message: String {
        switch self {
        case .notConfigured: "Add your Skyline server and token in Settings."
        case .unauthorized: "The Skyline server rejected the API token."
        case .notFound: "That flight is no longer tracked."
        case .flightNotFound: "The airline has no flight with that number on that date."
        case .invalidRequest(let message): message
        case .server(let status): "The Skyline server returned an error (\(status))."
        case .offline: "You're offline."
        case .airlineSlow: "The airline did not answer. Try again shortly."
        case .undecodable: "The Skyline server sent a response Skyline couldn't read."
        case .transport(let message): message
        }
    }
}

public struct AddFlightRequest: Codable, Hashable, Sendable {
    public var ident: String
    public var date: FlightDate
    public var source: FlightSource
    public var faFlightID: String?
    public var confirmationCode: String?
    public var seat: String?
    public var notes: String?
    public var force: Bool?

    public init(ident: String, date: FlightDate, source: FlightSource = .app, faFlightID: String? = nil, confirmationCode: String? = nil, seat: String? = nil, notes: String? = nil, force: Bool? = nil) {
        self.ident = ident
        self.date = date
        self.source = source
        self.faFlightID = faFlightID
        self.confirmationCode = confirmationCode
        self.seat = seat
        self.notes = notes
        self.force = force
    }

    enum CodingKeys: String, CodingKey {
        case ident, date, source, seat, notes, force
        case faFlightID = "fa_flight_id"
        case confirmationCode = "confirmation_code"
    }
}

/// Points a tracked flight at the flight the user was rebooked onto (`PATCH /v1/flights/:id`).
public struct MoveFlightRequest: Codable, Hashable, Sendable {
    public var ident: String
    public var date: FlightDate
    public var faFlightID: String?

    public init(ident: String, date: FlightDate, faFlightID: String? = nil) {
        self.ident = ident
        self.date = date
        self.faFlightID = faFlightID
    }

    enum CodingKeys: String, CodingKey {
        case ident, date
        case faFlightID = "fa_flight_id"
    }
}

public enum PushEnvironment: String, Codable, Hashable, Sendable {
    case sandbox
    case production
}

public struct DeviceRegistration: Encodable, Hashable, Sendable {
    public var deviceID: String
    public var apnsToken: String
    public var liveActivityStartToken: String?
    public var environment: PushEnvironment

    public init(deviceID: String, apnsToken: String, liveActivityStartToken: String?, environment: PushEnvironment) {
        self.deviceID = deviceID
        self.apnsToken = apnsToken
        self.liveActivityStartToken = liveActivityStartToken
        self.environment = environment
    }

    enum CodingKeys: String, CodingKey {
        case environment
        case deviceID = "device_id"
        case apnsToken = "apns_token"
        case liveActivityStartToken = "live_activity_start_token"
    }
}

struct LiveActivityRegistration: Encodable {
    var deviceID: String
    var pushToken: String

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case pushToken = "push_token"
    }
}

public struct FlightsResponse: Decodable, Sendable {
    public var flights: [TrackedFlight]
}

public struct FlightResponse: Decodable, Sendable {
    public var flight: TrackedFlight
}

public struct SearchResponse: Decodable, Sendable {
    public var matches: [FlightStatus]
}

struct ErrorResponse: Decodable {
    var error: String
    var message: String?
}

public struct SkylineAPI: Hashable, Sendable {
    public let baseURL: URL
    public let token: String

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    public func listFlights() -> HTTPRequest {
        request(.get, path: ["v1", "flights"])
    }

    public func addFlight(_ body: AddFlightRequest) -> HTTPRequest {
        request(.post, path: ["v1", "flights"], body: body)
    }

    public func search(ident: String, date: FlightDate) -> HTTPRequest {
        request(.get, path: ["v1", "flights", "search"], query: [URLQueryItem(name: "ident", value: ident), URLQueryItem(name: "date", value: date.description)])
    }

    public func moveFlight(_ id: FlightID, to body: MoveFlightRequest) -> HTTPRequest {
        request(.patch, path: ["v1", "flights", id.rawValue], body: body)
    }

    public func refreshFlight(_ id: FlightID) -> HTTPRequest {
        request(.post, path: ["v1", "flights", id.rawValue, "refresh"])
    }

    public func deleteFlight(_ id: FlightID) -> HTTPRequest {
        request(.delete, path: ["v1", "flights", id.rawValue])
    }

    public func registerDevice(_ body: DeviceRegistration) -> HTTPRequest {
        request(.post, path: ["v1", "devices"], body: body)
    }

    public func registerLiveActivity(flight: FlightID, deviceID: String, pushToken: String) -> HTTPRequest {
        request(.post, path: ["v1", "flights", flight.rawValue, "live-activity"], body: LiveActivityRegistration(deviceID: deviceID, pushToken: pushToken))
    }

    public static func decode<T: Decodable>(_ type: T.Type, from response: HTTPResponse) throws(SkylineAPIError) -> T {
        try check(response)
        do {
            return try decoder.decode(T.self, from: response.body)
        } catch {
            throw .undecodable
        }
    }

    public static func check(_ response: HTTPResponse) throws(SkylineAPIError) {
        guard !response.isSuccess else { return }
        let error = try? decoder.decode(ErrorResponse.self, from: response.body)
        switch (response.status, error?.error) {
        case (401, _): throw .unauthorized
        case (404, "flight_not_found"): throw .flightNotFound
        case (404, _): throw .notFound
        case (502, "upstream_unavailable"): throw .airlineSlow
        case (400, _), (409, _), (422, _), (502, _): throw .invalidRequest(error?.message ?? "The Skyline server rejected that request.")
        default: throw .server(status: response.status)
        }
    }

    private func request(_ method: HTTPRequest.Method, path: [String], query: [URLQueryItem] = [], body: (some Encodable)? = Optional<Int>.none) -> HTTPRequest {
        var url = baseURL
        for segment in path {
            url.appendPathComponent(segment)
        }
        if !query.isEmpty, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.queryItems = query
            url = components.url ?? url
        }
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
        var data: Data?
        if let body {
            headers["Content-Type"] = "application/json"
            data = try? Self.encoder.encode(body)
        }
        return HTTPRequest(method: method, url: url, headers: headers, body: data)
    }
}
