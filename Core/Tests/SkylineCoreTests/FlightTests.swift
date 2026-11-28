import Foundation
import Testing
@testable import SkylineCore

@Test func delayStatusCategorizesEarlyOnTimeAndDelayed() {
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    #expect(DelayStatus(scheduled: base, estimatedOrActual: nil) == .onTime)
    #expect(DelayStatus(scheduled: base, estimatedOrActual: base.addingTimeInterval(240)) == .onTime)
    #expect(DelayStatus(scheduled: base, estimatedOrActual: base.addingTimeInterval(900)) == .delayed(minutes: 15))
    #expect(DelayStatus(scheduled: base, estimatedOrActual: base.addingTimeInterval(-600)) == .early(minutes: 10))
}
