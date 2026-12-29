import MapKit
import SkylineCore
import SwiftUI

/// Every active and upcoming flight on one map. Tapping a flight's marker selects it.
struct FlightsMapView: View {
    let flights: [TrackedFlight]
    @Binding var selection: FlightID?
    let inbound: InboundReport?
    let now: Date
    let viewport: CGSize

    @State private var position: MapCameraPosition = .automatic

    private struct Route: Identifiable {
        let flight: TrackedFlight
        let status: FlightStatus
        let origin: GeoPoint
        let destination: GeoPoint
        let path: [GeoPoint]
        var id: FlightID { flight.id }
    }

    private struct Airport: Identifiable {
        let code: String
        let coordinate: GeoPoint
        var id: String { code }
    }

    private var routes: [Route] {
        flights.compactMap { flight in
            guard let status = flight.status, let origin = status.origin.coordinate, let destination = status.destination.coordinate else { return nil }
            return Route(
                flight: flight, status: status, origin: origin, destination: destination,
                path: Geo.greatCircle(origin, destination, segments: 48)
            )
        }
    }

    private func airports(for routes: [Route]) -> [Airport] {
        var seen: [String: Airport] = [:]
        for route in routes {
            seen[route.status.origin.code] = Airport(code: route.status.origin.code, coordinate: route.origin)
            seen[route.status.destination.code] = Airport(code: route.status.destination.code, coordinate: route.destination)
        }
        return seen.values.sorted { $0.code < $1.code }
    }

    var body: some View {
        let routes = routes
        let selected = routes.first { $0.id == selection }
        let inboundRoute = inbound.map { InboundRoute(assessment: $0.assessment) }
        let frame = RouteMapFrame(
            path: (selected?.path ?? routes.flatMap(\.path)) + (inboundRoute?.path ?? []),
            viewport: viewport,
            selection: selection,
            inboundIdent: inbound?.assessment.inbound.ident
        )
        Map(position: $position) {
            ForEach(routes) { route in
                let isSelected = route.id == selection
                MapPolyline(coordinates: route.path.map(\.clCoordinate), contourStyle: .geodesic)
                    .stroke(
                        isSelected ? CockpitTheme.accent : CockpitTheme.accent.opacity(selection == nil ? 0.55 : 0.2),
                        style: StrokeStyle(lineWidth: isSelected ? 3 : 2, dash: isSelected ? [] : [5, 4])
                    )
            }
            if let inboundRoute { inboundRoute }
            ForEach(airports(for: routes)) { airport in
                let highlighted = selected.map { $0.status.origin.code == airport.code || $0.status.destination.code == airport.code } ?? true
                Annotation(airport.code, coordinate: airport.coordinate.clCoordinate) {
                    Circle()
                        .fill(CockpitTheme.canvas)
                        .stroke(highlighted ? CockpitTheme.accent : CockpitTheme.muted, lineWidth: 2.5)
                        .frame(width: 9, height: 9)
                }
            }
            ForEach(routes) { route in
                let report = route.id == selection ? inbound : nil
                let fix = marker(for: route)
                let coordinate = report?.position.coordinate ?? fix.coordinate
                Annotation(report == nil ? route.flight.displayIdent : "", coordinate: coordinate.clCoordinate, anchor: .center) {
                    Button {
                        withAnimation(.snappy) { selection = selection == route.id ? nil : route.id }
                    } label: {
                        if let report {
                            report.marker
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        } else {
                            planeMarker(heading: fix.heading, isSelected: route.id == selection, dimmed: selection != nil && route.id != selection)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Select \(route.flight.displayIdent)")
                    .accessibilityValue(report?.label ?? "")
                }
            }
        }
        .routeMap(position: $position, frame: frame, report: inbound)
    }

    /// The aircraft's position once it has left the gate, otherwise the route's midpoint.
    private func marker(for route: Route) -> (coordinate: GeoPoint, heading: Double) {
        switch route.status.phase(at: now) {
        case .enRoute, .diverted, .taxiing, .landed:
            let fix = AircraftFix(status: route.status, at: now)
            return (fix.coordinate, fix.heading)
        default:
            let mid = Geo.interpolate(route.origin, route.destination, fraction: 0.5)
            let ahead = Geo.interpolate(route.origin, route.destination, fraction: 0.51)
            return (mid, Geo.bearing(mid, ahead))
        }
    }

    private func planeMarker(heading: Double, isSelected: Bool, dimmed: Bool) -> some View {
        Image(systemName: "airplane")
            .font(.system(size: isSelected ? 14 : 11, weight: .bold))
            .foregroundStyle(CockpitTheme.canvas)
            .padding(isSelected ? 7 : 5)
            .background(CockpitTheme.accent, in: Circle())
            .overlay(Circle().stroke(CockpitTheme.accent.opacity(isSelected ? 0.35 : 0), lineWidth: 5))
            .rotationEffect(.degrees(heading - 90))
            .opacity(dimmed ? 0.45 : 1)
            .padding(8)
            .contentShape(Circle())
    }
}
