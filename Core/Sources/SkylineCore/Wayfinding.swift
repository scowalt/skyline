import Foundation

public enum AirportPOIKind: String, Codable, Hashable, Sendable, CaseIterable {
    case gate
    case security
    case lounge
    case baggage

    public var label: String {
        switch self {
        case .gate: "Gate"
        case .security: "Security"
        case .lounge: "Lounge"
        case .baggage: "Baggage"
        }
    }
}

public enum AirportPOISource: String, Codable, Hashable, Sendable {
    case bundledOSM
    case gateReference
    case mapKit
}

public struct AirportPOI: Identifiable, Hashable, Sendable {
    public var id: String
    public var kind: AirportPOIKind
    public var title: String
    public var subtitle: String?
    public var coordinate: GeoPoint
    public var level: Int?
    public var source: AirportPOISource
    public var badges: [String]

    public init(
        id: String,
        kind: AirportPOIKind,
        title: String,
        subtitle: String? = nil,
        coordinate: GeoPoint,
        level: Int? = nil,
        source: AirportPOISource,
        badges: [String] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.coordinate = coordinate
        self.level = level
        self.source = source
        self.badges = badges
    }

    public var shortPinLabel: String {
        switch kind {
        case .gate:
            title.replacingOccurrences(of: "Gate ", with: "")
        case .security:
            "SEC"
        case .lounge:
            "LOUNGE"
        case .baggage:
            title
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(
                    of: #"^(?:carousel\s+)+"#,
                    with: "BAG ",
                    options: [.regularExpression, .caseInsensitive]
                )
        }
    }
}

public enum WalkEstimateMethod: String, Hashable, Sendable {
    case corridorGraph
    case terminalFactor
}

public struct WalkEstimate: Hashable, Sendable {
    public static let walkingSpeedMetersPerSecond = 1.25
    public static let terminalDetourFactor = 1.35
    public static let hereThresholdMeters = 25.0

    public var distanceMeters: Double
    public var minutes: Int
    public var path: [GeoPoint]
    public var method: WalkEstimateMethod

    public init(distanceMeters: Double, minutes: Int, path: [GeoPoint], method: WalkEstimateMethod) {
        self.distanceMeters = distanceMeters
        self.minutes = minutes
        self.path = path
        self.method = method
    }

    public var isHere: Bool { distanceMeters <= Self.hereThresholdMeters }

    public var timeLabel: String {
        isHere ? "Here" : "\(minutes) min"
    }

    public var distanceLabel: String {
        let miles = distanceMeters / 1609.344
        if miles < 0.1 {
            let feet = max(10, Int((distanceMeters * 3.28084 / 10).rounded()) * 10)
            return "\(feet) ft"
        }
        return String(format: "%.1f mi", miles)
    }

    public var methodLabel: String {
        switch method {
        case .corridorGraph: "corridor path"
        case .terminalFactor: "estimated walk"
        }
    }

    public var helpText: String {
        switch method {
        case .corridorGraph:
            "Routed along OpenStreetMap terminal corridors at ~2.8 mph (carry-on pace). Actual time depends on crowds, trains, and security lines."
        case .terminalFactor:
            "Estimated from straight-line distance × 1.35 for terminal corridors at ~2.8 mph. Actual time depends on layout, trains, and security lines."
        }
    }
}

public enum AirportRole: Hashable, Sendable {
    case departure
    case arrival

    public var label: String {
        switch self {
        case .departure: "Departure"
        case .arrival: "Arrival"
        }
    }
}

public enum AirportContext: Hashable, Sendable {
    public static let atAirportRadiusMeters = 3500.0

    case atAirport(endpoint: Endpoint, role: AirportRole, userLocation: GeoPoint)
    case preview(endpoint: Endpoint, role: AirportRole)

    public var endpoint: Endpoint {
        switch self {
        case .atAirport(let endpoint, _, _), .preview(let endpoint, _): endpoint
        }
    }

    public var role: AirportRole {
        switch self {
        case .atAirport(_, let role, _), .preview(_, let role): role
        }
    }

    public var userLocation: GeoPoint? {
        switch self {
        case .atAirport(_, _, let location): location
        case .preview: nil
        }
    }

    public var isAtAirport: Bool {
        if case .atAirport = self { return true }
        return false
    }

