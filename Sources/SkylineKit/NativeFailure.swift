import ActivityKit
import Foundation
import UserNotifications

public enum NativeFailure: String, Sendable {
    case outboxRead = "outbox_read"
    case outboxDecode = "outbox_decode"
    case outboxWrite = "outbox_write"
    case snapshotDecode = "snapshot_decode"
    case responseDecode = "response_decode"
    case pushRegistration = "push_registration"
    case deviceRegistration = "device_registration"
    case activityStart = "activity_start"
    case activityRegistration = "activity_registration"

    public func report(unlessExpected error: (any Error)? = nil) {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        if let error = error as? URLError {
            if HTTPTransport.offlineCodes.contains(error.code) { return }
            if [.cancelled, .userCancelledAuthentication, .userAuthenticationRequired, .callIsActive].contains(error.code) { return }
        }
        if (error as? CocoaError)?.code == .userCancelled || (error as? UNError)?.code == .notificationsNotAllowed { return }
        if let error = error as? ActivityAuthorizationError {
            switch error {
            case .denied, .unsupported, .globalMaximumExceeded, .targetMaximumExceeded, .visibility, .reconnectNotPermitted: return
            default: break
            }
        }
        Task { await Self.reporter.send(self) }
    }

    private static let reporter = Reporter()

    private actor Reporter {
        private var nextReport: [NativeFailure: ContinuousClock.Instant] = [:]
        private let session: URLSession = {
            let config = URLSessionConfiguration.ephemeral
            config.waitsForConnectivity = false
            config.timeoutIntervalForResource = 5
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            return URLSession(configuration: config)
        }()

        func send(_ failure: NativeFailure) async {
            if let next = nextReport[failure], .now < next { return }
            let environment = ProcessInfo.processInfo.environment
            guard let bundleID = Bundle.main.bundleIdentifier,
                  ["com.scowalt.skyline", "com.scowalt.skyline.widget"].contains(bundleID),
                  environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1", environment["XCTestConfigurationFilePath"] == nil,
                  !Preferences().usesDemoData, !Preferences().disconnectedFromServer,
                  let server = KeychainVault().serverConfig, !server.token.isEmpty,
                  let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
                  build.wholeMatch(of: /[0-9]{1,12}(\.[0-9]{1,10}){0,2}/) != nil else { return }
            let base = server.baseURL
            guard base.scheme == "https", base.user == nil, base.password == nil, base.port == nil,
                  base.query == nil, base.fragment == nil, base.path.isEmpty || base.path == "/",
                  let host = base.host,
                  host == ServerConfig.bundled()?.baseURL.host || host == "skyline-worker.scowalt.workers.dev" || host == "skyline.scowalt.com" else { return }
            nextReport[failure] = .now.advanced(by: .seconds(15 * 60))
            var request = URLRequest(url: base.appending(path: "v1/native-errors"), timeoutInterval: 5)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(server.token)", forHTTPHeaderField: "Authorization")
            request.setValue("Skyline", forHTTPHeaderField: "User-Agent")
            request.setValue("en", forHTTPHeaderField: "Accept-Language")
            request.httpBody = try? JSONEncoder().encode(["code": failure.rawValue, "platform": "ios", "build": build])
            _ = try? await session.data(for: request, delegate: RejectRedirects())
        }
    }

    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}
