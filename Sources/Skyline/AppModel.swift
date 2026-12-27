import ActivityKit
import Foundation
import Network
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
    private(set) var serverFlights: [TrackedFlight] = []
    private(set) var outbox = Outbox()
    private(set) var fetchedAt: Date?
    private(set) var isRefreshing = false
    private(set) var isOnline = true
    private(set) var issue: SkylineAPIError?
    private(set) var notificationsAllowed: Bool?
    private(set) var deviceRegistered = false
    var now = Date.now
    var path: [FlightID] = []
    /// A flight whose detail view should open its move sheet, set by a cancellation push's action.
    var movingRequest: FlightID?
    let location = AirportLocationManager()

    @ObservationIgnored private var service: any FlightService
    @ObservationIgnored private let vault = KeychainVault()
    @ObservationIgnored private var apnsToken: String?
    @ObservationIgnored private var pushToStartToken: String?
    @ObservationIgnored private var observedActivities: Set<String> = []
    @ObservationIgnored private var started = false
    @ObservationIgnored private var initialRefreshCompleted = false
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private let pathMonitor = NWPathMonitor()

    init(launchArguments: [String]) {
        let preferences = Preferences()
        if !launchArguments.contains("-demo") { KeychainVault().seedBundledServer(preferences: preferences) }
        if launchArguments.contains("-demo") {
            preferences.usesDemoData = true
            connection = .demo
            service = DemoFlightService(offline: launchArguments.contains("-offline"))
            location.enableDemoLocation()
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
            if launchArguments.contains("-move") { movingRequest = path.first }
        }
        if connection == .demo, launchArguments.contains("-offline") {
            serverFlights = SampleFlights.all(now: .now)
            fetchedAt = .now.addingTimeInterval(-25 * 60)
        }
        if connection != .demo {
            guard let store = SnapshotStore.shared else {
                NativeFailure.outboxRead.report()
                return
            }
            outbox = store.outbox()
            if let cached = store.latest() {
                serverFlights = cached.flights
                fetchedAt = cached.fetchedAt
            }
        }
    }

    /// What the user sees: the Worker's last list plus changes made on the phone that haven't synced.
    var flights: [TrackedFlight] { outbox.applied(to: serverFlights) }

    func isPending(_ id: FlightID) -> Bool { outbox.isPending(id) }

    var isDemo: Bool { connection == .demo }
    var isConfigured: Bool { connection != .unconfigured }

    var sections: (active: [TrackedFlight], upcoming: [TrackedFlight], past: [TrackedFlight]) {
        UpNext.sections(flights, at: now)
    }

    func flight(_ id: FlightID) -> TrackedFlight? {
        flights.first { $0.id == id }
    }

    func open(_ id: FlightID, moving: Bool = false) {
        path = [id]
        if moving { movingRequest = id }
    }

    func start() async {
        guard !started else { return }
        started = true
        observePushToStartTokens()
        observeNetwork()
        await refresh()
        initialRefreshCompleted = true
        if !isDemo { await requestNotifications() }
        tick()
    }

    func refreshOnForeground() async {
        guard initialRefreshCompleted, isConfigured else { return }
        now = .now
        await refresh()
    }

    /// Asks the Worker to fetch fresh airline status for a tracked flight, then reloads the list
    /// so the home view, widgets, and Live Activities stay in sync.
    func refresh(flight id: FlightID) async {
        guard isConfigured else { return }
        if !isDemo,
           !isPending(id),
           !Outbox.isLocal(id),
           let flight = flight(id),
           !flight.archived,
           flight.status?.scheduleOnly != true
        {
            if let updated = try? await service.refreshFlight(id),
               let index = serverFlights.firstIndex(where: { $0.id == id })
            {
                serverFlights[index] = updated
            }
        }
        await refresh()
    }

    /// Sends queued changes, then reloads the list. Calls made while one runs start another pass.
    func refresh() async {
        guard isConfigured else { return }
        guard !isRefreshing else {
            refreshAgain = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            refreshAgain = false
            await refreshOnce()
        } while refreshAgain
    }

    private func refreshOnce() async {
        let rejection = await sendPendingChanges()
        do throws(SkylineAPIError) {
            if let stalled = rejection.stalled { throw stalled }
            let fetched = try await service.flights()
            serverFlights = fetched
            fetchedAt = .now
            issue = rejection.lastRejection
            isOnline = true
            now = .now
            try? SnapshotStore.shared?.save(FlightSnapshot(fetchedAt: .now, flights: fetched), as: .app)
            WidgetCenter.shared.reloadAllTimelines()
            await syncLiveActivities()
        } catch {
            issue = error
            if error == .offline { isOnline = false }
        }
    }

    private func sendPendingChanges() async -> Outbox.Drain {
        guard !outbox.isEmpty else { return Outbox.Drain() }
        let service = service
        let drain = await Outbox.drain(outbox.changes) { change throws(SkylineAPIError) in
            switch change {
            case .add(let request, _): _ = try await service.add(request)
            case .delete(let id): try await service.delete(id)
            }
        }
        for change in drain.settled { outbox.remove(change) }
        if !drain.settled.isEmpty { saveOutbox() }
        return drain
    }

    private func saveOutbox() {
        guard !isDemo else { return }
        defer { WidgetCenter.shared.reloadAllTimelines() }
        guard let store = SnapshotStore.shared else {
            NativeFailure.outboxWrite.report()
            return
        }
        do {
            try store.save(outbox)
        } catch {
            NativeFailure.outboxWrite.report(unlessExpected: error)
        }
    }

    func search(ident: String, date: FlightDate) async throws(SkylineAPIError) -> [FlightStatus] {
        guard isConfigured else { throw .notConfigured }
        return try await service.search(ident: ident, date: date)
    }

    /// Shows the flight at once and sends it when the network allows. `status` is the airline's
    /// answer from a search, or nil when the flight was entered offline.
    func add(ident: String, date: FlightDate, status: FlightStatus?, seat: String?, confirmationCode: String?) {
        guard isConfigured else { return }
        let request = AddFlightRequest(
            ident: ident,
            date: date,
            source: .app,
            faFlightID: status?.faFlightID,
            confirmationCode: confirmationCode?.nilIfBlank,
            seat: seat?.nilIfBlank
        )
        outbox.add(request, status: status, at: .now)
        saveOutbox()
        Task { await refresh() }
    }

    /// Points a tracked flight at the one the user was rebooked onto. Needs the network: unlike adds
    /// and deletes, a move isn't queued, because the airline has to confirm the new flight first.
    /// Any Live Activity for the old flight ends here; the next sync starts one for the new flight.
    func move(_ id: FlightID, to status: FlightStatus) async throws(SkylineAPIError) {
        guard isConfigured else { throw .notConfigured }
        let date = FlightDate(date: status.departure, in: status.origin.timeZone ?? .current)
        let moved = try await service.move(id, to: MoveFlightRequest(ident: status.ident, date: date, faFlightID: status.faFlightID))
        if let index = serverFlights.firstIndex(where: { $0.id == id }) { serverFlights[index] = moved }
        let ending = Activity<FlightActivityAttributes>.activities.filter { $0.attributes.flightID == id.rawValue }.map(\.id)
        await Self.apply(Dictionary(uniqueKeysWithValues: ending.map { ($0, ActivityPlan.end) }))
        await refresh()
    }

    func delete(_ id: FlightID) async {
        outbox.delete(id)
        saveOutbox()
        let ending = Activity<FlightActivityAttributes>.activities.filter { $0.attributes.flightID == id.rawValue }.map(\.id)
        await Self.apply(Dictionary(uniqueKeysWithValues: ending.map { ($0, ActivityPlan.end) }))
        await refresh()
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
        serverFlights = []
        outbox = Outbox()
        fetchedAt = nil
        deviceRegistered = false
        WidgetCenter.shared.reloadAllTimelines()
    }

    func didRegisterForRemoteNotifications(token: Data) async {
        apnsToken = token.hexString
        await registerDevice()
    }

    /// Retries as soon as the phone gets a connection back, instead of waiting for the next tick.
    private func observeNetwork() {
        let paths = AsyncStream<Bool> { continuation in
            pathMonitor.pathUpdateHandler = { continuation.yield($0.status == .satisfied) }
            pathMonitor.start(queue: DispatchQueue(label: "Skyline.network"))
        }
        Task { [weak self] in
            for await satisfied in paths {
                guard let self else { return }
                let regained = satisfied && !self.isOnline
                self.isOnline = satisfied
                if regained || (satisfied && !self.outbox.isEmpty) { await self.refresh() }
            }
        }
    }

    private func tick() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self else { return }
                self.now = .now
                if !self.outbox.isEmpty || self.fetchedAt.map({ Date.now.timeIntervalSince($0) > self.foregroundRefreshInterval }) ?? false {
                    await self.refresh()
                }
            }
        }
    }

    private var foregroundRefreshInterval: TimeInterval {
        flights.contains { flight in
            guard let status = flight.status else { return false }
            return Self.wantsLiveActivity(status, at: .now)
        } ? 60 : 5 * 60
    }

    private func requestNotifications() async {
        let center = UNUserNotificationCenter.current()
        let allowed: Bool
        do {
            allowed = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            NativeFailure.pushRegistration.report(unlessExpected: error)
            allowed = false
        }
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
            let content = FlightActivityContent(status: status, inbound: flight.inbound, seat: flight.seat, at: current)
            plans[activity.id] = content.phase.isFinished ? .finish(content, current.addingTimeInterval(30 * 60)) : .update(content, current.addingTimeInterval(60 * 60))
            observe(activity, flight: flight.id)
        }
        await Self.apply(plans)
        let running = Set(Activity<FlightActivityAttributes>.activities.map(\.attributes.flightID))
        for flight in flights where !running.contains(flight.id.rawValue) && !Outbox.isLocal(flight.id) {
            guard let status = flight.status, Self.wantsLiveActivity(status, at: current) else { continue }
            let content = FlightActivityContent(status: status, inbound: flight.inbound, seat: flight.seat, at: current)
            do {
                let activity = try Activity.request(
                    attributes: FlightActivityAttributes(flight: flight, status: status),
                    content: ActivityContent(state: content, staleDate: current.addingTimeInterval(60 * 60)),
                    pushType: isDemo ? nil : .token
                )
                observe(activity, flight: flight.id)
            } catch {
                if !isDemo { NativeFailure.activityStart.report(unlessExpected: error) }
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
        return phase == .scheduled && status.departure.timeIntervalSince(now) <= FlightActivityContent.startWindow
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