    public static func resolve(for status: FlightStatus, userLocation: GeoPoint?, at now: Date) -> AirportContext? {
        let phase = status.phase(at: now)
        let hasLeftGate = !phase.isPreDeparture && phase != .cancelled
        if let userLocation {
            if !hasLeftGate, let origin = status.origin.coordinate,
               Geo.distanceMeters(userLocation, origin) <= atAirportRadiusMeters {
                return .atAirport(endpoint: status.origin, role: .departure, userLocation: userLocation)
            }
            if let dest = status.destination.coordinate,
               Geo.distanceMeters(userLocation, dest) <= atAirportRadiusMeters {
                return .atAirport(endpoint: status.destination, role: .arrival, userLocation: userLocation)
            }
        }
        let endpoint = hasLeftGate ? status.destination : status.origin
        guard endpoint.coordinate != nil else { return nil }
        return .preview(endpoint: endpoint, role: hasLeftGate ? .arrival : .departure)
    }
}

public struct WayfindingItem: Identifiable, Hashable, Sendable {
    public var id: String { poi.id }
    public var poi: AirportPOI
    public var walk: WalkEstimate?

    public init(poi: AirportPOI, walk: WalkEstimate? = nil) {
        self.poi = poi
        self.walk = walk
    }
}

public struct WayfindingPlan: Hashable, Sendable {
    public var context: AirportContext
    public var primary: WayfindingItem?
    public var items: [WayfindingItem]
    public var hasBundledLayout: Bool

    public var missingKinds: Set<AirportPOIKind> {
        let present = Set(items.map(\.poi.kind))
        let desired: Set<AirportPOIKind> = switch context.role {
        case .departure:
            context.endpoint.gate != nil ? [.gate, .security] : [.security]
        case .arrival:
            context.endpoint.baggageClaim != nil ? [.gate, .baggage] : [.gate, .baggage]
        }
        return desired.subtracting(present)
    }
}

// MARK: - Bundled OSM Airport Layout

public struct AirportGate: Codable, Hashable, Sendable {
    public var ref: String
    public var lat: Double
    public var lon: Double
    public var level: Int?

    public var coordinate: GeoPoint { GeoPoint(latitude: lat, longitude: lon) }
}

public struct AirportNamedPOI: Codable, Hashable, Sendable {
    public var name: String
    public var lat: Double
    public var lon: Double
    public var level: Int?

    public var coordinate: GeoPoint { GeoPoint(latitude: lat, longitude: lon) }
}

public struct AirportBaggageClaim: Codable, Hashable, Sendable {
    public var name: String
    public var ref: String?
    public var lat: Double
    public var lon: Double
    public var level: Int?

    public var coordinate: GeoPoint { GeoPoint(latitude: lat, longitude: lon) }
}

public struct AirportLayout: Codable, Hashable, Sendable {
    public var code: String
    public var gates: [AirportGate]
    public var security: [AirportNamedPOI]
    public var lounges: [AirportNamedPOI]
    public var baggage: [AirportBaggageClaim]
    public var nodes: [[Double]]
    public var edges: [[Int]]

    public init(
        code: String,
        gates: [AirportGate] = [],
        security: [AirportNamedPOI] = [],
        lounges: [AirportNamedPOI] = [],
        baggage: [AirportBaggageClaim] = [],
        nodes: [[Double]] = [],
        edges: [[Int]] = []
    ) {
        self.code = code
        self.gates = gates
        self.security = security
        self.lounges = lounges
        self.baggage = baggage
        self.nodes = nodes
        self.edges = edges
    }

    public func gate(matching rawGate: String) -> AirportGate? {
        let target = Self.normalizeGate(rawGate)
        guard !target.isEmpty else { return nil }
        if let exact = gates.first(where: { Self.normalizeGate($0.ref) == target }) {
            return exact
        }
        let stripped = Self.stripLeadingZeros(target)
        return gates.first(where: { Self.stripLeadingZeros(Self.normalizeGate($0.ref)) == stripped })
    }

