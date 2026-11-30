import Foundation

public enum DelayStatus: Hashable, Sendable {
    case early(minutes: Int)
    case onTime
    case delayed(minutes: Int)

    public static let threshold = 5

    public init(scheduled: Date, estimatedOrActual: Date?) {
        guard let effective = estimatedOrActual else {
            self = .onTime
            return
        }
        let minutes = Int((effective.timeIntervalSince(scheduled) / 60).rounded())
        if minutes >= Self.threshold {
            self = .delayed(minutes: minutes)
        } else if minutes <= -Self.threshold {
            self = .early(minutes: -minutes)
        } else {
            self = .onTime
        }
    }

    public var label: String {
        switch self {
        case .onTime: "On time"
        case .early(let minutes): "\(DurationText.compact(minutes: minutes)) early"
        case .delayed(let minutes): "\(DurationText.compact(minutes: minutes)) late"
        }
    }
}

public enum DurationText {
    public static func compact(minutes: Int) -> String {
        let minutes = abs(minutes)
        guard minutes >= 60 else { return "\(minutes)m" }
        guard minutes >= 24 * 60 else {
            let remainder = minutes % 60
            return remainder == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(remainder)m"
        }
        let days = minutes / (24 * 60)
        let hours = minutes % (24 * 60) / 60
        return hours == 0 ? "\(days)d" : "\(days)d \(hours)h"
    }

    public static func compact(_ interval: TimeInterval) -> String {
        compact(minutes: Int((interval / 60).rounded()))
    }
}
