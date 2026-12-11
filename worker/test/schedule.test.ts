import { describe, expect, test } from "bun:test";
import { flightPhase, type FlightPhase } from "../src/phase";
import { resolvedPollDecision, unresolvedPollDecision, type PollDecision } from "../src/schedule";
import type { FlightStatus, FlightTimes } from "../src/types";
import { at, scheduledStatus, sharedFixture } from "./support/fixtures";

interface ScheduleCase {
  name: string;
  now: string;
  flight_date: string;
  cancelled: boolean;
  diverted: boolean;
  times: FlightTimes | null;
  boarding: string | null;
  inbound: { arrived: boolean } | null;
  phase: FlightPhase | null;
  poll: { archive: true } | { after_seconds: number; include_inbound: boolean };
}

const INBOUND_ID = "UAL456-1795990000-airline-0456";

function inboundLeg(arrived: boolean): FlightStatus {
  return scheduledStatus({
    fa_flight_id: INBOUND_ID,
    ident: "UA456",
    inbound_fa_flight_id: null,
    times: { in: { scheduled: "2026-12-01T17:00:00Z", actual: arrived ? "2026-12-01T16:55:00Z" : null } },
  });
}

function caseStatus(testCase: ScheduleCase, times: FlightTimes): FlightStatus {
  return {
    ...scheduledStatus(),
    cancelled: testCase.cancelled,
    diverted: testCase.diverted,
    inbound_fa_flight_id: testCase.inbound === null ? null : INBOUND_ID,
    times,
    boarding_time: testCase.boarding,
  };
}

function expectedDecision(poll: ScheduleCase["poll"]): PollDecision {
  return "archive" in poll
    ? { kind: "archive" }
    : { kind: "poll", afterSeconds: poll.after_seconds, includeInbound: poll.include_inbound };
}

const cases = sharedFixture<ScheduleCase[]>("schedule-cases.json");

describe("fixtures/schedule-cases.json", () => {
  test("has cases", () => {
    expect(cases.length).toBeGreaterThan(10);
  });

  for (const testCase of cases) {
    test(testCase.name, () => {
      const now = at(testCase.now);
      if (testCase.times === null) {
        expect(unresolvedPollDecision(testCase.flight_date, now)).toEqual(expectedDecision(testCase.poll));
        return;
      }
      const status = caseStatus(testCase, testCase.times);
      const inbound = testCase.inbound === null ? null : inboundLeg(testCase.inbound.arrived);
      if (testCase.phase !== null) expect(flightPhase(status, now)).toBe(testCase.phase);
      expect(resolvedPollDecision(status, inbound, now)).toEqual(expectedDecision(testCase.poll));
    });
  }
});

describe("inbound polling", () => {
  test("polls an inbound leg that has not been fetched yet", () => {
    const status = scheduledStatus({ inbound_fa_flight_id: INBOUND_ID });
    expect(resolvedPollDecision(status, null, at("2026-12-01T16:00:00Z"))).toEqual({
      kind: "poll",
      afterSeconds: 300,
      includeInbound: true,
    });
  });

  test("treats a stored inbound for a different aircraft as unfetched", () => {
    const status = scheduledStatus({ inbound_fa_flight_id: "UAL789-1-airline-0789" });
    const decision = resolvedPollDecision(status, inboundLeg(true), at("2026-12-01T16:00:00Z"));
    expect(decision).toEqual({ kind: "poll", afterSeconds: 300, includeInbound: true });
  });

  test("exactly three hours out polls every five minutes", () => {
    const decision = resolvedPollDecision(scheduledStatus({ inbound_fa_flight_id: null }), null, at("2026-12-01T15:00:00Z"));
    expect(decision).toEqual({ kind: "poll", afterSeconds: 300, includeInbound: false });
  });

  test("stops polling an American inbound matched by an origin-omitted key once it arrives", () => {
    const status = scheduledStatus({
      fa_flight_id: "AA1093:2026-12-11:LGA:DFW",
      ident: "AA1093",
      inbound_fa_flight_id: "AA1974:2026-12-11::LGA",
      times: {
        out: { scheduled: "2026-12-11T16:00:00Z" },
        in: { scheduled: "2026-12-11T20:00:00Z" },
      },
    });
    const arrivedInbound = (faFlightId: string) =>
      scheduledStatus({
        fa_flight_id: faFlightId,
        ident: "AA1974",
        inbound_fa_flight_id: null,
        times: { in: { scheduled: "2026-12-11T15:00:00Z", actual: "2026-12-11T14:55:00Z" } },
      });

    expect(
      resolvedPollDecision(status, arrivedInbound("AA1974:2026-12-11:BNA:LGA"), at("2026-12-11T15:00:00Z")),
    ).toEqual({ kind: "poll", afterSeconds: 300, includeInbound: false });

    expect(
      resolvedPollDecision(status, arrivedInbound("AA1974:2026-12-11:DFW:BNA"), at("2026-12-11T15:00:00Z")),
    ).toEqual({ kind: "poll", afterSeconds: 300, includeInbound: true });
  });
});
