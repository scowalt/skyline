import Foundation

/// A gate can identify a terminal even when the flight feed omits it. Distance
/// ranks eligible checkpoints, but cannot establish which terminal they serve.
enum PassengerSecurity: Equatable {
    case shared
    case terminal(String)
    case unknown

    // Passenger screening serves all gates, including where Apple Maps only
    // names the entrance “Security Checkpoint” and gives no terminal.
    private static let sharedScreening: Set<String> = [
        "AUS", "BNA", "CLT", "CVG", "DAL", "DEN", "IAD", "IND",
        "JAX", "MCI", "MSY", "PDX", "PIT", "SEA", "SLC", "SNA",
    ]

    init(_ endpoint: Endpoint) {
        let code = endpoint.code.uppercased()
        if Self.sharedScreening.contains(code) {
            self = .shared
            return
        }
        let inferred = endpoint.gate.flatMap { Self.terminalForGate($0, at: code) }
        let reported = endpoint.terminalKey.map { Self.normalize($0, at: code) }
        if let inferred, let reported, inferred != reported {
            self = .unknown
        } else if let key = inferred ?? reported {
            self = .terminal(key)
        } else {
            self = .unknown
        }
    }

    private static func normalize(_ key: String, at code: String) -> String {
        if key.wholeMatch(of: /T[A-Z0-9]/) != nil { return String(key.dropFirst()) }
        switch (code, key) {
        case ("DTW", "EM"): return "MCNAMARA"
        case ("DTW", "WE"), ("DTW", "N"), ("DTW", "NORTH"), ("DTW", "EVANS TERMINAL"): return "EVANS"
        case ("SFO", "INTL"), ("SFO", "INTERNATIONAL"): return "I"
        case ("LAX", "TBIT"), ("LAX", "TOM BRADLEY INTERNATIONAL"): return "B"
        default: return key
        }
    }

    private static let concourses: [String: [String: String]] = [
        "BOS": ["A": "A", "B": "B", "C": "C", "E": "E"],
        "DCA": ["A": "1", "B": "2", "C": "2", "D": "2", "E": "2"],
        "DFW": ["A": "A", "B": "B", "C": "C", "D": "D", "E": "E"],
        "DTW": ["A": "MCNAMARA", "B": "MCNAMARA", "C": "MCNAMARA", "D": "EVANS"],
        "IAH": ["A": "A", "B": "B", "C": "C", "D": "D", "E": "E"],
        "JFK": ["A": "4", "B": "4"],
        "LAS": ["A": "1", "B": "1", "C": "1", "E": "3"],
        "ORD": ["B": "1", "C": "1", "E": "2", "F": "2", "G": "3", "H": "3", "K": "3", "L": "3", "M": "5"],
        "PHX": ["A": "4", "B": "4", "C": "4", "D": "4", "E": "3", "F": "3"],
        "SFO": ["A": "I", "B": "1", "C": "1", "D": "2", "E": "3", "F": "3", "G": "I"],
    ]

    private static func terminalForGate(_ raw: String, at code: String) -> String? {
        let gate = AirportLayout.normalizeGate(raw)
        if let match = gate.prefixMatch(of: /([A-Z])\d/) {
            return concourses[code]?[String(match.1)]
        }
        guard let number = Int(gate.prefix(while: \.isNumber)) else { return nil }
        switch (code, number) {
        case ("SAN", 101...122): return "1"
        case ("SAN", 20...51): return "2"
        case ("SJC", 1...16): return "A"
        case ("SJC", 17...36): return "B"
        case ("LAX", 100...299): return "B"
        case ("LAX", 10...89): return String(number / 10)
        case ("JFK", 501...530): return "5"
        default: return nil
        }
    }

    func accepts(_ name: String, at code: String, verifiedTerminal: String? = nil) -> Bool {
        var title = name.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.contains("EXIT") else { return false }
        if let verifiedTerminal { return self == .terminal(verifiedTerminal) }
        var label: String?
        if let match = title.firstMatch(of: /\bT(?:ERMINAL)?\s*([A-Z]|\d+)\b/) {
            label = Self.normalize(String(match.1), at: code.uppercased())
            title.removeSubrange(match.range)
            title = title.trimmingCharacters(in: CharacterSet(charactersIn: " ,–-()"))
        }
        if code.uppercased() == "ORD", let match = title.wholeMatch(of: /(?:TSA )?(?:SECURITY )?CHECKPOINT\s*#?\s*(\d+)/) {
            let terminal: String
            switch match.1 {
            case "1", "2", "3": terminal = "1"
            case "5": terminal = "2"
            case "6", "7", "8", "9": terminal = "3"
            case "10", "11": terminal = "5"
            default: return false
            }
            return (label == nil || label == terminal) && self == .terminal(terminal)
        }
        guard title.wholeMatch(of: /(?:TSA )?SECURITY|(?:TSA )?(?:SECURITY )?CHECKPOINT(?:\s*#?\s*\d+[A-Z]?)?|CONCOURSE (?:B\/C|D\/E) SECURITY CHECKPOINT/) != nil else { return false }
        if let label { return self == .terminal(label) }
        return self == .shared
    }
}
