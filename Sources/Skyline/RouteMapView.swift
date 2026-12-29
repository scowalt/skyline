import MapKit
import SkylineCore
import SwiftUI

struct RouteMapView: View {
    let status: FlightStatus
    var inbound: FlightStatus? = nil
    let now: Date
    var visibleMapFraction: Double = 1.0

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
        return Map(initialPosition: .rect(Self.rect(for: allCoordinates).framedForUpperViewport(visibleFraction: visibleMapFraction))) {
            if !inboundPath.isEmpty {
                MapPolyline(coordinates: inboundPath, contourStyle: .geodesic)
                    .stroke(CockpitTheme.amber.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
                if let inOrigin = inbound?.origin.coordinate, let code = inbound?.origin.code {
                    Annotation(code, coordinate: inOrigin.clCoordinate) {
                        Circle().fill(CockpitTheme.amber).frame(width: 8, height: 8)
                    }
                }
            }
            if showsAircraft {
                MapPolyline(coordinates: flown, contourStyle: .geodesic)
                    .stroke(CockpitTheme.accent, lineWidth: 3)
                let remaining = Geo.greatCircle(fix.coordinate, destination, segments: 32).map(\.clCoordinate)
                MapPolyline(coordinates: remaining, contourStyle: .geodesic)
                    .stroke(CockpitTheme.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            } else {
                MapPolyline(coordinates: path, contourStyle: .geodesic)
                    .stroke(CockpitTheme.accent, lineWidth: 3)
            }
            Annotation(status.origin.code, coordinate: origin.clCoordinate) {
                AirportMarker(code: status.origin.code)
            }
            .annotationTitles(.hidden)
            Annotation(status.destination.code, coordinate: destination.clCoordinate) {
                AirportMarker(code: status.destination.code)
            }
            .annotationTitles(.hidden)
            if showsAircraft {
                Annotation(status.ident, coordinate: fix.coordinate.clCoordinate, anchor: .center) {
                    PlaneMarker(heading: fix.heading)
                        .accessibilityLabel(fix.source == .estimated ? "Estimated aircraft position" : "Reported aircraft position")
                }
                .annotationTitles(.hidden)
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

extension MKMapRect {
    /// Expands and shifts a bounding rect southward so its content centers in the top `visibleFraction`
    /// of a full-screen map whose lower region sits behind a drawer.
    func framedForUpperViewport(visibleFraction: Double, viewportAspect: Double = 1.5) -> MKMapRect {
        guard !isNull, !isEmpty, visibleFraction.isFinite, viewportAspect.isFinite, viewportAspect > 0 else {
            return self
        }
        let fraction = min(max(visibleFraction, 0.18), 1.0)
        guard fraction < 0.99 else { return self }
        let world = MKMapRect.world
        let targetHeight = min(max(size.height / fraction, size.width * viewportAspect), world.size.height)
        let targetWidth = min(max(size.width, targetHeight / viewportAspect), world.size.width)
        let originX = midX - targetWidth / 2
        let rawOriginY = midY - targetHeight * (fraction / 2)
        let originY = min(max(rawOriginY, world.minY), world.maxY - targetHeight)
        return MKMapRect(
            origin: MKMapPoint(x: originX, y: originY),
            size: MKMapSize(width: targetWidth, height: targetHeight)
        )
    }
}

extension GeoPoint {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
