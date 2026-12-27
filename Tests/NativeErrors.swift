import ActivityKit
import Foundation
import SkylineCore
import SkylineKit
import Synchronization
import UserNotifications

nonisolated private final class Intercept: URLProtocol, @unchecked Sendable {
    enum Reply { case status(Int), offline(URLError.Code) }
    static let reply = Mutex(Reply.status(200))
    static let reports = Mutex<[String]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        precondition(url.host == "skyline.invalid")
        if url.path == "/v1/native-errors" {
            precondition(request.httpMethod == "POST" && url.absoluteString == "https://skyline.invalid/v1/native-errors")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            precondition(request.value(forHTTPHeaderField: "User-Agent") == "Skyline")
            precondition(request.timeoutInterval <= 5)
            let body = request.httpBody ?? Data(reading: request.httpBodyStream!)
            var expected = try! JSONDecoder().decode([String: String].self, from: Data(contentsOf: Bundle.main.url(forResource: "native-error", withExtension: "json")!))
            let actual = try! JSONDecoder().decode([String: String].self, from: body)
            expected["code"] = actual["code"]
            precondition(actual == expected)
            Self.reports.withLock { $0.append(actual["code"]!) }
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        switch Self.reply.withLock({ $0 }) {
        case .offline(let code): client?.urlProtocol(self, didFailWithError: URLError(code))
        case .status(let status):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("{".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

nonisolated private extension Data {
    init(reading stream: InputStream) {
        stream.open()
        defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 256)
        let count = stream.read(&bytes, maxLength: bytes.count)
        self.init(bytes.prefix(count))
    }
}

nonisolated private extension URLSessionConfiguration {
    @objc static var intercepted: URLSessionConfiguration {
        let config = URLSessionConfiguration.default
        config.protocolClasses = [Intercept.self]
        return config
    }
}

@main struct Replay {
    static func main() async throws {
        let config = URLSessionConfiguration.self
        method_exchangeImplementations(class_getClassMethod(config, #selector(getter: URLSessionConfiguration.ephemeral))!,
                                       class_getClassMethod(config, #selector(getter: URLSessionConfiguration.intercepted))!)
        let store = SnapshotStore.shared!
        let file = store.directory.appending(path: "outbox.json")
        let id = FlightID("fixture")
        NativeFailure.outboxRead.report()
        try await Task.sleep(for: .milliseconds(100))
        precondition(Intercept.reports.withLock { $0.isEmpty })
        let first = AppModel(launchArguments: [])
        precondition(first.isConfigured && first.outbox.isEmpty)
        var edits = Outbox()
        edits.delete(id)
        try store.save(edits)
        let model = AppModel(launchArguments: [])
        precondition(model.outbox == edits)
        let vault = KeychainVault()
        let server = vault.serverConfig!
        precondition(vault.saveServerConfig(ServerConfig(baseURL: URL(string: "https://other.invalid")!, token: "fixture")))
        NativeFailure.outboxWrite.report()
        try await Task.sleep(for: .milliseconds(100))
        precondition(vault.saveServerConfig(server))
        let service = LiveFlightService(config: server)
        NativeFailure.pushRegistration.report(unlessExpected: UNError(.notificationsNotAllowed))
        NativeFailure.activityStart.report(unlessExpected: ActivityAuthorizationError.denied)
        NativeFailure.activityStart.report(unlessExpected: ActivityAuthorizationError.globalMaximumExceeded)
        NativeFailure.activityStart.report(unlessExpected: CancellationError())
        Intercept.reply.withLock { $0 = .status(404) }
        try? await service.registerLiveActivity(flight: id, deviceID: "device", pushToken: "token")
        for reply: Intercept.Reply in [.status(401), .status(403), .status(500), .offline(.cancelled), .offline(.timedOut), .offline(.notConnectedToInternet)] {
            Intercept.reply.withLock { $0 = reply }
            await model.didRegisterForRemoteNotifications(token: Data([1]))
            precondition(!model.deviceRegistered)
            try? await service.registerLiveActivity(flight: id, deviceID: "device", pushToken: "token")
        }
        try await Task.sleep(for: .milliseconds(100))
        precondition(Intercept.reports.withLock { $0.isEmpty })
        print("PASS Missing file, valid edits, authorization, server errors, offline and cancellation stay quiet")
        try Data("{".utf8).write(to: file)
        let demo = AppModel(launchArguments: ["-demo", "-offline"])
        await demo.delete(id)
        NativeFailure.activityStart.report(unlessExpected: ActivityAuthorizationError.persistenceFailure)
        try await Task.sleep(for: .milliseconds(100))
        precondition(Intercept.reports.withLock { $0.isEmpty })
        let saved = FlightSnapshot(fetchedAt: Date(timeIntervalSince1970: 12345), flights: [])
        try store.save(saved, as: .widget)
        try Data("{".utf8).write(to: store.directory.appending(path: "snapshot-app.json"))
        for _ in 0..<2 {
            let restored = AppModel(launchArguments: [])
            precondition(restored.fetchedAt == saved.fetchedAt)
            precondition(restored.outbox.isEmpty && FileManager.default.fileExists(atPath: file.path))
        }
        print("PASS Corrupt pending edits still return an empty list and the file remains")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        let blocked = AppModel(launchArguments: [])
        precondition(blocked.outbox.isEmpty)
        await blocked.delete(id)
        precondition(blocked.outbox == edits && blocked.issue == .offline)
        print("PASS Failed save leaves the pending change in memory for retry")
        Intercept.reply.withLock { $0 = .status(400) }
        await model.didRegisterForRemoteNotifications(token: Data([2]))
        precondition(!model.deviceRegistered)
        try? await service.registerLiveActivity(flight: id, deviceID: "device", pushToken: "token")
        Intercept.reply.withLock { $0 = .status(204) }
        await model.didRegisterForRemoteNotifications(token: Data([3]))
        precondition(model.deviceRegistered)
        try FileManager.default.removeItem(at: file)
        Intercept.reply.withLock { $0 = .status(200) }
        let cached = await LiveFlightService.refreshIfStale(maxAge: 0, writer: .widget)
        precondition(cached == saved)
        await blocked.refresh()
        precondition(blocked.outbox.isEmpty && blocked.issue == .undecodable)
        print("PASS Successful retry drains the queue, malformed flight data keeps the original error")
        NativeFailure.activityStart.report(unlessExpected: ActivityAuthorizationError.persistenceFailure)
        NativeFailure.pushRegistration.report(unlessExpected: CocoaError(.featureUnsupported))
        try await Task.sleep(for: .milliseconds(500))
        let actual = Intercept.reports.withLock { $0.sorted() }
        let expected = [
            "outbox_decode", "outbox_read", "outbox_write", "snapshot_decode", "response_decode",
            "device_registration", "activity_registration", "activity_start", "push_registration",
        ].sorted()
        print("Reports expected:", expected)
        print("Reports observed:", actual)
        guard actual == expected else { print("FAIL Missing or duplicate reports"); exit(1) }
        print("PASS Skyline native error replay")
    }
}
