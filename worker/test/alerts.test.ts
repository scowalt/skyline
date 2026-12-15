import { describe, expect, test } from "bun:test";
import { alertPayload } from "../src/notifier";
import { statusAlerts, type StatusAlertInput } from "../src/alerts";
import { dueReminders } from "../src/reminders";
import type { DelayBaselines, FlightStatus } from "../src/types";
import { at, scheduledStatus } from "./support/fixtures";

const NO_BASELINES: DelayBaselines = { departure: null, arrival: null, inboundProjection: null };
const INBOUND_ID = "UAL456-1795990000-airline-0456";

function run(overrides: Partial<StatusAlertInput> & { next: FlightStatus }) {
  return statusAlerts({
    previous: scheduledStatus(),
    inbound: null,
    now: at("2026-12-01T12:00:00Z"),
    baselines: NO_BASELINES,
    ...overrides,
  });
}

describe("terminal changes", () => {
  test("alerts on an arrival terminal change", () => {
    const { alerts } = run({ next: scheduledStatus({ destination: { gate: "A3", terminal: "A" } }) });
    expect(alerts).toEqual([
      { kind: "terminal_change", key: "terminal:destination:C>A", title: "UA123 terminal change", body: "Now arriving at terminal A (was C)." },
    ]);
  });

  test("ignores a gate change within the same terminal", () => {
    expect(run({ next: scheduledStatus({ origin: { gate: "F14" } }) }).alerts).toEqual([]);
  });

  test("ignores a first gate the airline posts", () => {
    const previous = scheduledStatus({ origin: { gate: null } });
    expect(run({ previous, next: scheduledStatus(), now: at("2026-11-29T15:00:00Z") }).alerts).toEqual([]);
  });

  test("ignores a terminal that only changes spelling", () => {
    const previous = scheduledStatus({ origin: { terminal: "1" } });
    const next = scheduledStatus({ origin: { terminal: "Terminal 1, Concourse B" } });
    expect(run({ previous, next }).alerts.filter((alert) => alert.kind === "terminal_change")).toEqual([]);
  });

  test("stops watching the departure terminal after pushback", () => {
    const next = scheduledStatus({ origin: { terminal: "7" }, times: { out: { actual: "2026-12-01T18:02:00Z" } } });
    expect(run({ next }).alerts.filter((alert) => alert.kind === "terminal_change")).toEqual([]);
  });
});

describe("delay shifts", () => {
  test("alerts when the departure estimate moves ten minutes from schedule and moves the baseline", () => {
    const next = scheduledStatus({ times: { out: { estimated: "2026-12-01T18:25:00Z" } } });
    const { alerts, baselines } = run({ next });
    expect(alerts).toEqual([
      { kind: "delay", key: `delay:departure:${at("2026-12-01T18:25:00Z")}`, title: "UA123 delayed", body: "Now departing at 10:25 AM, 25 min late." },
    ]);
    expect(baselines.departure).toBe(at("2026-12-01T18:25:00Z"));
  });

  test("stays quiet for shifts under ten minutes from the last alert", () => {
    const next = scheduledStatus({ times: { out: { estimated: "2026-12-01T18:34:00Z" } } });
    const { alerts, baselines } = run({ next, baselines: { ...NO_BASELINES, departure: at("2026-12-01T18:25:00Z") } });
    expect(alerts).toEqual([]);
    expect(baselines.departure).toBe(at("2026-12-01T18:25:00Z"));
  });

  test("announces an earlier departure relative to the last alert", () => {
    const next = scheduledStatus({ times: { out: { estimated: "2026-12-01T18:05:00Z" } } });
    const { alerts } = run({ next, baselines: { ...NO_BASELINES, departure: at("2026-12-01T19:00:00Z") } });
    expect(alerts[0]).toMatchObject({ title: "UA123 departing earlier", body: "Now departing at 10:05 AM, 5 min late." });
  });

  test("tracks arrival shifts only once en route", () => {
    const parked = scheduledStatus({ times: { in: { estimated: "2026-12-01T21:40:00Z" } } });
    expect(run({ next: parked }).alerts).toEqual([]);
    const airborne = scheduledStatus({
      times: {
        out: { actual: "2026-12-01T18:00:00Z" },
        off: { actual: "2026-12-01T18:15:00Z" },
        in: { estimated: "2026-12-01T21:40:00Z" },
      },
    });
    const { alerts, baselines } = run({ next: airborne });
    expect(alerts).toEqual([
      { kind: "delay", key: `delay:arrival:${at("2026-12-01T21:40:00Z")}`, title: "UA123 arriving later", body: "Now arriving at 4:40 PM, 40 min late." },
    ]);
    expect(baselines.arrival).toBe(at("2026-12-01T21:40:00Z"));
  });
});

