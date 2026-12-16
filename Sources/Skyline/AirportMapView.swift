import MapKit
import SkylineCore
import SwiftUI

struct AirportMapView: View {
    let plan: WayfindingPlan
    let focusedID: String?
    let isSimulatedLocation: Bool
    var visibleMapFraction: Double = 1.0
    var focusTrigger: Int = 0
    let onSelect: (String) -> Void

    @State private var camera: MapCameraPosition

    init(
        plan: WayfindingPlan,
        focusedID: String?,
        isSimulatedLocation: Bool,
        visibleMapFraction: Double = 1.0,
        focusTrigger: Int = 0,
        onSelect: @escaping (String) -> Void
    ) {
        self.plan = plan
        self.focusedID = focusedID
        self.isSimulatedLocation = isSimulatedLocation
        self.visibleMapFraction = visibleMapFraction
        self.focusTrigger = focusTrigger
        self.onSelect = onSelect
        _camera = State(initialValue: Self.cameraPosition(for: plan, focusedID: focusedID, visibleFraction: visibleMapFraction))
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
                camera = Self.cameraPosition(for: plan, focusedID: newID, visibleFraction: visibleMapFraction)
            }
        }
        .onChange(of: focusTrigger) { _, _ in
            withAnimation(.easeInOut(duration: 0.35)) {
                camera = Self.cameraPosition(for: plan, focusedID: focusedID, visibleFraction: visibleMapFraction)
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

    private static func cameraPosition(for plan: WayfindingPlan, focusedID: String?, visibleFraction: Double) -> MapCameraPosition {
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
            return .rect(Self.squareRect(around: center.clCoordinate, meters: 900).framedForUpperViewport(visibleFraction: visibleFraction))
        }
        if coords.count == 1 {
            return .rect(Self.squareRect(around: coords[0], meters: 650).framedForUpperViewport(visibleFraction: visibleFraction))
        }
        let points = coords.map(MKMapPoint.init)
        let rect = points.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: $1, size: MKMapSize(width: 0, height: 0))) }
        let padX = max(rect.size.width * 0.45, 2200)
        let padY = max(rect.size.height * 0.55, 2200)
        let padded = rect.insetBy(dx: -padX, dy: -padY)
        return .rect(padded.framedForUpperViewport(visibleFraction: visibleFraction))
    }

    private static func squareRect(around coordinate: CLLocationCoordinate2D, meters: Double) -> MKMapRect {
        let point = MKMapPoint(coordinate)
        let span = MKMapPointsPerMeterAtLatitude(coordinate.latitude) * meters
        return MKMapRect(
            origin: MKMapPoint(x: point.x - span / 2, y: point.y - span / 2),
            size: MKMapSize(width: span, height: span)
        )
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
