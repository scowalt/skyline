public enum Airlines {
    public static let names: [String: String] = [
        "AA": "American",
        "AC": "Air Canada",
        "AF": "Air France",
        "AS": "Alaska",
        "AM": "Aeroméxico",
        "B6": "JetBlue",
        "BA": "British Airways",
        "CX": "Cathay Pacific",
        "DL": "Delta",
        "EK": "Emirates",
        "F9": "Frontier",
        "G4": "Allegiant",
        "HA": "Hawaiian",
        "IB": "Iberia",
        "JL": "Japan Airlines",
        "KL": "KLM",
        "LH": "Lufthansa",
        "LX": "SWISS",
        "MX": "Breeze",
        "NH": "ANA",
        "NK": "Spirit",
        "QF": "Qantas",
        "QR": "Qatar Airways",
        "SQ": "Singapore Airlines",
        "SY": "Sun Country",
        "UA": "United",
        "VS": "Virgin Atlantic",
        "WN": "Southwest",
        "WS": "WestJet",
    ]

    /// Airlines whose status the Worker can look up. Others can't be tracked.
    public static let tracked: Set<String> = ["AA", "DL", "UA", "WN"]

    public static func name(for code: String) -> String {
        names[code.uppercased()] ?? code.uppercased()
    }
}
