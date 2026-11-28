import MapKit
import SkylineCore
import SwiftUI

struct RouteMapView: View {
    let status: FlightStatus
    let now: Date

    var body: some View {
        if let origin = status.origin.coordinate, let destination = status.destination.coordinate {
            map(origin: origin, destination: destination)
        } else {
            ContentUnavailableView("No Route", systemImage: "map", description: Text("Skyline doesn't have coordinates for these airports."))
        }
    }

    private func map(origin: GeoPoint, destination: GeoPoint) -> some View {
        let path = Geo.greatCircle(origin, destination).map(\.clCoordinate)
        let phase = status.phase(at: now)
        let showsAircraft = phase == .enRoute || phase == .diverted || phase == .taxiing || phase == .landed
        let fix = AircraftFix(status: status, at: now)
        let flown = Geo.greatCircle(origin, fix.coordinate, segments: 32).map(\.clCoordinate)
        return Map(initialPosition: .rect(Self.rect(for: path))) {
            MapPolyline(coordinates: path, contourStyle: .geodesic)
                .stroke(.secondary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            if showsAircraft {
                MapPolyline(coordinates: flown, contourStyle: .geodesic)
                    .stroke(.blue, lineWidth: 3)
            }
            Annotation(status.origin.code, coordinate: origin.clCoordinate) {
                Circle().fill(.white).stroke(.blue, lineWidth: 3).frame(width: 10, height: 10)
            }
            Annotation(status.destination.code, coordinate: destination.clCoordinate) {
                Circle().fill(.white).stroke(.blue, lineWidth: 3).frame(width: 10, height: 10)
            }
            if showsAircraft {
                Annotation(status.ident, coordinate: fix.coordinate.clCoordinate, anchor: .center) {
                    Image(systemName: "airplane")
                        .font(.title2)
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.blue, in: Circle())
                        .rotationEffect(.degrees(fix.heading - 90))
                        .accessibilityLabel(fix.source == .estimated ? "Estimated aircraft position" : "Reported aircraft position")
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
    }

    private static func rect(for coordinates: [CLLocationCoordinate2D]) -> MKMapRect {
        let points = coordinates.map(MKMapPoint.init)
        let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        let padX = max(rect.size.width * 0.25, 40_000)
        let padY = max(rect.size.height * 0.6, 40_000)
        return rect.insetBy(dx: -padX, dy: -padY)
    }
}

extension GeoPoint {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