describe("inbound delay", () => {
  const next = scheduledStatus({ inbound_fa_flight_id: INBOUND_ID });
  const inboundLanding = (estimated: string) =>
    scheduledStatus({
      fa_flight_id: INBOUND_ID,
      ident: "UA456",
      origin: { code: "DEN", city: "Denver" },
      times: { in: { scheduled: "2026-12-01T17:00:00Z", estimated } },
    });

  test("alerts when the inbound plus a 35 minute turn misses departure by ten minutes", () => {
    const { alerts, baselines } = run({ next, inbound: inboundLanding("2026-12-01T17:35:00Z") });
    expect(alerts).toEqual([
      {
        kind: "inbound_delay",
        key: `inbound_delay:${at("2026-12-01T18:10:00Z")}`,
        title: "UA123 inbound plane late",
        body: "Your plane from Denver gets in at 9:35 AM. Expect to leave around 10:10 AM.",
      },
    ]);
    expect(baselines.inboundProjection).toBe(at("2026-12-01T18:10:00Z"));
  });

  test("stays quiet when the turn still fits", () => {
    expect(run({ next, inbound: inboundLanding("2026-12-01T17:30:00Z") }).alerts).toEqual([]);
  });

  test("re-alerts only when the projection moves ten minutes", () => {
    const baselines = { ...NO_BASELINES, inboundProjection: at("2026-12-01T18:10:00Z") };
    expect(run({ next, baselines, inbound: inboundLanding("2026-12-01T17:44:00Z") }).alerts).toEqual([]);
    expect(run({ next, baselines, inbound: inboundLanding("2026-12-01T17:45:00Z") }).alerts).toHaveLength(1);
  });

  test("ignores an inbound for a different aircraft", () => {
    const other = { ...inboundLanding("2026-12-01T19:00:00Z"), fa_flight_id: "UAL789-1-airline-0789" };
    expect(run({ next, inbound: other }).alerts).toEqual([]);
  });

  test("matches an American origin-omitted inbound key against the resolved inbound leg", () => {
    const aaNext = scheduledStatus({
      fa_flight_id: "AA1093:2026-12-11:LGA:DFW",
      ident: "AA1093",
      airline_iata: "AA",
      flight_number: "1093",
      origin: { code: "LGA", city: "New York", timezone: "America/New_York" },
      destination: { code: "DFW", city: "Dallas", timezone: "America/Chicago" },
      inbound_fa_flight_id: "AA1974:2026-12-11::LGA",
      times: {
        out: { scheduled: "2026-12-11T16:00:00Z" },
        in: { scheduled: "2026-12-11T20:00:00Z" },
      },
    });
    const aaInbound = (faFlightId: string) =>
      scheduledStatus({
        fa_flight_id: faFlightId,
        ident: "AA1974",
        airline_iata: "AA",
        flight_number: "1974",
        origin: { code: "BNA", city: "Nashville", timezone: "America/Chicago" },
        destination: { code: "LGA", city: "New York", timezone: "America/New_York" },
        inbound_fa_flight_id: null,
        times: { in: { scheduled: "2026-12-11T15:00:00Z", estimated: "2026-12-11T15:40:00Z" } },
      });

    const { alerts } = run({
      previous: aaNext,
      next: aaNext,
      inbound: aaInbound("AA1974:2026-12-11:BNA:LGA"),
      now: at("2026-12-11T14:00:00Z"),
    });
    expect(alerts).toEqual([
      {
        kind: "inbound_delay",
        key: `inbound_delay:${at("2026-12-11T16:15:00Z")}`,
        title: "AA1093 inbound plane late",
        body: "Your plane from Nashville gets in at 10:40 AM. Expect to leave around 11:15 AM.",
      },
    ]);

    expect(
      run({
        previous: aaNext,
        next: aaNext,
        inbound: aaInbound("AA1975:2026-12-11:BNA:LGA"),
        now: at("2026-12-11T14:00:00Z"),
      }).alerts,
    ).toEqual([]);

    expect(
      run({
        previous: aaNext,
        next: aaNext,
        inbound: aaInbound("AA1974:2026-12-11:DFW:BNA"),
        now: at("2026-12-11T14:00:00Z"),
      }).alerts,
    ).toEqual([]);

    expect(
      run({
        previous: aaNext,
        next: { ...aaNext, inbound_fa_flight_id: null },
        inbound: aaInbound("AA1974:2026-12-11:BNA:LGA"),
        now: at("2026-12-11T14:00:00Z"),
      }).alerts,
    ).toEqual([]);
  });
});

