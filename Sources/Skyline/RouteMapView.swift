import MapKit
import SkylineCore
import SwiftUI

struct RouteMapView: View {
    let status: FlightStatus
    var inbound: FlightStatus? = nil
    let now: Date

    var body: some View {
        if let origin = status.origin.coordinate, let destination = status.destination.coordinate {
            map(origin: origin, destination: destination)
        } else {
            ZStack {
                CockpitTheme.canvas
                ContentUnavailableView("No Route", systemImage: "map", description: Text("Skyline doesn't have coordinates for these airports."))
            }
        }
    }

    private func map(origin: GeoPoint, destination: GeoPoint) -> some View {
        let path = Geo.greatCircle(origin, destination).map(\.clCoordinate)
        let phase = status.phase(at: now)
        let showsAircraft = phase == .enRoute || phase == .diverted || phase == .taxiing || phase == .landed
        let fix = AircraftFix(status: status, at: now)
        let flown = Geo.greatCircle(origin, fix.coordinate, segments: 32).map(\.clCoordinate)
        let inboundPath: [CLLocationCoordinate2D] = {
            guard phase.isPreDeparture,
                  let inOrigin = inbound?.origin.coordinate,
                  let inDest = inbound?.destination.coordinate
            else { return [] }
            return Geo.greatCircle(inOrigin, inDest, segments: 24).map(\.clCoordinate)
        }()
        let allCoordinates = path + inboundPath
        return Map(initialPosition: .rect(Self.rect(for: allCoordinates))) {
            if !inboundPath.isEmpty {
                MapPolyline(coordinates: inboundPath, contourStyle: .geodesic)
                    .stroke(CockpitTheme.amber.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                if let inOrigin = inbound?.origin.coordinate, let code = inbound?.origin.code {
                    Annotation(code, coordinate: inOrigin.clCoordinate) {
                        Circle().fill(CockpitTheme.amber).frame(width: 8, height: 8)
                    }
                }
            }
            MapPolyline(coordinates: path, contourStyle: .geodesic)
                .stroke(CockpitTheme.accent.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            if showsAircraft {
                MapPolyline(coordinates: flown, contourStyle: .geodesic)
                    .stroke(CockpitTheme.accent, lineWidth: 3)
            }
            Annotation(status.origin.code, coordinate: origin.clCoordinate) {
                Circle()
                    .fill(CockpitTheme.canvas)
                    .stroke(CockpitTheme.accent, lineWidth: 3)
                    .frame(width: 10, height: 10)
            }
            Annotation(status.destination.code, coordinate: destination.clCoordinate) {
                Circle()
                    .fill(CockpitTheme.canvas)
                    .stroke(CockpitTheme.muted, lineWidth: 2.5)
                    .frame(width: 10, height: 10)
            }
            if showsAircraft {
                Annotation(status.ident, coordinate: fix.coordinate.clCoordinate, anchor: .center) {
                    Image(systemName: "airplane")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(CockpitTheme.canvas)
                        .padding(6)
                        .background(CockpitTheme.accent, in: Circle())
                        .overlay(Circle().stroke(CockpitTheme.accent.opacity(0.35), lineWidth: 4))
                        .rotationEffect(.degrees(fix.heading - 90))
                        .accessibilityLabel(fix.source == .estimated ? "Estimated aircraft position" : "Reported aircraft position")
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
    }

    static func rect(for coordinates: [CLLocationCoordinate2D]) -> MKMapRect {
        let points = coordinates.map(MKMapPoint.init)
        let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        let padX = max(rect.size.width * 0.25, 40_000)
        let padY = max(rect.size.height * 0.65, 40_000)
        return rect.insetBy(dx: -padX, dy: -padY)
    }
}

extension GeoPoint {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
