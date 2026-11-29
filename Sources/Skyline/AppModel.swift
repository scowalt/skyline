import ActivityKit
import Foundation
import Observation
import SkylineCore
import SkylineKit
import UIKit
import UserNotifications
import WidgetKit

@Observable
final class AppModel {
    enum Connection: Equatable {
        case demo
        case unconfigured
        case configured(ServerConfig)
    }

    private(set) var connection: Connection
    private(set) var flights: [TrackedFlight] = []
    private(set) var fetchedAt: Date?
    private(set) var isRefreshing = false
    private(set) var issue: SkylineAPIError?
    private(set) var notificationsAllowed: Bool?
    private(set) var deviceRegistered = false
    var now = Date.now
    var path: [FlightID] = []

    @ObservationIgnored private var service: any FlightService
    @ObservationIgnored private let vault = KeychainVault()
    @ObservationIgnored private var apnsToken: String?
    @ObservationIgnored private var pushToStartToken: String?
    @ObservationIgnored private var observedActivities: Set<String> = []
    @ObservationIgnored private var started = false

    init(launchArguments: [String]) {
        let preferences = Preferences()
        if !launchArguments.contains("-demo") { KeychainVault().seedBundledServer(preferences: preferences) }
        if launchArguments.contains("-demo") {
            preferences.usesDemoData = true
            connection = .demo
            service = DemoFlightService()
        } else if let config = KeychainVault().serverConfig {
            preferences.usesDemoData = false
            connection = .configured(config)
            service = LiveFlightService(config: config)
        } else {
            preferences.usesDemoData = false
            connection = .unconfigured
            service = DemoFlightService()
        }
        if let index = launchArguments.firstIndex(of: "-open"), launchArguments.indices.contains(index + 1) {
            path = [FlightID(launchArguments[index + 1])]
        }
        if connection != .demo, let cached = SnapshotStore.shared?.latest() {
            flights = cached.flights
            fetchedAt = cached.fetchedAt
        }
    }

    var isDemo: Bool { connection == .demo }
    var isConfigured: Bool { connection != .unconfigured }

    var sections: (active: [TrackedFlight], upcoming: [TrackedFlight], past: [TrackedFlight]) {
        UpNext.sections(flights, at: now)
    }

    func flight(_ id: FlightID) -> TrackedFlight? {
        flights.first { $0.id == id }
    }

    func open(_ id: FlightID) {
        path = [id]
    }

    func start() async {
        guard !started else { return }
        started = true
        observePushToStartTokens()
        await refresh()
        if !isDemo { await requestNotifications() }
        tick()
    }

    func refresh() async {
        guard isConfigured, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do throws(SkylineAPIError) {
            let fetched = try await service.flights()
            flights = fetched
            fetchedAt = .now
            issue = nil
            now = .now
            try? SnapshotStore.shared?.save(FlightSnapshot(fetchedAt: .now, flights: fetched), as: .app)
            WidgetCenter.shared.reloadAllTimelines()
            await syncLiveActivities()
        } catch {
            issue = error
        }
    }

    func search(ident: String, date: FlightDate) async throws(SkylineAPIError) -> [FlightStatus] {
        guard isConfigured else { throw .notConfigured }
        return try await service.search(ident: ident, date: date)
    }

    func add(_ status: FlightStatus, date: FlightDate, seat: String?, confirmationCode: String?) async throws(SkylineAPIError) {
        guard isConfigured else { throw .notConfigured }
        let request = AddFlightRequest(
            ident: status.ident,
            date: date,
            source: .app,
            faFlightID: status.faFlightID,
            confirmationCode: confirmationCode?.nilIfBlank,
            seat: seat?.nilIfBlank
        )
        let flight = try await service.add(request)
        flights.removeAll { $0.id == flight.id }
        flights.append(flight)
        await refresh()
    }

    func delete(_ id: FlightID) async {
        do throws(SkylineAPIError) {
            try await service.delete(id)
            flights.removeAll { $0.id == id }
            let ending = Activity<FlightActivityAttributes>.activities.filter { $0.attributes.flightID == id.rawValue }.map(\.id)
            await Self.apply(Dictionary(uniqueKeysWithValues: ending.map { ($0, ActivityPlan.end) }))
            try? SnapshotStore.shared?.save(FlightSnapshot(fetchedAt: fetchedAt ?? .now, flights: flights), as: .app)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            issue = error
        }
    }

