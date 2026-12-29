import MapKit
import SkylineCore
import SwiftUI

struct RouteMapView: View {
    let status: FlightStatus
    let inbound: InboundAssessment?
    let now: Date
    let viewport: CGSize

    @State private var position: MapCameraPosition = .automatic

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
        let path = Geo.greatCircle(origin, destination)
        let phase = status.phase(at: now)
        let showsAircraft = phase == .enRoute || phase == .diverted || phase == .taxiing || phase == .landed
        let fix = AircraftFix(status: status, at: now)
        let flown = Geo.greatCircle(origin, fix.coordinate, segments: 32).map(\.clCoordinate)
        let inboundRoute = inbound.map { InboundRoute(assessment: $0) }
        let report = InboundReport(inbound, at: now)
        let frame = RouteMapFrame(
            path: path + (inboundRoute?.path ?? []),
            viewport: viewport,
            inboundIdent: report?.assessment.inbound.ident
        )
        return Map(position: $position) {
            if let inboundRoute { inboundRoute }
            MapPolyline(coordinates: path.map(\.clCoordinate), contourStyle: .geodesic)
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
            if let report {
                Annotation("", coordinate: report.position.coordinate.clCoordinate) {
                    report.marker
                }
                .annotationTitles(.hidden)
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
        .routeMap(position: $position, frame: frame, report: report)
    }
}

struct RouteMapFrame: Equatable {
    let path: [GeoPoint]
    let viewport: CGSize
    var selection: FlightID? = nil
    var inboundIdent: String? = nil

    func camera(including report: InboundReport?) -> MapCameraPosition {
        var points = path.map { MKMapPoint($0.clCoordinate) }
        if let report { points.append(MKMapPoint(report.position.coordinate.clCoordinate)) }
        let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        let padX = max(rect.size.width * 0.25, 40_000)
        let padY = max(rect.size.height * 0.65, 40_000)
        return rect.insetBy(dx: -padX, dy: -padY).camera(fitting: viewport)
    }
}

extension View {
    func routeMap(position: Binding<MapCameraPosition>, frame: RouteMapFrame, report: InboundReport?) -> some View {
        mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .onChange(of: frame, initial: true) { old, new in
                guard !new.path.isEmpty else { return }
                let target = new.camera(including: report)
                if old.selection != new.selection || old.inboundIdent != new.inboundIdent {
                    withAnimation(.easeInOut(duration: 0.6)) { position.wrappedValue = target }
                } else {
                    position.wrappedValue = target
                }
            }
    }
}

struct InboundRoute: MapContent {
    let assessment: InboundAssessment

    var path: [GeoPoint] {
        guard let origin = assessment.inbound.origin.coordinate, let destination = assessment.inbound.destination.coordinate else { return [] }
        return Geo.greatCircle(origin, destination, segments: 24)
    }

    var body: some MapContent {
        let path = path.map(\.clCoordinate)
        if let origin = path.first {
            MapPolyline(coordinates: path, contourStyle: .geodesic)
                .stroke(CockpitTheme.amber.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            Annotation(assessment.inbound.origin.code, coordinate: origin) {
                Circle().fill(CockpitTheme.amber).frame(width: 8, height: 8)
            }
        }
    }
}

extension MKMapRect {
    func camera(fitting viewport: CGSize) -> MapCameraPosition {
        let fittingWidth = size.height * viewport.width / viewport.height
        let extraWidth = max(0, fittingWidth - size.width)
        return .rect(insetBy(dx: -extraWidth / 2, dy: 0))
    }
}

extension GeoPoint {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
