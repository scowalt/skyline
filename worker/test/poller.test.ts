import { describe, expect, test } from "bun:test";
import { POLL_BATCH_SIZE } from "../src/poller";
import { at, workerFixture } from "./support/fixtures";
import { ua123, ua456 } from "./support/airline";
import { APPLE_SANDBOX, Harness, pushBody } from "./support/harness";
import type { RecordedRequest } from "./support/network";

const ADDED_AT = "2026-11-30T12:00:00Z";
const TWO_HOURS_OUT = "2026-12-01T16:00:00Z";

interface Tracked {
  harness: Harness;
  flightId: string;
}

async function trackedFlight(options: { apns?: boolean; startToken?: boolean } = {}): Promise<Tracked> {
  const harness = await Harness.create({ now: ADDED_AT, ...(options.apns === undefined ? {} : { apns: options.apns }) });
  harness.setLeg(ua123());
  harness.setLeg(ua456());
  const flight = await harness.addFlight({ seat: "14C" });
  await harness.request("POST", "/v1/devices", {
    device_id: "phone",
    apns_token: "phone-alerts",
    environment: "sandbox",
    ...(options.startToken === false ? {} : { live_activity_start_token: "phone-start" }),
  });
  harness.network.clear();
  harness.relayFetches.length = 0;
  return { harness, flightId: flight.id };
}

interface AlertPush {
  token: string;
  kind: unknown;
  title: unknown;
  body: unknown;
}

function alertPushes(harness: Harness): AlertPush[] {
  return harness
    .pushes()
    .filter((request) => request.headers.get("apns-push-type") === "alert")
    .map((request) => {
      const payload = pushBody(request);
      const aps = payload["aps"] as { alert: { title: string; body: string } };
      return {
        token: request.url.pathname.split("/").pop() ?? "",
        kind: payload["kind"],
        title: aps.alert.title,
        body: aps.alert.body,
      };
    });
}

function activityPushes(harness: Harness): RecordedRequest[] {
  return harness.pushes().filter((request) => request.headers.get("apns-push-type") === "liveactivity");
}

function activityEvent(request: RecordedRequest): unknown {
  return (pushBody(request)["aps"] as { event: unknown }).event;
}

function storedFlight(harness: Harness, id: string) {
  return harness.row<{ next_poll_at: number; archived: number; last_polled_at: number | null }>(
    "SELECT next_poll_at, archived, last_polled_at FROM flights WHERE id = ?",
    id,
  );
}

