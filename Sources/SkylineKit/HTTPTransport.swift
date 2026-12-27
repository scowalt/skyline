import Foundation
import SkylineCore

public struct HTTPTransport: Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        return URLSession(configuration: configuration)
    }()

    static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet,
        .networkConnectionLost,
        .timedOut,
        .cannotFindHost,
        .cannotConnectToHost,
        .dnsLookupFailed,
        .dataNotAllowed,
        .internationalRoamingOff,
    ]

    private let userAgent: String

    public init(bundle: Bundle = .main) {
        let version = bundle.infoDictionary?["CFBundleShortVersionString"] as? String
        userAgent = version.map { "Skyline/\($0)" } ?? "Skyline"
    }

    public func send(_ request: HTTPRequest, registrationFailure: NativeFailure? = nil) async throws(SkylineAPIError) -> HTTPResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await Self.session.data(for: urlRequest)
            guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            let status = response.statusCode
            if let registrationFailure, (400..<500).contains(status), ![401, 403, 408, 429].contains(status),
               !(status == 404 && registrationFailure == .activityRegistration) {
                registrationFailure.report()
            }
            return HTTPResponse(status: status, body: data)
        } catch let error as URLError where Self.offlineCodes.contains(error.code) {
            throw .offline
        } catch {
            registrationFailure?.report(unlessExpected: error)
            throw .transport(error.localizedDescription)
        }
    }
}