describe("terminal events", () => {
  test("cancellation is the only alert and fires once", () => {
    const next = scheduledStatus({ cancelled: true, origin: { gate: "F99" } });
    expect(run({ next }).alerts).toEqual([
      { kind: "cancelled", key: "cancelled", title: "UA123 cancelled", body: "Your flight from San Francisco to Newark is cancelled. Rebooked? Move it to your new flight." },
    ]);
    expect(run({ previous: next, next }).alerts).toEqual([]);
  });

  test("diversion alerts once", () => {
    const next = scheduledStatus({ diverted: true });
    expect(run({ next }).alerts).toEqual([
      { kind: "diverted", key: "diverted", title: "UA123 diverted", body: "Your flight to Newark is diverting." },
    ]);
    expect(run({ previous: next, next }).alerts).toEqual([]);
  });

  test("landing names the city, gate and baggage claim", () => {
    const flying = scheduledStatus({ times: { out: { actual: "2026-12-01T18:00:00Z" }, off: { actual: "2026-12-01T18:15:00Z" } } });
    const landed = { ...flying, times: { ...flying.times, on: { ...flying.times.on, actual: "2026-12-01T20:40:00Z" } } };
    const { alerts } = run({ previous: flying, next: landed });
    expect(alerts).toContainEqual({
      kind: "landed",
      key: "landed",
      title: "UA123 landed",
      body: "Landed in Newark. Gate C71, baggage claim 4.",
    });
  });

  test("landing copy drops unknown details", () => {
    const flying = scheduledStatus({
      destination: { gate: null, baggage_claim: null },
      times: { out: { actual: "2026-12-01T18:00:00Z" }, off: { actual: "2026-12-01T18:15:00Z" } },
    });
    const landed = { ...flying, times: { ...flying.times, on: { ...flying.times.on, actual: "2026-12-01T20:40:00Z" } } };
    expect(run({ previous: flying, next: landed }).alerts.find((alert) => alert.kind === "landed")?.body).toBe(
      "Landed in Newark.",
    );
  });
});

describe("reminders", () => {
  const status = scheduledStatus();

  test("nothing more than a day out", () => {
    expect(dueReminders(status, at("2026-11-30T17:59:00Z"))).toEqual([]);
  });

  test("check-in opens 24 hours before departure", () => {
    expect(dueReminders(status, at("2026-11-30T18:00:00Z"))).toEqual([
      { kind: "check_in", key: "check_in", title: "UA123 check-in open", body: "Check in for your 10:00 AM flight to Newark." },
    ]);
  });

  test("boarding starts 40 minutes before the projected departure", () => {
    expect(dueReminders(status, at("2026-12-01T17:20:00Z"))).toEqual([
      { kind: "boarding", key: "boarding", title: "UA123 boarding soon", body: "Boarding starts around 9:20 AM at gate F12." },
    ]);
    const delayed = scheduledStatus({ times: { out: { estimated: "2026-12-01T19:00:00Z" } } });
    expect(dueReminders(delayed, at("2026-12-01T17:20:00Z")).map((alert) => alert.kind)).toEqual(["check_in"]);
  });

  test("boarding starts when the airline says, not 40 minutes before departure", () => {
    const published = scheduledStatus({ boarding_time: "2026-12-01T17:05:00Z" });
    expect(dueReminders(published, at("2026-12-01T17:04:00Z")).map((alert) => alert.kind)).toEqual(["check_in"]);
    expect(dueReminders(published, at("2026-12-01T17:05:00Z"))).toEqual([
      { kind: "boarding", key: "boarding", title: "UA123 boarding soon", body: "Boarding starts at 9:05 AM at gate F12." },
    ]);
  });

  test("nothing once departed or cancelled", () => {
    expect(dueReminders(scheduledStatus({ times: { out: { actual: "2026-12-01T17:58:00Z" } } }), at("2026-12-01T17:59:00Z"))).toEqual([]);
    expect(dueReminders(scheduledStatus({ times: { off: { actual: "2026-12-01T17:58:00Z" } } }), at("2026-12-01T17:59:00Z"))).toEqual([]);
    expect(dueReminders(scheduledStatus({ cancelled: true }), at("2026-12-01T17:30:00Z"))).toEqual([]);
    expect(dueReminders(status, at("2026-12-01T18:00:00Z"))).toEqual([]);
  });

  test("runway-only takeoff suppresses departure delay alerts when out.actual is null", () => {
    const delayedBefore = scheduledStatus({ times: { out: { estimated: "2026-12-01T18:30:00Z" } } });
    const airborneRunwayOnly = scheduledStatus({ times: { off: { actual: "2026-12-01T18:40:00Z" } } });
    const { alerts } = run({
      previous: delayedBefore,
      next: airborneRunwayOnly,
      baselines: { departure: at("2026-12-01T18:30:00Z"), arrival: null, inboundProjection: null },
    });
    expect(alerts.filter((alert) => alert.kind === "delay")).toEqual([]);
  });
});

describe("alertPayload", () => {
  test("a cancellation carries the move category; other alerts don't", () => {
    const cancelled = alertPayload("flt_1", { kind: "cancelled", key: "cancelled", title: "t", body: "b" });
    expect(cancelled.aps).toMatchObject({ category: "FLIGHT_CANCELLED", "thread-id": "flt_1" });
    expect(cancelled).toMatchObject({ flight_id: "flt_1", kind: "cancelled" });
    const terminal = alertPayload("flt_1", { kind: "terminal_change", key: "t", title: "t", body: "b" });
    expect("category" in terminal.aps).toBe(false);
  });
});
