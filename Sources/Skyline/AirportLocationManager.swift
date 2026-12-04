import CoreLocation
import Observation
import SkylineCore

/// Foreground-only location tracker for airport wayfinding.
@MainActor
@Observable
final class AirportLocationManager: NSObject {
    enum Authorization: Equatable {
        case notDetermined
        case authorized
        case denied
    }

    private(set) var authorization: Authorization = .notDetermined
    private(set) var currentLocation: GeoPoint?
    private(set) var floorLevel: Int?
    private(set) var isSimulated = false

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var active = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 10
        syncAuthorization(manager.authorizationStatus)
    }

    /// Simulates standing near Terminal 3 security at SFO for `-demo` mode.
    func enableDemoLocation(_ point: GeoPoint = GeoPoint(latitude: 37.6164, longitude: -122.3878), floor: Int = 2) {
        isSimulated = true
        authorization = .authorized
        currentLocation = point
        floorLevel = floor
    }

    func requestPermissionIfNeeded() {
        guard !isSimulated else { return }
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else if authorization == .authorized {
            startUpdating()
        }
    }

    func startUpdating() {
        guard !isSimulated, authorization == .authorized, !active else { return }
        active = true
        manager.startUpdatingLocation()
    }

    func stopUpdating() {
        guard active else { return }
        active = false
        manager.stopUpdatingLocation()
    }

    private func syncAuthorization(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            authorization = .authorized
        case .denied, .restricted:
            authorization = .denied
        case .notDetermined:
            authorization = .notDetermined
        @unknown default:
            authorization = .notDetermined
        }
    }
}

extension AirportLocationManager: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard !self.isSimulated else { return }
            self.syncAuthorization(status)
            if self.authorization == .authorized {
                self.startUpdating()
            } else {
                self.stopUpdating()
                self.currentLocation = nil
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        let point = GeoPoint(latitude: latest.coordinate.latitude, longitude: latest.coordinate.longitude)
        let floor = latest.floor?.level
        Task { @MainActor in
            guard !self.isSimulated else { return }
            self.currentLocation = point
            self.floorLevel = floor
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient CLError.locationUnknown; CoreLocation continues retrying.
    }
}
