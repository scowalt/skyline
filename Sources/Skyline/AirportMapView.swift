import MapKit
import SkylineCore
import SwiftUI

struct AirportMapView: View {
    let plan: WayfindingPlan
    let focusedID: String?
    let isSimulatedLocation: Bool
    let onSelect: (String) -> Void

    @State private var camera: MapCameraPosition

    init(
        plan: WayfindingPlan,
        focusedID: String?,
        isSimulatedLocation: Bool,
        onSelect: @escaping (String) -> Void
    ) {
        self.plan = plan
        self.focusedID = focusedID
        self.isSimulatedLocation = isSimulatedLocation
        self.onSelect = onSelect
        _camera = State(initialValue: Self.cameraPosition(for: plan, focusedID: focusedID))
    }

    var body: some View {
        let focused = plan.items.first(where: { $0.id == focusedID }) ?? plan.primary
        Map(position: $camera) {
            if !isSimulatedLocation, plan.context.isAtAirport {
                UserAnnotation()
            } else if let user = plan.context.userLocation {
                Annotation("You", coordinate: user.clCoordinate, anchor: .center) {
                    ZStack {
                        Circle()
                            .fill(CockpitTheme.accent.opacity(0.28))
                            .frame(width: 22, height: 22)
                        Circle()
                            .fill(CockpitTheme.accent)
                            .stroke(Color.white, lineWidth: 2)
                            .frame(width: 11, height: 11)
                    }
                }
            }

            if let walk = focused?.walk, walk.path.count >= 2 {
                MapPolyline(coordinates: walk.path.map(\.clCoordinate))
                    .stroke(CockpitTheme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round, dash: [6, 5]))
            }

            ForEach(plan.items) { item in
                let isSelected = item.id == focused?.id
                Annotation("", coordinate: item.poi.coordinate.clCoordinate, anchor: .center) {
                    Button {
                        onSelect(item.id)
                    } label: {
                        pinView(for: item.poi, selected: isSelected)
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .automatic, pointsOfInterest: .all))
        .mapControls {
            MapCompass()
        }
        .onChange(of: focusedID) { _, newID in
            withAnimation(.easeInOut(duration: 0.35)) {
                camera = Self.cameraPosition(for: plan, focusedID: newID)
            }
        }
    }

    private func pinView(for poi: AirportPOI, selected: Bool) -> some View {
        let tint = poi.kind.tint
        return HStack(spacing: 4) {
            Image(systemName: poi.kind.symbol)
                .font(.system(size: selected ? 10 : 9, weight: .bold))
            Text(poi.shortPinLabel)
                .font(.system(size: selected ? 11 : 10, weight: .heavy, design: .monospaced))
        }
        .foregroundStyle(selected ? CockpitTheme.canvas : CockpitTheme.ink)
        .padding(.horizontal, selected ? 7 : 6)
        .padding(.vertical, selected ? 4 : 3)
        .background(selected ? tint : CockpitTheme.canvas.opacity(0.9), in: Capsule())
        .overlay(Capsule().stroke(tint, lineWidth: selected ? 2 : 1.5))
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
    }

    private static func cameraPosition(for plan: WayfindingPlan, focusedID: String?) -> MapCameraPosition {
        var coords: [CLLocationCoordinate2D] = []
        if let user = plan.context.userLocation {
            coords.append(user.clCoordinate)
        }
        if let focused = plan.items.first(where: { $0.id == focusedID }) ?? plan.primary {
            coords.append(focused.poi.coordinate.clCoordinate)
        } else {
            coords.append(contentsOf: plan.items.map { $0.poi.coordinate.clCoordinate })
        }
        if coords.isEmpty, let center = plan.context.endpoint.coordinate {
            return .region(MKCoordinateRegion(center: center.clCoordinate, latitudinalMeters: 900, longitudinalMeters: 900))
        }
        if coords.count == 1 {
            return .region(MKCoordinateRegion(center: coords[0], latitudinalMeters: 650, longitudinalMeters: 650))
        }
        let points = coords.map(MKMapPoint.init)
        let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        let padX = max(rect.size.width * 0.65, 2800)
        let padY = max(rect.size.height * 0.95, 3200)
        // Bias north so pins sit below the floating flight-number pill at the top of the hero map.
        let padded = rect.insetBy(dx: -padX, dy: -padY)
        return .rect(MKMapRect(
            origin: MKMapPoint(x: padded.origin.x, y: padded.origin.y - padY * 0.45),
            size: MKMapSize(width: padded.size.width, height: padded.size.height + padY * 0.35)
        ))
    }
}

extension AirportPOIKind {
    var symbol: String {
        switch self {
        case .gate: "door.left.hand.open"
        case .security: "shield.lefthalf.filled"
        case .lounge: "cup.and.saucer.fill"
        case .baggage: "suitcase.rolling.fill"
        }
    }

    var tint: Color {
        switch self {
        case .gate: CockpitTheme.accent
        case .security: CockpitTheme.amber
        case .lounge: CockpitTheme.green
        case .baggage: Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)
        }
    }
}

extension AirportPOI {
    var shortPinLabel: String {
        switch kind {
        case .gate:
            title.replacingOccurrences(of: "Gate ", with: "")
        case .security:
            "SEC"
        case .lounge:
            "LOUNGE"
        case .baggage:
            title.replacingOccurrences(of: "Carousel ", with: "BAG ")
        }
    }
}
