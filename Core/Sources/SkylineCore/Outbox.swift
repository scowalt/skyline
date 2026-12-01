import Foundation

/// A change made on the phone that the Worker hasn't confirmed yet.
public enum PendingChange: Codable, Hashable, Sendable {
    /// `placeholder` is what the app shows until the Worker answers. Its `id` is local.
    case add(AddFlightRequest, placeholder: TrackedFlight)
    case delete(FlightID)
}

/// Changes waiting for the network, oldest first. Every change is safe to send twice:
/// `POST /v1/flights` returns the stored flight for a known `(ident, date)`, and a
/// repeated `DELETE` gets `404`.
public struct Outbox: Codable, Hashable, Sendable {
    public private(set) var changes: [PendingChange]

    public init(changes: [PendingChange] = []) {
        self.changes = changes
    }

    public var isEmpty: Bool { changes.isEmpty }

    public static let localIDPrefix = "local_"

    public static func isLocal(_ id: FlightID) -> Bool {
        id.rawValue.hasPrefix(localIDPrefix)
    }

    /// Queues a flight to add. Queued adds always pass `force`, so the Worker stores the
    /// flight even when the airline doesn't answer and keeps polling for it.
    @discardableResult
    public mutating func add(_ request: AddFlightRequest, status: FlightStatus?, at now: Date, id: String = UUID().uuidString) -> TrackedFlight {
        var request = request
        request.force = true
        let placeholder = TrackedFlight(
            id: FlightID(Self.localIDPrefix + id),
            ident: request.ident,
            flightDate: request.date,
            source: request.source,
            confirmationCode: request.confirmationCode,
            seat: request.seat,
            notes: request.notes,
            status: status,
            createdAt: now,
            updatedAt: now
        )
        changes.append(.add(request, placeholder: placeholder))
        return placeholder
    }

    /// Queues a deletion. Deleting a flight that only exists on the phone drops its add instead.
    public mutating func delete(_ id: FlightID) {
        if Self.isLocal(id) {
            changes.removeAll { if case .add(_, let placeholder) = $0 { placeholder.id == id } else { false } }
        } else if !changes.contains(.delete(id)) {
            changes.append(.delete(id))
        }
    }

    public mutating func remove(_ change: PendingChange) {
        if let index = changes.firstIndex(of: change) { changes.remove(at: index) }
    }

    /// The flights the user should see: the Worker's last list with every pending change applied.
    public func applied(to flights: [TrackedFlight]) -> [TrackedFlight] {
        var result = flights
        for change in changes {
            switch change {
            case .add(let request, let placeholder):
                let known = result.contains { $0.ident == request.ident && $0.flightDate == request.date }
                if !known { result.append(placeholder) }
            case .delete(let id):
                result.removeAll { $0.id == id }
            }
        }
        return result
    }

    public func isPending(_ id: FlightID) -> Bool {
        changes.contains { if case .add(_, let placeholder) = $0 { placeholder.id == id } else { false } }
    }
}

extension Outbox {
    public struct Drain: Sendable {
        /// Changes the Worker accepted, or already had.
        public var sent: [PendingChange] = []
        /// Changes the Worker refused. Sending them again would fail the same way.
        public var rejected: [PendingChange] = []
        /// Why sending stopped with changes left, when it did.
        public var stalled: SkylineAPIError?
        public var lastRejection: SkylineAPIError?

        public init() {}

        public var settled: [PendingChange] { sent + rejected }
    }

    /// Sends changes oldest first and stops at the first one that may succeed later,
    /// so a later change never reaches the Worker before an earlier one.
    public static func drain(
        _ changes: [PendingChange],
        send: (PendingChange) async throws(SkylineAPIError) -> Void
    ) async -> Drain {
        var drain = Drain()
        for change in changes {
            do throws(SkylineAPIError) {
                try await send(change)
                drain.sent.append(change)
            } catch {
                switch (change, error) {
                case (.delete, .notFound):
                    drain.sent.append(change)
                case (_, .offline), (_, .airlineSlow), (_, .transport), (_, .server), (_, .unauthorized), (_, .notConfigured), (_, .undecodable):
                    drain.stalled = error
                    return drain
                case (_, .notFound), (_, .flightNotFound), (_, .invalidRequest):
                    drain.rejected.append(change)
                    drain.lastRejection = error
                }
            }
        }
        return drain
    }
}
