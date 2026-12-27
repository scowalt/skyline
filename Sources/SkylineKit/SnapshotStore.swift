import Foundation
import SkylineCore

public struct FlightSnapshot: Codable, Hashable, Sendable {
    public var fetchedAt: Date
    public var flights: [TrackedFlight]

    public init(fetchedAt: Date, flights: [TrackedFlight]) {
        self.fetchedAt = fetchedAt
        self.flights = flights
    }
}

public struct SnapshotStore: Sendable {
    public enum Writer: String, Sendable, CaseIterable {
        case app
        case widget
    }

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static var shared: SnapshotStore? {
        AppGroup.containerURL.map { SnapshotStore(directory: $0.appending(path: "Snapshots", directoryHint: .isDirectory)) }
    }

    public func latest() -> FlightSnapshot? {
        Writer.allCases.compactMap(stored(by:)).max { $0.fetchedAt < $1.fetchedAt }
    }

    public func save(_ snapshot: FlightSnapshot, as writer: Writer) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try SkylineAPI.encoder.encode(snapshot).write(to: url(for: writer), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func clear() {
        for writer in Writer.allCases {
            try? FileManager.default.removeItem(at: url(for: writer))
        }
        try? FileManager.default.removeItem(at: outboxURL)
    }

    public func outbox() -> Outbox {
        let data: Data
        do {
            data = try Data(contentsOf: outboxURL)
        } catch CocoaError.fileReadNoSuchFile {
            return Outbox()
        } catch {
            NativeFailure.outboxRead.report(unlessExpected: error)
            return Outbox()
        }
        do {
            return try SkylineAPI.decoder.decode(Outbox.self, from: data)
        } catch {
            NativeFailure.outboxDecode.report()
            return Outbox()
        }
    }

    public func save(_ outbox: Outbox) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try SkylineAPI.encoder.encode(outbox).write(to: outboxURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The latest snapshot with the changes still waiting to reach the Worker applied.
    public func latestWithPendingChanges() -> FlightSnapshot? {
        guard var snapshot = latest() else { return nil }
        snapshot.flights = outbox().applied(to: snapshot.flights)
        return snapshot
    }

    private var outboxURL: URL { directory.appending(path: "outbox.json") }

    private func stored(by writer: Writer) -> FlightSnapshot? {
        guard let data = try? Data(contentsOf: url(for: writer)) else { return nil }
        do {
            return try SkylineAPI.decoder.decode(FlightSnapshot.self, from: data)
        } catch {
            NativeFailure.snapshotDecode.report()
            return nil
        }
    }

    private func url(for writer: Writer) -> URL {
        directory.appending(path: "snapshot-\(writer.rawValue).json")
    }
}