describe("alerts", () => {
  test("a check-in reminder goes to every device once departure is a day away", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-11-30T18:30:00Z");
    await harness.tick();
    expect(alertPushes(harness)).toEqual([
      {
        token: "phone-alerts",
        kind: "check_in",
        title: "UA123 check-in open",
        body: "Check in for your 10:00 AM flight to Newark.",
      },
    ]);
  });

  test("a gate change alerts nobody; a terminal change alerts with the old and new terminal", async () => {
    const { harness } = await trackedFlight();
    harness.setLeg(ua123({ gateOrigin: "F14", terminalOrigin: "1" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(alertPushes(harness).filter((push) => push.kind === "terminal_change")).toEqual([
      {
        token: "phone-alerts",
        kind: "terminal_change",
        title: "UA123 terminal change",
        body: "Now departing from terminal 1 (was 3).",
      },
    ]);
    expect(alertPushes(harness).some((push) => String(push.title).includes("gate"))).toBe(false);
  });

  test("a 25 minute departure delay alerts with the new time", async () => {
    const { harness } = await trackedFlight();
    harness.setLeg(ua123({ estimatedOut: "2026-12-01T18:25:00Z" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(alertPushes(harness).filter((push) => push.kind === "delay")).toEqual([
      {
        token: "phone-alerts",
        kind: "delay",
        title: "UA123 delayed",
        body: "Now departing at 10:25 AM, 25 min late.",
      },
    ]);
  });

  test("a late inbound plane alerts with the projected departure", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.setLeg(ua456({ estimatedIn: "2026-12-01T17:50:00Z" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(alertPushes(harness).filter((push) => push.kind === "inbound_delay")).toEqual([
      {
        token: "phone-alerts",
        kind: "inbound_delay",
        title: "UA123 inbound plane late",
        body: "Your plane from Denver gets in at 9:50 AM. Expect to leave around 10:25 AM.",
      },
    ]);
    expect(harness.relayFetches.filter((key) => key === "UA456:2026-12-01")).toHaveLength(1);
    expect(harness.row<{ inbound_json: string | null }>("SELECT inbound_json FROM flights WHERE id = ?", flightId)?.inbound_json).toContain(
      "UA456",
    );
  });

  test("a landing alerts with the arrival gate and baggage claim", async () => {
    const { harness } = await trackedFlight();
    harness.setLeg(
      ua123({
        actualOut: "2026-12-01T18:05:00Z",
        actualOff: "2026-12-01T18:20:00Z",
        actualOn: "2026-12-01T20:45:00Z",
        statuses: [["FlightStatus", "LND", "Landed"]],
      }),
    );
    harness.advanceTo("2026-12-01T20:50:00Z");
    await harness.tick();
    expect(alertPushes(harness).filter((push) => push.kind === "landed")).toEqual([
      {
        token: "phone-alerts",
        kind: "landed",
        title: "UA123 landed",
        body: "Landed in Newark. Gate C71, baggage claim 4.",
      },
    ]);
  });

  test("a second tick with the same data sends nothing new", async () => {
    const { harness } = await trackedFlight();
    harness.setLeg(ua123({ gateOrigin: "F14" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    const firstCount = harness.pushes().length;
    expect(firstCount).toBeGreaterThan(0);

    harness.network.clear();
    harness.relayFetches.length = 0;
    harness.advanceTo("2026-12-01T16:05:00Z");
    await harness.tick();
    expect(harness.relayFetches.length).toBeGreaterThan(0);
    expect(harness.pushes()).toEqual([]);
  });

  test("an APNs 410 removes the device", async () => {
    const { harness } = await trackedFlight();
    harness.apnsReplies.set("phone-alerts", { status: 410, reason: "Unregistered" });
    harness.advanceTo("2026-11-30T18:30:00Z");
    await harness.tick();
    expect(alertPushes(harness)).toHaveLength(1);
    expect(harness.row("SELECT id FROM devices WHERE id = 'phone'")).toBeNull();
  });

  test("without APNs secrets alerts are recorded but nothing is pushed", async () => {
    const { harness, flightId } = await trackedFlight({ apns: false });
    harness.setLeg(ua123({ terminalOrigin: "1" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(harness.pushes()).toEqual([]);
    const keys = harness.db.sqlite
      .query<{ alert_key: string }, [string]>("SELECT alert_key FROM sent_alerts WHERE flight_id = ? ORDER BY alert_key")
      .all(flightId)
      .map((row) => row.alert_key);
    expect(keys).toEqual(["check_in", "la_start", "terminal:origin:3>1"]);
  });
});

describe("live activities", () => {
  test("push-to-start goes to the device start token within four hours of departure", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();

    const starts = activityPushes(harness);
    expect(starts).toHaveLength(1);
    const start = starts[0];
    if (start === undefined) throw new Error("expected a push-to-start");
    expect(start.url.host).toBe(APPLE_SANDBOX);
    expect(start.url.pathname).toBe("/3/device/phone-start");
    expect(start.method).toBe("POST");
    expect(start.headers.get("apns-push-type")).toBe("liveactivity");
    expect(start.headers.get("apns-topic")).toBe("com.scowalt.skyline.push-type.liveactivity");
    expect(start.headers.get("apns-priority")).toBe("10");
    expect(start.headers.get("authorization")).toMatch(/^bearer [\w-]+\.[\w-]+\.[\w-]+$/);

    const now = at(TWO_HOURS_OUT);
    expect(pushBody(start)).toEqual({
      aps: {
        timestamp: now,
        event: "start",
        "stale-date": now + 3600,
        "attributes-type": "FlightActivityAttributes",
        attributes: {
          flightID: flightId,
          ident: "UA123",
          originCode: "SFO",
          destinationCode: "EWR",
          originTimezone: "America/Los_Angeles",
          destinationTimezone: "America/New_York",
        },
        alert: { title: "UA123 to EWR", body: "Departs 10:00 AM from SFO, gate F12." },
        "content-state": {
          phase: "scheduled",
          departureGate: "F12",
          departureTerminal: "3",
          arrivalGate: "C71",
          arrivalTerminal: "C",
          baggageClaim: "4",
          seat: "14C",
          scheduledDeparture: at("2026-12-01T18:00:00Z"),
          departure: at("2026-12-01T18:00:00Z"),
          airlineBoarding: null,
          scheduledArrival: at("2026-12-01T21:00:00Z"),
          arrival: at("2026-12-01T21:00:00Z"),
          progress: 0,
          inbound: { phase: "boarding", arrival: at("2026-12-01T17:00:00Z") },
          updatedAt: now,
        },
      },
    });

    harness.network.clear();
    harness.advanceTo("2026-12-01T16:05:00Z");
    await harness.tick();
    expect(activityPushes(harness)).toEqual([]);
  });

  test("no push-to-start once the device registered a per-flight token", async () => {
    const { harness, flightId } = await trackedFlight();
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(activityPushes(harness).map((request) => request.url.pathname)).not.toContain("/3/device/phone-start");
  });

  test("push-to-start goes out three and a half hours before departure", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-12-01T14:30:00Z");
    await harness.tick();
    expect(activityPushes(harness).map((request) => request.url.pathname)).toEqual(["/3/device/phone-start"]);
  });

  test("no push-to-start more than four hours out", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-12-01T13:30:00Z");
    await harness.tick();
    expect(activityPushes(harness)).toEqual([]);
  });

  test("a content change sends an update to the per-flight token", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.setLeg(ua123({ gateOrigin: "F14" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();

    const updates = activityPushes(harness);
    expect(updates.map((request) => request.url.pathname)).toEqual(["/3/device/la-token"]);
    const update = updates[0];
    if (update === undefined) throw new Error("expected an update");
    expect(update.headers.get("apns-topic")).toBe("com.scowalt.skyline.push-type.liveactivity");
    const aps = pushBody(update)["aps"] as { event: string; "content-state": { departureGate: string } };
    expect(aps.event).toBe("update");
    expect(aps["content-state"].departureGate).toBe("F14");
  });

  test("a seat posted while the airline answers is the one the poll pushes", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.setLeg(ua123({ gateOrigin: "F14" }));
    harness.advanceTo(TWO_HOURS_OUT);
    harness.duringLookup = () =>
      harness.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot", seat: "11B" });
    await harness.tick();

    const pushed = activityPushes(harness).map((request) => {
      const aps = pushBody(request)["aps"] as { "content-state": { departureGate: string; seat: string } };
      return [aps["content-state"].departureGate, aps["content-state"].seat];
    });
    expect(pushed).toEqual([["F12", "11B"], ["F14", "11B"]]);
  });

  test("an unchanged status sends no update", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.advanceTo("2026-11-30T18:30:00Z");
    await harness.tick();
    harness.network.clear();
    harness.advanceTo("2026-11-30T19:00:00Z");
    await harness.tick();
    expect(harness.relayFetches).toContain("UA456:2026-12-01");
    expect(activityPushes(harness)).toEqual([]);
  });

  test("archiving after arrival ends the activity and drops its token", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.setLeg(
      ua123({
        actualOut: "2026-12-01T18:05:00Z",
        actualOff: "2026-12-01T18:20:00Z",
        actualOn: "2026-12-01T20:45:00Z",
        actualIn: "2026-12-01T20:55:00Z",
        statuses: [["FlightStatus", "ARR", "Arrived at gate"]],
      }),
    );
    harness.advanceTo("2026-12-01T21:30:00Z");
    await harness.tick();

    const ends = activityPushes(harness);
    expect(ends.map((request) => request.url.pathname)).toEqual(["/3/device/la-token"]);
    const end = ends[0];
    if (end === undefined) throw new Error("expected an end");
    expect(activityEvent(end)).toBe("end");
    expect((pushBody(end)["aps"] as { "dismissal-date": number })["dismissal-date"]).toBe(at("2026-12-01T21:30:00Z") + 3600);
    expect(storedFlight(harness, flightId)?.archived).toBe(1);
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM live_activity_tokens")?.count).toBe(0);

    const listed = await harness.listFlights();
    expect(listed.map((flight) => [flight.id, flight.archived])).toEqual([[flightId, true]]);
  });

  test("a long taxi keeps polling until the airline reports the gate arrival", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    const landed = {
      actualOut: "2026-12-01T18:05:00Z",
      actualOff: "2026-12-01T18:20:00Z",
      actualOn: "2026-12-01T20:17:00Z",
    };
    harness.setLeg(ua123(landed));
    harness.advanceTo("2026-12-01T20:51:00Z");
    await harness.tick();
    expect(storedFlight(harness, flightId)?.archived).toBe(0);

    harness.setLeg(ua123({ ...landed, actualIn: "2026-12-01T20:51:00Z" }));
    harness.advanceTo("2026-12-01T20:56:00Z");
    await harness.tick();
    const [flight] = await harness.listFlights();
    expect(flight?.status?.times.in.actual).toBe("2026-12-01T20:51:00Z");
  });
});

describe("polling", () => {
  test("an airline 503 retries in five minutes", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.relayFailure = 503;
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(storedFlight(harness, flightId)?.next_poll_at).toBe(at(TWO_HOURS_OUT) + 300);
    expect(storedFlight(harness, flightId)?.last_polled_at).toBe(at(ADDED_AT));
  });

  test("a transient failure far ahead of departure backs off to the flight's poll cadence instead of hammering every five minutes", async () => {
    const harness = await Harness.create({ now: "2026-11-25T12:00:00Z" });
    harness.setLeg(ua123());
    const flight = await harness.addFlight();
    harness.relayFailure = 444;
    harness.advanceTo("2026-11-26T12:00:00Z");
    await harness.tick();
    expect(storedFlight(harness, flight.id)?.next_poll_at).toBe(at("2026-11-26T12:00:00Z") + 3600);

    harness.advanceTo("2026-12-01T10:00:00Z");
    await harness.tick();
    expect(storedFlight(harness, flight.id)?.next_poll_at).toBe(at("2026-12-01T10:00:00Z") + 1800);
  });

  test("a slow 200 relay answer stored after the previous tick timed out is consumed on the next tick instead of discarded", async () => {
    const updatedBody = JSON.stringify(workerFixture("delta-flightstats-dl5736.json"));
    const dlHarness = await Harness.create({ now: "2026-12-15T16:00:00Z" });
    dlHarness.schedules.set("DL5736:2026-12-15", JSON.parse(updatedBody.replace('"gate":"A3"', '"gate":"A9"')));
    const dlFlight = await dlHarness.addFlight({ ident: "DL5736", date: "2026-12-15" });
    await dlHarness.request("POST", "/v1/devices", { device_id: "phone", apns_token: "phone-alerts", environment: "sandbox" });
    await dlHarness.request("POST", `/v1/flights/${dlFlight.id}/live-activity`, { device_id: "phone", push_token: "la-token" });
    dlHarness.network.clear();
    dlHarness.relayFetches.length = 0;

    dlHarness.relayDown = true;
    dlHarness.advanceTo("2026-12-15T17:00:00Z");
    await dlHarness.tick();

    dlHarness.advanceTo("2026-12-15T17:02:30Z");
    await dlHarness.request("POST", "/v1/relay/results", {
      results: [{ key: "DL5736:2026-12-15", status: 200, body: updatedBody }],
    });

    dlHarness.advanceTo("2026-12-15T17:05:00Z");
    await dlHarness.tick();

    const [after] = await dlHarness.listFlights();
    expect(after?.status?.origin.gate).toBe("A3");
    expect(dlHarness.relayFetches).toEqual([]);
    const updates = activityPushes(dlHarness);
    expect(updates).toHaveLength(1);
    expect((pushBody(updates[0]!)["aps"] as { "content-state": { departureGate: string } })["content-state"].departureGate).toBe("A3");
  });

  test("a normal poll whose relay answer lands a few seconds after scheduledTime still polls fresh five minutes later", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    harness.db.sqlite.run("UPDATE airline_fetches SET fetched_at = requested_at + 3 WHERE query_key = 'UA123:2026-12-01'");

    harness.relayFetches.length = 0;
    harness.setLeg(ua123({ gateOrigin: "F19" }));
    harness.advanceTo("2026-12-01T16:05:00Z");
    await harness.tick();

    expect(harness.relayFetches).toContain("UA123:2026-12-01");
    const [flight] = await harness.listFlights();
    expect(flight?.id).toBe(flightId);
    expect(flight?.status?.origin.gate).toBe("F19");
  });

  test("a flight on the ground refreshes from the airline without fetching a position", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-11-30T18:30:00Z");
    await harness.tick();
    expect(harness.relayFetches).toContain("UA123:2026-12-01");
    expect(harness.adsbRequests()).toEqual([]);
  });

  test("a failed airline answer is not cached, so the next request asks again", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.relayFailure = 503;
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    harness.relayFailure = null;
    harness.relayFetches.length = 0;
    const response = await harness.request("GET", "/v1/flights/search?ident=UA123&date=2026-12-01");
    expect(response.status).toBe(200);
    expect(harness.relayFetches).toEqual(["UA123:2026-12-01"]);
    expect(storedFlight(harness, flightId)?.next_poll_at).toBe(at(TWO_HOURS_OUT) + 300);
  });

  test("with the relay offline the poll fails and retries in five minutes", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.relayDown = true;
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(harness.relayFetches).toEqual([]);
    expect(storedFlight(harness, flightId)?.next_poll_at).toBe(at(TWO_HOURS_OUT) + 300);
  });

  test("a flight more than three hours out picks up its inbound plane's new times", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-12-01T13:00:00Z");
    await harness.tick();
    expect((await harness.listFlights())[0]?.inbound?.times.in.estimated).toBeNull();

    harness.setLeg(
      ua456({ actualOut: "2026-12-01T14:15:00Z", actualOff: "2026-12-01T14:25:00Z", estimatedIn: "2026-12-01T16:29:00Z" }),
    );
    harness.advanceTo("2026-12-01T14:30:00Z");
    await harness.tick();
    const [flight] = await harness.listFlights();
    expect(flight?.inbound?.times.out.actual).toBe("2026-12-01T14:15:00Z");
    expect(flight?.inbound?.times.in.estimated).toBe("2026-12-01T16:29:00Z");
  });

  test("an airborne flight also fetches its position", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.setLeg(
      ua123({ actualOut: "2026-12-01T18:05:00Z", actualOff: "2026-12-01T18:20:00Z" }),
    );
    harness.advanceTo("2026-12-01T19:10:00Z");
    await harness.tick();
    expect(harness.adsbRequests().map((request) => request.url.pathname)).toEqual(["/v2/reg/N37522"]);
    const [flight] = await harness.listFlights();
    expect(flight?.id).toBe(flightId);
    expect(flight?.status?.position?.altitude_ft).toBe(32000);
  });

  test("a tick polls at most the batch size", async () => {
    const harness = await Harness.create({ now: ADDED_AT });
    for (let number = 1; number <= POLL_BATCH_SIZE + 5; number += 1) {
      await harness.addFlight({ ident: `UA${number}`, force: true });
    }
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    const polled = harness.row<{ count: number }>(
      "SELECT COUNT(*) AS count FROM flights WHERE last_polled_at IS NOT NULL",
    );
    expect(polled?.count).toBe(POLL_BATCH_SIZE);
  });

  test("an American flight with an origin-omitted inbound key fires inbound_delay and keeps stored inbound on transient refresh failure", async () => {
    const americanBody = (flights: Record<string, unknown>[]) => ({ flights });
    const aa1093 = americanBody([
      {
        flightStatus: "On time",
        flightStatusInfo: { canceled: false, diverted: false },
        departureInfo: {
          airportCode: "LGA",
          cityName: "New York",
          terminal: "B",
          gate: "14",
          scheduledDepartureTime: "2026-12-11T11:00:00.000-05:00",
          estimatedDepartureTime: "2026-12-11T11:00:00.000-05:00",
        },
        arrivalInfo: {
          airportCode: "DFW",
          cityName: "Dallas",
          terminal: "A",
          gate: "A20",
          scheduledArrivalTime: "2026-12-11T14:00:00.000-06:00",
          estimatedArrivalTime: "2026-12-11T14:00:00.000-06:00",
        },
        previousFlightInfo: {
          priorLegFlightNumber: "1974",
          priorLegOriginDate: "2026-12-11",
        },
        equipment: { displayName: "Boeing 737-800" },
      },
    ]);
    const aa1974 = (options: { estimatedIn?: string; actualIn?: string | null } = {}) =>
      americanBody([
        {
          flightStatus: "Delayed",
          flightStatusInfo: { canceled: false, diverted: false },
          departureInfo: {
            airportCode: "BNA",
            cityName: "Nashville",
            terminal: "1",
            gate: "C8",
            scheduledDepartureTime: "2026-12-11T08:00:00.000-06:00",
            actualOutTime: "2026-12-11T08:30:00.000-06:00",
            actualOffTime: "2026-12-11T08:45:00.000-06:00",
          },
          arrivalInfo: {
            airportCode: "LGA",
            cityName: "New York",
            terminal: "B",
            gate: "14",
            scheduledArrivalTime: "2026-12-11T10:00:00.000-05:00",
            estimatedArrivalTime: options.estimatedIn ?? "2026-12-11T10:40:00.000-05:00",
            actualInTime: options.actualIn ?? null,
          },
          equipment: { displayName: "Boeing 737-800" },
        },
      ]);

    const harness = await Harness.create({ now: "2026-12-10T12:00:00Z" });
    harness.schedules.set("AA1093:2026-12-11", aa1093);
    harness.schedules.set("AA1974:2026-12-11", aa1974());
    const flight = await harness.addFlight({ ident: "AA1093", date: "2026-12-11" });
    await harness.request("POST", "/v1/devices", {
      device_id: "phone",
      apns_token: "phone-alerts",
      environment: "sandbox",
    });
    harness.network.clear();
    harness.relayFetches.length = 0;

    harness.advanceTo("2026-12-11T14:00:00Z");
    await harness.tick();
    expect(alertPushes(harness).filter((push) => push.kind === "inbound_delay")).toEqual([
      {
        token: "phone-alerts",
        kind: "inbound_delay",
        title: "AA1093 inbound plane late",
        body: "Your plane from Nashville gets in at 10:40 AM. Expect to leave around 11:15 AM.",
      },
    ]);
    const [afterFirstPoll] = await harness.listFlights();
    expect(afterFirstPoll?.id).toBe(flight.id);
    expect(afterFirstPoll?.status?.inbound_fa_flight_id).toBe("AA1974:2026-12-11::LGA");
    expect(afterFirstPoll?.inbound?.fa_flight_id).toBe("AA1974:2026-12-11:BNA:LGA");

    harness.relayFailures.set("AA1974:2026-12-11", 503);
    harness.advanceTo("2026-12-11T14:05:00Z");
    await harness.tick();
    const [afterTransientFailure] = await harness.listFlights();
    expect(afterTransientFailure?.inbound?.fa_flight_id).toBe("AA1974:2026-12-11:BNA:LGA");

    harness.relayFailures.delete("AA1974:2026-12-11");
    harness.schedules.set("AA1974:2026-12-11", aa1974({ actualIn: "2026-12-11T10:35:00.000-05:00" }));
    harness.advanceTo("2026-12-11T15:36:00Z");
    await harness.tick();
    harness.relayFetches.length = 0;
    harness.advanceTo("2026-12-11T15:41:00Z");
    await harness.tick();
    expect(harness.relayFetches).toEqual(["AA1093:2026-12-11"]);
  });

  test("a pre-departure Delta flight resolves its inbound leg from Flightradar24 tail history", async () => {
    const harness = await Harness.create({ now: "2026-12-15T18:00:00Z" });
    harness.rawBodies.set("DL5736:2026-12-15", workerFixture("delta-flightstats-dl5736.json"));
    harness.rawBodies.set("DL5613:2026-12-15", workerFixture("delta-flightstats-dl5613.json"));
    harness.network.onJson(
      "GET",
      /^https:\/\/api\.flightradar24\.com\/common\/v1\/flight\/list\.json\?query=N203JQ&fetchBy=reg&limit=50$/,
      workerFixture("fr24-reg-n203jq.json"),
    );

    const flight = await harness.addFlight({ ident: "DL5736", date: "2026-12-15" });
    await harness.request("POST", "/v1/devices", {
      device_id: "phone",
      apns_token: "phone-alerts",
      environment: "sandbox",
    });
    await harness.request("POST", `/v1/flights/${flight.id}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.relayFetches.length = 0;

    harness.advanceTo("2026-12-15T18:10:00Z");
    await harness.tick();

    const [polled] = await harness.listFlights();
    expect(polled?.id).toBe(flight.id);
    expect(polled?.status?.inbound_fa_flight_id).toBe("DL5613:2026-12-15:BNA:BOS");
    expect(polled?.inbound?.fa_flight_id).toBe("DL5613:2026-12-15:BNA:BOS");
    expect(polled?.inbound?.origin.code).toBe("BNA");
    expect(polled?.inbound?.destination.code).toBe("BOS");

    const updates = activityPushes(harness);
    expect(updates).toHaveLength(1);
    const contentState = (pushBody(updates[0]!)["aps"] as { "content-state": { inbound: unknown } })["content-state"];
    expect(contentState.inbound).toEqual({ phase: "landed", arrival: at("2026-12-15T19:51:00Z") });
  });

  test("a Delta flight preserves its FR24 inbound on transient error for the same tail, drops it on a tail swap, and skips FR24 once departed", async () => {
    const harness = await Harness.create({ now: "2026-12-15T18:00:00Z" });
    const dl5736 = workerFixture("delta-flightstats-dl5736.json");
    const dl5613 = workerFixture("delta-flightstats-dl5613.json");
    harness.rawBodies.set("DL5736:2026-12-15", dl5736);
    harness.rawBodies.set("DL5613:2026-12-15", dl5613);
    harness.network.onJson(
      "GET",
      /^https:\/\/api\.flightradar24\.com\/common\/v1\/flight\/list\.json\?query=N203JQ&fetchBy=reg&limit=50$/,
      workerFixture("fr24-reg-n203jq.json"),
    );

    const flight = await harness.addFlight({ ident: "DL5736", date: "2026-12-15" });
    harness.advanceTo("2026-12-15T18:10:00Z");
    await harness.tick();
    expect((await harness.listFlights())[0]?.status?.inbound_fa_flight_id).toBe("DL5613:2026-12-15:BNA:BOS");

    harness.network.onJson("GET", /^https:\/\/api\.flightradar24\.com\//, { error: "rate limited" }, 429);
    harness.advanceTo("2026-12-15T18:16:00Z");
    await harness.tick();
    const [afterTransientError] = await harness.listFlights();
    expect(afterTransientError?.id).toBe(flight.id);
    expect(afterTransientError?.status?.inbound_fa_flight_id).toBe("DL5613:2026-12-15:BNA:BOS");
    expect(afterTransientError?.inbound?.fa_flight_id).toBe("DL5613:2026-12-15:BNA:BOS");

    const swappedBody = JSON.parse(JSON.stringify(dl5736).replace('"tailNumber":"N203JQ"', '"tailNumber":"N999XX"'));
    harness.rawBodies.set("DL5736:2026-12-15", swappedBody);
    harness.advanceTo("2026-12-15T18:22:00Z");
    await harness.tick();
    const [afterTailSwapError] = await harness.listFlights();
    expect(afterTailSwapError?.status?.registration).toBe("N999XX");
    expect(afterTailSwapError?.status?.inbound_fa_flight_id).toBeNull();
    expect(afterTailSwapError?.inbound).toBeNull();

    const departedBody = JSON.parse(JSON.stringify(dl5736)) as { flightstats_legs: Record<string, unknown>[] };
    const schedule = departedBody.flightstats_legs[0]!["schedule"] as Record<string, unknown>;
    schedule["estimatedActualDepartureTitle"] = "Actual";
    schedule["estimatedActualDepartureRunway"] = false;
    schedule["estimatedActualDepartureUTC"] = "2026-12-15T20:05:00.000Z";
    harness.rawBodies.set("DL5736:2026-12-15", departedBody);
    harness.network.clear();
    harness.advanceTo("2026-12-15T20:06:00Z");
    await harness.tick();
    expect(harness.network.sent("api.flightradar24.com")).toEqual([]);
  });

  test("a late FR24-resolved Delta inbound fires an inbound_delay alert", async () => {
    const harness = await Harness.create({ now: "2026-12-15T18:00:00Z" });
    harness.rawBodies.set("DL5736:2026-12-15", workerFixture("delta-flightstats-dl5736.json"));
    const lateInbound = JSON.parse(JSON.stringify(workerFixture("delta-flightstats-dl5613.json"))) as {
      flightstats_legs: Record<string, unknown>[];
    };
    const inboundLeg = lateInbound.flightstats_legs[0]!;
    (inboundLeg["flightNote"] as Record<string, unknown>)["landed"] = false;
    const inboundSchedule = inboundLeg["schedule"] as Record<string, unknown>;
    inboundSchedule["estimatedActualArrivalTitle"] = "Estimated";
    inboundSchedule["estimatedActualArrivalRunway"] = false;
    inboundSchedule["estimatedActualArrivalUTC"] = "2026-12-15T20:10:00.000Z";
    harness.rawBodies.set("DL5613:2026-12-15", lateInbound);
    harness.network.onJson(
      "GET",
      /^https:\/\/api\.flightradar24\.com\/common\/v1\/flight\/list\.json\?query=N203JQ&fetchBy=reg&limit=50$/,
      workerFixture("fr24-reg-n203jq.json"),
    );

    await harness.addFlight({ ident: "DL5736", date: "2026-12-15" });
    await harness.request("POST", "/v1/devices", {
      device_id: "phone",
      apns_token: "phone-alerts",
      environment: "sandbox",
    });
    harness.network.clear();

    harness.advanceTo("2026-12-15T18:10:00Z");
    await harness.tick();

    expect(alertPushes(harness).filter((push) => push.kind === "inbound_delay")).toEqual([
      {
        token: "phone-alerts",
        kind: "inbound_delay",
        title: "DL5736 inbound plane late",
        body: "Your plane from Nashville gets in at 3:10 PM. Expect to leave around 3:45 PM.",
      },
    ]);
  });
});
