import Foundation

public enum Geo {
    public static let earthRadiusMiles = 3958.8

    public static func distanceMiles(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        earthRadiusMiles * centralAngle(a, b)
    }

    public static func distanceMeters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        distanceMiles(a, b) * 1609.344
    }

    public static func interpolate(_ a: GeoPoint, _ b: GeoPoint, fraction: Double) -> GeoPoint {
        let angle = centralAngle(a, b)
        guard angle > 1e-9 else { return a }
        let t = min(max(fraction, 0), 1)
        let φ1 = radians(a.latitude), λ1 = radians(a.longitude)
        let φ2 = radians(b.latitude), λ2 = radians(b.longitude)
        let wa = sin((1 - t) * angle) / sin(angle)
        let wb = sin(t * angle) / sin(angle)
        let x = wa * cos(φ1) * cos(λ1) + wb * cos(φ2) * cos(λ2)
        let y = wa * cos(φ1) * sin(λ1) + wb * cos(φ2) * sin(λ2)
        let z = wa * sin(φ1) + wb * sin(φ2)
        return GeoPoint(latitude: degrees(atan2(z, (x * x + y * y).squareRoot())), longitude: degrees(atan2(y, x)))
    }

    public static func greatCircle(_ a: GeoPoint, _ b: GeoPoint, segments: Int = 64) -> [GeoPoint] {
        let count = max(segments, 1)
        return (0...count).map { interpolate(a, b, fraction: Double($0) / Double(count)) }
    }

    public static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let φ1 = radians(a.latitude), φ2 = radians(b.latitude)
        let Δλ = radians(b.longitude - a.longitude)
        let y = sin(Δλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(Δλ)
        return (degrees(atan2(y, x)) + 360).truncatingRemainder(dividingBy: 360)
    }

    private static func centralAngle(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let φ1 = radians(a.latitude), φ2 = radians(b.latitude)
        let Δφ = φ2 - φ1
        let Δλ = radians(b.longitude - a.longitude)
        let h = sin(Δφ / 2) * sin(Δφ / 2) + cos(φ1) * cos(φ2) * sin(Δλ / 2) * sin(Δλ / 2)
        return 2 * atan2(h.squareRoot(), (1 - h).squareRoot())
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
}

extension AircraftPosition {
    public func heading(toward destination: GeoPoint?) -> Double {
        heading.map(Double.init) ?? destination.map { Geo.bearing(coordinate, $0) } ?? 0
    }

    public func reportAge(at now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(timestamp) / 60)
        guard minutes > 0 else { return "just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        return "\(DurationText.compact(minutes: minutes)) ago"
    }
}

public struct AircraftFix: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case reported(Date)
        case estimated
    }

    public let coordinate: GeoPoint
    public let heading: Double
    public let source: Source

    public init(status: FlightStatus, at now: Date) {
        let origin = status.origin.coordinate
        let destination = status.destination.coordinate
        if let position = status.position {
            coordinate = position.coordinate
            heading = position.heading(toward: destination)
            source = .reported(position.timestamp)
            return
        }
        guard let origin, let destination else {
            coordinate = origin ?? destination ?? GeoPoint(latitude: 0, longitude: 0)
            heading = 0
            source = .estimated
            return
        }
        let progress = status.progress(at: now)
        let here = Geo.interpolate(origin, destination, fraction: progress)
        let ahead = Geo.interpolate(origin, destination, fraction: min(progress + 0.01, 1))
        coordinate = here
        heading = progress >= 1 ? Geo.bearing(Geo.interpolate(origin, destination, fraction: 0.99), destination) : Geo.bearing(here, ahead)
        source = .estimated
    }
}