    func saveServer(urlString: String, token: String) async -> SkylineAPIError? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed.hasPrefix("http") ? trimmed : "https://\(trimmed)"), url.host() != nil else {
            return .invalidRequest("Enter the Worker URL, like skyline.example.workers.dev.")
        }
        let config = ServerConfig(baseURL: url, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        let candidate = LiveFlightService(config: config)
        do throws(SkylineAPIError) {
            _ = try await candidate.flights()
        } catch {
            return error
        }
        guard vault.saveServerConfig(config) else { return .transport("Skyline couldn't save the token to the Keychain.") }
        service = candidate
        connection = .configured(config)
        Preferences().usesDemoData = false
        Preferences().disconnectedFromServer = false
        deviceRegistered = false
        await refresh()
        await registerDevice()
        return nil
    }

    func disconnect() {
        _ = vault.saveServerConfig(nil)
        Preferences().disconnectedFromServer = true
        SnapshotStore.shared?.clear()
        service = DemoFlightService()
        connection = .unconfigured
        flights = []
        fetchedAt = nil
        deviceRegistered = false
        WidgetCenter.shared.reloadAllTimelines()
    }

    func didRegisterForRemoteNotifications(token: Data) async {
        apnsToken = token.hexString
        await registerDevice()
    }

    private func tick() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.now = .now
                if let fetchedAt = self.fetchedAt, Date.now.timeIntervalSince(fetchedAt) > self.foregroundRefreshInterval {
                    await self.refresh()
                }
            }
        }
    }

    private var foregroundRefreshInterval: TimeInterval {
        flights.contains { $0.phase(at: .now).map { $0.isInProgress } ?? false } ? 60 : 5 * 60
    }

    private func requestNotifications() async {
        let center = UNUserNotificationCenter.current()
        let allowed = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notificationsAllowed = allowed
        if allowed, !isDemo {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private func registerDevice() async {
        guard case .configured = connection, let apnsToken else { return }
        let registration = DeviceRegistration(
            deviceID: vault.deviceID(),
            apnsToken: apnsToken,
            liveActivityStartToken: pushToStartToken,
            environment: Self.pushEnvironment
        )
        do throws(SkylineAPIError) {
            try await service.registerDevice(registration)
            deviceRegistered = true
        } catch {
            deviceRegistered = false
        }
    }

    private func observePushToStartTokens() {
        Task { [weak self] in
            for await token in Activity<FlightActivityAttributes>.pushToStartTokenUpdates {
                guard let self else { return }
                self.pushToStartToken = token.hexString
                await self.registerDevice()
            }
        }
    }

    private func syncLiveActivities() async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let current = Date.now
        let byID = Dictionary(flights.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
        var plans: [String: ActivityPlan] = [:]
        for activity in Activity<FlightActivityAttributes>.activities {
            guard let flight = byID[activity.attributes.flightID], let status = flight.status else {
                plans[activity.id] = .end
                continue
            }
            let content = FlightActivityContent(status: status, at: current)
            plans[activity.id] = content.phase.isFinished ? .finish(content, current.addingTimeInterval(30 * 60)) : .update(content, current.addingTimeInterval(60 * 60))
            observe(activity, flight: flight.id)
        }
        await Self.apply(plans)
        let running = Set(Activity<FlightActivityAttributes>.activities.map(\.attributes.flightID))
        for flight in flights where !running.contains(flight.id.rawValue) {
            guard let status = flight.status, Self.wantsLiveActivity(status, at: current) else { continue }
            let content = FlightActivityContent(status: status, at: current)
            do {
                let activity = try Activity.request(
                    attributes: FlightActivityAttributes(flight: flight, status: status),
                    content: ActivityContent(state: content, staleDate: current.addingTimeInterval(60 * 60)),
                    pushType: isDemo ? nil : .token
                )
                observe(activity, flight: flight.id)
            } catch {
                continue
            }
        }
    }

    private func observe(_ activity: Activity<FlightActivityAttributes>, flight: FlightID) {
        guard !isDemo, observedActivities.insert(activity.id).inserted else { return }
        Task { [weak self] in
            for await token in activity.pushTokenUpdates {
                guard let self else { return }
                let deviceID = self.vault.deviceID()
                try? await self.service.registerLiveActivity(flight: flight, deviceID: deviceID, pushToken: token.hexString)
            }
        }
    }

    private enum ActivityPlan: Sendable {
        case end
        case finish(FlightActivityContent, Date)
        case update(FlightActivityContent, Date)
    }

    @concurrent
    private static func apply(_ plans: [String: ActivityPlan]) async {
        for activity in Activity<FlightActivityAttributes>.activities {
            switch plans[activity.id] {
            case .end:
                await activity.end(nil, dismissalPolicy: .immediate)
            case .finish(let content, let dismissal):
                await activity.end(ActivityContent(state: content, staleDate: nil), dismissalPolicy: .after(dismissal))
            case .update(let content, let stale):
                await activity.update(ActivityContent(state: content, staleDate: stale))
            case nil:
                continue
            }
        }
    }

    static func wantsLiveActivity(_ status: FlightStatus, at now: Date) -> Bool {
        let phase = status.phase(at: now)
        if phase.isInProgress { return true }
        return phase == .scheduled && status.departure.timeIntervalSince(now) <= PollSchedule.activeWindow
    }

    private static var pushEnvironment: PushEnvironment {
        #if DEBUG
        .sandbox
        #else
        .production
        #endif
    }
}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

extension String {
    var nilIfBlank: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
