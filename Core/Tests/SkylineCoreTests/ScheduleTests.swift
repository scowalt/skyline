import Foundation
import Testing
@testable import SkylineCore

@Test(arguments: try ScheduleCase.all())
func phaseMatchesSharedFixture(_ fixture: ScheduleCase) {
    guard let expected = fixture.phase, let status = fixture.status else { return }
    #expect(status.phase(at: fixture.now) == expected)
}

@Test(arguments: try ScheduleCase.all())
func pollDecisionMatchesSharedFixture(_ fixture: ScheduleCase) {
    let decision = PollSchedule.decision(status: fixture.status, inbound: fixture.inboundStatus, flightDate: fixture.flightDate, now: fixture.now)
    #expect(decision == fixture.poll.decision)
}

@Test func scheduleFixtureCoversEveryPhaseThatCanBeDerived() throws {
    let phases = Set(try ScheduleCase.all().compactMap(\.phase))
    #expect(phases == Set(FlightPhase.allCases))
}

@Test func pollIntervalsNeverExceedTheSpecCadence() throws {
    for fixture in try ScheduleCase.all() {
        guard case .poll(let after, _) = PollSchedule.decision(status: fixture.status, inbound: fixture.inboundStatus, flightDate: fixture.flightDate, now: fixture.now) else { continue }
        #expect(after > 0)
        #expect(after <= PollSchedule.farInterval)
    }
}