    public static func normalizeGate(_ raw: String) -> String {
        let upper = raw.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let noPrefix = upper.replacingOccurrences(of: #"^GATE\s+"#, with: "", options: .regularExpression)
        return noPrefix.replacingOccurrences(of: #"[\s-]"#, with: "", options: .regularExpression)
    }

    private static func stripLeadingZeros(_ gate: String) -> String {
        gate.replacingOccurrences(of: #"(?<=[A-Z])0+(?=[0-9])"#, with: "", options: .regularExpression)
    }
}

public enum AirportLayoutStore {
    public static let byCode: [String: AirportLayout] = {
        guard let list = try? JSONDecoder().decode([AirportLayout].self, from: AirportWayfindingData.jsonData) else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: list.map { ($0.code.uppercased(), $0) })
    }()

    public static func layout(for code: String) -> AirportLayout? {
        byCode[code.uppercased()]
    }
}

// MARK: - Router

public enum AirportRouter {
    private static let maxSnapMeters = 220.0

    public static func estimateWalk(from start: GeoPoint, to end: GeoPoint, layout: AirportLayout?) -> WalkEstimate {
        let direct = Geo.distanceMeters(start, end)
        if direct <= WalkEstimate.hereThresholdMeters {
            return WalkEstimate(distanceMeters: direct, minutes: 0, path: [start, end], method: .terminalFactor)
        }
        if let layout, !layout.nodes.isEmpty, !layout.edges.isEmpty,
           let routed = shortestCorridorPath(from: start, to: end, layout: layout, directMeters: direct) {
            let mins = max(1, Int((routed.distance / WalkEstimate.walkingSpeedMetersPerSecond / 60).rounded()))
            return WalkEstimate(distanceMeters: routed.distance, minutes: mins, path: routed.path, method: .corridorGraph)
        }
        let estimated = direct * WalkEstimate.terminalDetourFactor
        let mins = max(1, Int((estimated / WalkEstimate.walkingSpeedMetersPerSecond / 60).rounded()))
        return WalkEstimate(distanceMeters: estimated, minutes: mins, path: [start, end], method: .terminalFactor)
    }

    private static func shortestCorridorPath(
        from start: GeoPoint,
        to end: GeoPoint,
        layout: AirportLayout,
        directMeters: Double
    ) -> (distance: Double, path: [GeoPoint])? {
        let count = layout.nodes.count
        guard count > 1 else { return nil }

        let points: [GeoPoint] = layout.nodes.map { GeoPoint(latitude: $0[0], longitude: $0[1]) }

        var startIdx: Int?
        var startBest = maxSnapMeters
        var endIdx: Int?
        var endBest = maxSnapMeters

        for i in 0..<count {
            let dStart = Geo.distanceMeters(start, points[i])
            if dStart < startBest {
                startBest = dStart
                startIdx = i
            }
            let dEnd = Geo.distanceMeters(end, points[i])
            if dEnd < endBest {
                endBest = dEnd
                endIdx = i
            }
        }

        guard let s = startIdx, let t = endIdx else { return nil }
        if s == t {
            let total = startBest + endBest
            return (total, [start, points[s], end])
        }

        var adj = [[(Int, Double)]](repeating: [], count: count)
        for edge in layout.edges where edge.count == 2 {
            let u = edge[0], v = edge[1]
            guard u >= 0, u < count, v >= 0, v < count, u != v else { continue }
            let w = Geo.distanceMeters(points[u], points[v])
            adj[u].append((v, w))
            adj[v].append((u, w))
        }

        // Dijkstra with binary min-heap
        var dist = [Double](repeating: .infinity, count: count)
        var prev = [Int](repeating: -1, count: count)
        dist[s] = 0
        var heap = MinHeap()
        heap.push((s, 0))

        while let (u, d) = heap.pop() {
            if d > dist[u] { continue }
            if u == t { break }
            for (v, w) in adj[u] {
                let nd = d + w
                if nd < dist[v] {
                    dist[v] = nd
                    prev[v] = u
                    heap.push((v, nd))
                }
            }
        }

        guard dist[t].isFinite else { return nil }
        let total = startBest + dist[t] + endBest
        // Guard against disconnected OSM islands forcing an implausible detour.
        guard total <= max(directMeters * 3.5 + 200, 400) else { return nil }

        var reversed: [GeoPoint] = []
        var cur = t
        while cur != -1 {
            reversed.append(points[cur])
            cur = prev[cur]
        }
        var path: [GeoPoint] = [start]
        path.append(contentsOf: reversed.reversed())
        path.append(end)
        return (total, path)
    }

    private struct MinHeap {
        private var elements: [(Int, Double)] = []

        mutating func push(_ item: (Int, Double)) {
            elements.append(item)
            siftUp(elements.count - 1)
        }

        mutating func pop() -> (Int, Double)? {
            guard !elements.isEmpty else { return nil }
            if elements.count == 1 { return elements.removeLast() }
            let top = elements[0]
            elements[0] = elements.removeLast()
            siftDown(0)
            return top
        }

        private mutating func siftUp(_ idx: Int) {
            var i = idx
            while i > 0 {
                let parent = (i - 1) / 2
                if elements[i].1 < elements[parent].1 {
                    elements.swapAt(i, parent)
                    i = parent
                } else {
                    break
                }
            }
        }

        private mutating func siftDown(_ idx: Int) {
            var i = idx
            let n = elements.count
            while true {
                let left = 2 * i + 1
                let right = left + 1
                var smallest = i
                if left < n, elements[left].1 < elements[smallest].1 { smallest = left }
                if right < n, elements[right].1 < elements[smallest].1 { smallest = right }
                if smallest == i { break }
                elements.swapAt(i, smallest)
                i = smallest
            }
        }
    }
}

// MARK: - Wayfinding Planner

public enum Wayfinding {
    private static let maxGateToSecurityMeters = 800.0
    private static let maxGateToBaggageMeters = 800.0

    public static func plan(
        for status: FlightStatus,
        userLocation: GeoPoint?,
        at now: Date,
        layout: AirportLayout? = nil,
        extraPOIs: [AirportPOI] = []
    ) -> WayfindingPlan? {
        guard let context = AirportContext.resolve(for: status, userLocation: userLocation, at: now) else {
            return nil
        }
        let endpoint = context.endpoint
        let resolvedLayout = layout ?? AirportLayoutStore.layout(for: endpoint.code)

        var pois: [AirportPOI] = []

        // 1. Gate
        var gatePOI: AirportPOI?
        if let rawGate = endpoint.gate {
            if let matched = resolvedLayout?.gate(matching: rawGate) {
                gatePOI = AirportPOI(
                    id: "gate-\(endpoint.code)-\(matched.ref)",
                    kind: .gate,
                    title: "Gate \(matched.ref)",
                    subtitle: [endpoint.terminalKey.map { "T\($0)" }, matched.level.map { "Level \($0)" }].compactMap { $0 }.joined(separator: " · ").nilIfEmpty,
                    coordinate: matched.coordinate,
                    level: matched.level,
                    source: .bundledOSM
                )
            } else if let mkGate = extraPOIs.first(where: { $0.kind == .gate }) {
                gatePOI = mkGate
            }
        }

        // 2. Security (departure only)
        if context.role == .departure {
            let securityAnchor = gatePOI?.coordinate ?? context.userLocation ?? endpoint.coordinate
            let isPlausibleSecurity: (String, GeoPoint) -> Bool = { name, coord in
                if endpoint.code.uppercased() == "ORD" {
                    guard let terminal = ordDepartureTerminal(endpoint) else { return false }
                    return ordSecurityTerminal(name) == terminal
                }
                guard let gateCoord = gatePOI?.coordinate, endpoint.terminalKey != nil else { return true }
                return Geo.distanceMeters(gateCoord, coord) <= maxGateToSecurityMeters
            }
            let osmSecurity = (resolvedLayout?.security ?? [])
                .filter { isPlausibleSecurity($0.name, $0.coordinate) }
                .sorted { a, b in
                    guard let refPoint = securityAnchor else { return a.name < b.name }
                    return Geo.distanceMeters(refPoint, a.coordinate) < Geo.distanceMeters(refPoint, b.coordinate)
                }
            if !osmSecurity.isEmpty {
                for (i, sec) in osmSecurity.prefix(2).enumerated() {
                    pois.append(AirportPOI(
                        id: "sec-\(endpoint.code)-\(i)-\(sec.name)",
                        kind: .security,
                        title: sec.name,
                        subtitle: sec.level.map { "Level \($0)" },
                        coordinate: sec.coordinate,
                        level: sec.level,
                        source: .bundledOSM
                    ))
                }
            } else if let mkSec = extraPOIs.first(where: {
                $0.kind == .security && isPlausibleSecurity($0.title, $0.coordinate)
            }) {
                pois.append(mkSec)
            }
        }

        // 3. Lounges (departure only, filtered to accessible Amex/PP lounges; same-terminal first)
        if context.role == .departure, case .lounges(_, let accessibleLounges) = Lounges.departing(status) {
            let prioritized = accessibleLounges.sorted { a, b in
                let aSame = a.terminal != nil && a.terminal == endpoint.terminalKey
                let bSame = b.terminal != nil && b.terminal == endpoint.terminalKey
                if aSame != bSame { return aSame }
                return a.name < b.name
            }
            var addedLounges = 0
            for lounge in prioritized {
                guard addedLounges < 3 else { break }
                let badges = LoungeNetwork.allCases
                    .filter(lounge.networks(flying: status.airlineIATA).contains)
                    .map { $0 == .amex ? "AMEX" : "PP" }
                if let matched = matchLoungeCoordinate(lounge, in: resolvedLayout) {
                    pois.append(AirportPOI(
                        id: "lounge-\(endpoint.code)-\(lounge.name)-\(lounge.location)",
                        kind: .lounge,
                        title: lounge.name,
                        subtitle: lounge.location,
                        coordinate: matched.coordinate,
                        level: matched.level,
                        source: matched.source,
                        badges: badges
                    ))
                    addedLounges += 1
                } else if let mkLounge = extraPOIs.first(where: {
                    $0.kind == .lounge && $0.title.localizedCaseInsensitiveContains(lounge.name.split(separator: "(").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? lounge.name)
                }) {
                    var copy = mkLounge
                    copy.badges = badges
                    copy.subtitle = lounge.location
                    pois.append(copy)
                    addedLounges += 1
                }
            }
        }

        // 4. Gate goes after security/lounges on departure, first on arrival
        if let gatePOI {
            if context.role == .arrival {
                pois.insert(gatePOI, at: 0)
            } else {
                pois.append(gatePOI)
            }
        }

        // 5. Baggage claim (arrival only)
        if context.role == .arrival {
            let baggageAnchor = gatePOI?.coordinate ?? context.userLocation ?? endpoint.coordinate
            let isPlausibleBaggage: (GeoPoint) -> Bool = { coord in
                guard let gateCoord = gatePOI?.coordinate, endpoint.terminalKey != nil else { return true }
                return Geo.distanceMeters(gateCoord, coord) <= maxGateToBaggageMeters
            }
            let claims = (resolvedLayout?.baggage ?? []).filter { isPlausibleBaggage($0.coordinate) }
            let bagRef = endpoint.baggageClaim.flatMap(Self.normalizeBaggageClaim)
            let bagTitle = endpoint.baggageClaim.flatMap(Self.baggageClaimTitle)
            if let bagRef, let bagTitle,
               let matched = claims.first(where: { Self.matchesBaggageClaim($0, ref: bagRef) }) {
                pois.append(AirportPOI(
                    id: "bag-\(endpoint.code)-\(bagRef.uppercased())",
                    kind: .baggage,
                    title: bagTitle,
                    subtitle: matched.name,
                    coordinate: matched.coordinate,
                    level: matched.level,
                    source: .bundledOSM
                ))
            } else if let nearest = claims.sorted(by: { a, b in
                guard let refPoint = baggageAnchor else { return a.name < b.name }
                return Geo.distanceMeters(refPoint, a.coordinate) < Geo.distanceMeters(refPoint, b.coordinate)
            }).first {
                pois.append(AirportPOI(
                    id: "bag-\(endpoint.code)-\(nearest.name)",
                    kind: .baggage,
                    title: bagTitle ?? nearest.name,
                    subtitle: nearest.level.map { "Level \($0)" } ?? nearest.name,
                    coordinate: nearest.coordinate,
                    level: nearest.level,
                    source: .bundledOSM
                ))
            } else if let mkBag = extraPOIs.first(where: { $0.kind == .baggage && isPlausibleBaggage($0.coordinate) }) {
                pois.append(mkBag)
            }
        }

        let items: [WayfindingItem] = pois.map { poi in
            let walk = context.userLocation.map { user in
                AirportRouter.estimateWalk(from: user, to: poi.coordinate, layout: resolvedLayout)
            }
            return WayfindingItem(poi: poi, walk: walk)
        }

        let primary: WayfindingItem? = switch context.role {
        case .departure:
            items.first(where: { $0.poi.kind == .gate }) ?? items.first
        case .arrival:
            items.first(where: { $0.poi.kind == .baggage }) ?? items.first(where: { $0.poi.kind == .gate }) ?? items.first
        }

        return WayfindingPlan(
            context: context,
            primary: primary,
            items: items,
            hasBundledLayout: resolvedLayout != nil
        )
    }

    private static func ordDepartureTerminal(_ endpoint: Endpoint) -> String? {
        let gate = endpoint.gate.map(AirportLayout.normalizeGate)
        let concourse = gate?.prefixMatch(of: /([A-Z])\d/)?.1
        let gateTerminal: String? = switch concourse {
        case "B", "C": "1"
        case "E", "F": "2"
        case "G", "H", "K", "L": "3"
        case "M": "5"
        default: nil
        }
        guard let terminal = endpoint.terminalKey else { return gateTerminal }
        let key = terminal.hasPrefix("T") ? String(terminal.dropFirst()) : terminal
        if let gateTerminal, gateTerminal != key { return nil }
        return key
    }

    private static func ordSecurityTerminal(_ name: String) -> String? {
        var title = name.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let label = title.firstMatch(of: /\bT(?:ERMINAL)?\s*([1235])\b/)
        let terminal = label.map { String($0.1) }
        if let label {
            title.removeSubrange(label.range)
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,–-()"))
        }
        if let match = title.wholeMatch(of: /(?:TSA )?(?:SECURITY )?CHECKPOINT\s*#?\s*(\d+)/) {
            // FlyChicago's TSA checkpoint list plus the bundled T5 checkpoint 11.
            let checkpointTerminal: String? = switch match.1 {
            case "1", "2", "3": "1"
            case "5": "2"
            case "6", "7", "8", "9": "3"
            case "10", "11": "5"
            default: nil
            }
            if let terminal, terminal != checkpointTerminal { return nil }
            return checkpointTerminal
        }
        guard title.wholeMatch(of: /(?:TSA )?SECURITY(?: CHECKPOINT)?|TSA CHECKPOINT/) != nil else { return nil }
        return terminal
    }

    private static func matchLoungeCoordinate(
        _ lounge: Lounge,
        in layout: AirportLayout?
    ) -> (coordinate: GeoPoint, level: Int?, source: AirportPOISource)? {
        guard let layout else { return nil }
        let baseName = lounge.name
            .replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^the\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .lowercased()
            .trimmingCharacters(in: .whitespaces)
        // 1. Direct OSM lounge match by name
        let nameMatches = layout.lounges.filter { osm in
            let n = osm.name
                .replacingOccurrences(of: #"^the\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
                .lowercased()
            return n.contains(baseName) || baseName.contains(n)
        }
        if nameMatches.count == 1, let only = nameMatches.first {
            return (only.coordinate, only.level, .bundledOSM)
        }
        // 2. If the lounge name or location mentions a gate (e.g. "Gate A11", "Gate F2"), pin near that gate!
        let combined = "\(lounge.name) \(lounge.location)"
        if let gateRef = firstGateMention(in: combined), let gate = layout.gate(matching: gateRef) {
            return (gate.coordinate, gate.level, .gateReference)
        }
        if let first = nameMatches.first {
            return (first.coordinate, first.level, .bundledOSM)
        }
        return nil
    }

    private static func firstGateMention(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"\b[Gg]ates?\s+([A-Za-z]?\d+[A-Za-z]?)\b"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    public static func normalizeBaggageClaim(_ raw: String) -> String? {
        let stripped = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"^(?:carousel(?:\s+|$))+"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    public static func baggageClaimTitle(_ raw: String) -> String? {
        normalizeBaggageClaim(raw).map { "Carousel \($0)" }
    }

    private static func matchesBaggageClaim(_ claim: AirportBaggageClaim, ref: String) -> Bool {
        if claim.ref?.uppercased() == ref.uppercased() {
            return true
        }
        let pattern = #"(?<![A-Za-z0-9])"# + NSRegularExpression.escapedPattern(for: ref) + #"(?![A-Za-z0-9])"#
        return claim.name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
