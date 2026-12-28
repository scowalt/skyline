import MapKit
import SkylineCore

/// Hybrid MapKit fallback for airports or POIs not present in the bundled OSM dataset.
actor AirportPOISearch {
    static let shared = AirportPOISearch()

    private var cache: [String: [AirportPOI]] = [:]

    func missingPOIs(for plan: WayfindingPlan, status: FlightStatus) async -> [AirportPOI] {
        let missing = plan.missingKinds
        guard !missing.isEmpty, let center = plan.context.endpoint.coordinate else { return [] }

        let code = plan.context.endpoint.code
        let cacheKey = "\(code)-\(plan.context.role)-\(plan.context.endpoint.terminalKey ?? "")-\(plan.context.endpoint.gate ?? "")-\(plan.context.endpoint.baggageClaim ?? "")-\(missing.map(\.rawValue).sorted().joined(separator: ","))"
        if let cached = cache[cacheKey] {
            return cached
        }

        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
            latitudinalMeters: 3500,
            longitudinalMeters: 3500
        )

        var results: [AirportPOI] = []

        if missing.contains(.gate), let gate = plan.context.endpoint.gate {
            if let item = await firstMatch(query: "Gate \(gate) \(code)", in: region, near: center) {
                results.append(AirportPOI(
                    id: "mk-gate-\(code)-\(gate)",
                    kind: .gate,
                    title: "Gate \(AirportLayout.normalizeGate(gate))",
                    subtitle: plan.context.endpoint.terminalKey.map { "T\($0)" },
                    coordinate: item.coordinate,
                    source: .mapKit
                ))
            }
        }

        if missing.contains(.security) {
            let gateCoord = plan.items.first(where: { $0.poi.kind == .gate })?.poi.coordinate
            let secAnchor = gateCoord ?? center
            let secRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: secAnchor.latitude, longitude: secAnchor.longitude),
                latitudinalMeters: gateCoord != nil ? 1600 : 3500,
                longitudinalMeters: gateCoord != nil ? 1600 : 3500
            )
            let maxDistance = (gateCoord != nil && plan.context.endpoint.terminalKey != nil) ? 800.0 : 3000.0
            let secQuery = plan.context.endpoint.terminalKey.map { "Terminal \($0) Security Checkpoint \(code)" } ?? "Security Checkpoint \(code)"
            let matches = await search(query: secQuery, in: secRegion, near: secAnchor, maxDistance: maxDistance)
            for (index, item) in matches.enumerated() {
                guard let name = item.name else { continue }
                results.append(AirportPOI(
                    id: "mk-sec-\(code)-\(index)",
                    kind: .security,
                    title: name,
                    coordinate: item.coordinate,
                    source: .mapKit
                ))
            }
        }

        if missing.contains(.baggage) {
            let gateCoord = plan.items.first(where: { $0.poi.kind == .gate })?.poi.coordinate
            let bagAnchor = gateCoord ?? center
            let bagRegion = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: bagAnchor.latitude, longitude: bagAnchor.longitude),
                latitudinalMeters: gateCoord != nil ? 1600 : 3500,
                longitudinalMeters: gateCoord != nil ? 1600 : 3500
            )
            let maxDistance = (gateCoord != nil && plan.context.endpoint.terminalKey != nil) ? 800.0 : 3000.0
            let terminalPrefix = plan.context.endpoint.terminalKey.map { "Terminal \($0) " } ?? ""
            let bagRef = plan.context.endpoint.baggageClaim.flatMap(Wayfinding.normalizeBaggageClaim)
            let bagQuery = bagRef.map { "\(terminalPrefix)Baggage Claim \($0) \(code)" } ?? "\(terminalPrefix)Baggage Claim \(code)"
            if let item = await firstMatch(query: bagQuery, in: bagRegion, near: bagAnchor, maxDistance: maxDistance) {
                let title = plan.context.endpoint.baggageClaim.flatMap(Wayfinding.baggageClaimTitle) ?? (item.name ?? "Baggage Claim")
                results.append(AirportPOI(
                    id: "mk-bag-\(code)",
                    kind: .baggage,
                    title: title,
                    subtitle: item.name,
                    coordinate: item.coordinate,
                    source: .mapKit
                ))
            }
        }

        cache[cacheKey] = results
        return results
    }

    private func firstMatch(
        query: String,
        in region: MKCoordinateRegion,
        near center: GeoPoint,
        maxDistance: Double = 3000
    ) async -> (name: String?, coordinate: GeoPoint)? {
        await search(query: query, in: region, near: center, maxDistance: maxDistance).first
    }

    private func search(
        query: String,
        in region: MKCoordinateRegion,
        near center: GeoPoint,
        maxDistance: Double
    ) async -> [(name: String?, coordinate: GeoPoint)] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = region
        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.compactMap { item in
                let coord = item.location.coordinate
                let point = GeoPoint(latitude: coord.latitude, longitude: coord.longitude)
                guard Geo.distanceMeters(center, point) <= maxDistance else { return nil }
                return (item.name, point)
            }
        } catch {
            return []
        }
    }
}
