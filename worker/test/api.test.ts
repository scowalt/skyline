import { describe, expect, test } from "bun:test";
import { createRelayedFetch } from "../src/relay";
import { handleRequest } from "../src/router";
import type { TrackedFlight } from "../src/types";
import { ua123, ua456, unitedBody } from "./support/airline";
import { workerFixture } from "./support/fixtures";
import { API_TOKEN, FLIGHT_ID, Harness, pushBody } from "./support/harness";

const NOW = "2026-11-30T12:00:00Z";

async function harnessWithFlight(): Promise<Harness> {
  const harness = await Harness.create({ now: NOW });
  harness.setLeg(ua123());
  return harness;
}

async function errorCode(response: Response): Promise<string> {
  const body = (await response.json()) as { error: string };
  return body.error;
}

describe("auth", () => {
  test("health answers without a token", async () => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("GET", "/health", undefined, null);
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ ok: true, service: "skyline-worker" });
  });

  test.each([
    ["missing", null],
    ["wrong", "not-the-token"],
    ["empty", ""],
  ])("a %s bearer token gets 401", async (_label, token) => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("GET", "/v1/flights", undefined, token);
    expect(response.status).toBe(401);
    expect(await errorCode(response)).toBe("unauthorized");
  });

  test("a non-bearer scheme gets 401", async () => {
    const harness = await Harness.create({ now: NOW });
    const request = new Request("https://skyline.test/v1/flights", { headers: { authorization: `Basic ${API_TOKEN}` } });
    expect((await handleRequest(request, harness.context())).status).toBe(401);
  });

  test("unknown routes are 404 and wrong methods are 405", async () => {
    const harness = await Harness.create({ now: NOW });
    expect((await harness.request("GET", "/v1/nope")).status).toBe(404);
    expect((await harness.request("PUT", "/v1/flights")).status).toBe(405);
  });
});

describe("POST /v1/flights", () => {
  test("resolves the flight from the airline and returns 201", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight({ seat: "12A", confirmation_code: "ABC123" });
    expect(flight.id).toMatch(/^flt_[0-9a-z]+$/);
    expect(flight.ident).toBe("UA123");
    expect(flight.flight_date).toBe("2026-12-01");
    expect(flight.source).toBe("scobot");
    expect(flight.seat).toBe("12A");
    expect(flight.confirmation_code).toBe("ABC123");
    expect(flight.archived).toBe(false);
    expect(flight.status?.fa_flight_id).toBe(FLIGHT_ID);
    expect(flight.status?.origin.code).toBe("SFO");
    expect(flight.status?.origin.latitude).toBeNumber();
    expect(flight.status?.destination.timezone).toBe("America/New_York");
    expect(flight.last_polled_at).toBe(NOW);
  });

  test("adding the same ident and date twice keeps one row, merges details and returns 200", async () => {
    const harness = await harnessWithFlight();
    const first = await harness.addFlight({ seat: "12A" });
    const second = await harness.request("POST", "/v1/flights", {
      ident: "ua 123",
      date: "2026-12-01",
      source: "app",
      notes: "Window please",
    });
    expect(second.status).toBe(200);
    const { flight } = (await second.json()) as { flight: TrackedFlight };
    expect(flight.id).toBe(first.id);
    expect(flight.seat).toBe("12A");
    expect(flight.notes).toBe("Window please");
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM flights")?.count).toBe(1);
  });

  test("a new or cleared seat updates the running Live Activity, and the same seat sends nothing", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight({ seat: "2B" });
    await harness.request("POST", "/v1/devices", { device_id: "phone", apns_token: "aa", environment: "sandbox" });
    await harness.request("POST", `/v1/flights/${flight.id}/live-activity`, { device_id: "phone", push_token: "la" });
    const reseat = async (seat: string | null) => {
      harness.network.clear();
      const response = await harness.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot", seat });
      expect(response.status).toBe(200);
      const pushed = harness.pushes().map((push) => (pushBody(push) as { aps: { event: string; "content-state": { seat: string | null } } }).aps);
      return { seat: (await harness.listFlights())[0]?.seat, pushed: pushed.map((aps) => [aps.event, aps["content-state"].seat]) };
    };

    expect(await reseat("3E")).toEqual({ seat: "3E", pushed: [["update", "3E"]] });
    expect(await reseat("3E")).toEqual({ seat: "3E", pushed: [] });
    expect(await reseat(null)).toEqual({ seat: "3E", pushed: [] });
    expect(await reseat("")).toEqual({ seat: null, pushed: [["update", null]] });
  });

  test("a matching fa_flight_id under another ident reuses the existing row", async () => {
    const harness = await harnessWithFlight();
    const first = await harness.addFlight();
    harness.relayFetches.length = 0;
    const response = await harness.request("POST", "/v1/flights", {
      ident: "UAL123",
      date: "2026-12-01",
      source: "app",
      fa_flight_id: FLIGHT_ID,
    });
    expect(response.status).toBe(200);
    const { flight } = (await response.json()) as { flight: TrackedFlight };
    expect(flight.id).toBe(first.id);
    expect(harness.relayFetches).toHaveLength(0);
  });

  test("an unknown flight is 404 unless forced", async () => {
    const harness = await Harness.create({ now: NOW });
    const missing = await harness.request("POST", "/v1/flights", { ident: "UA999", date: "2026-12-01", source: "scobot" });
    expect(missing.status).toBe(404);
    expect(await errorCode(missing)).toBe("flight_not_found");
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM flights")?.count).toBe(0);

    const forced = await harness.request("POST", "/v1/flights", {
      ident: "UA999",
      date: "2026-12-01",
      source: "scobot",
      seat: "",
      force: true,
    });
    expect(forced.status).toBe(201);
    const { flight } = (await forced.json()) as { flight: TrackedFlight };
    expect(flight.seat).toBeNull();
    expect(flight.status).toBeNull();
    expect(flight.last_polled_at).toBeNull();
  });

  test("forcing through an airline outage stores an unresolved flight", async () => {
    const harness = await Harness.create({ now: NOW });
    harness.relayFailure = 503;
    const unforced = await harness.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot" });
    expect(unforced.status).toBe(502);
    expect(await errorCode(unforced)).toBe("upstream_unavailable");
    const forced = await harness.request("POST", "/v1/flights", {
      ident: "UA123",
      date: "2026-12-01",
      source: "scobot",
      force: true,
    });
    expect(forced.status).toBe(201);
  });

  test("an airline Skyline can't read is 422 unless forced", async () => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("POST", "/v1/flights", { ident: "B6400", date: "2026-12-01", source: "scobot" });
    expect(response.status).toBe(422);
    expect(await errorCode(response)).toBe("unsupported_airline");
    const forced = await harness.request("POST", "/v1/flights", { ident: "B6400", date: "2026-12-01", source: "scobot", force: true });
    expect(forced.status).toBe(201);
  });

  test("with the relay offline and nothing cached, the airline is unavailable", async () => {
    const harness = await Harness.create({ now: NOW });
    harness.relayDown = true;
    const response = await harness.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot" });
    expect(response.status).toBe(502);
    expect(await errorCode(response)).toBe("upstream_unavailable");
  });

  test.each([
    ["bad JSON", "{not json", "Body must be valid JSON."],
    ["an array", [], "Body must be a JSON object."],
    ["a bad ident", { ident: "123", date: "2026-12-01", source: "scobot" }, "ident must look like UA123, UA 123 or UAL123."],
    ["a bad date", { ident: "UA123", date: "12/01/2026", source: "scobot" }, "date must be a calendar date in YYYY-MM-DD form."],
    ["no source", { ident: "UA123", date: "2026-12-01" }, "source is required."],
    ["a non-boolean force", { ident: "UA123", date: "2026-12-01", source: "scobot", force: "yes" }, "force must be a boolean."],
  ])("rejects %s with 400", async (_label, body, message) => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("POST", "/v1/flights", body);
    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ error: "invalid_request", message });
  });
});

describe("GET /v1/flights/search", () => {
  test("returns matches without storing anything", async () => {
    const harness = await harnessWithFlight();
    const response = await harness.request("GET", "/v1/flights/search?ident=UA123&date=2026-12-01");
    expect(response.status).toBe(200);
    const { matches } = (await response.json()) as { matches: { fa_flight_id: string }[] };
    expect(matches.map((match) => match.fa_flight_id)).toEqual([FLIGHT_ID]);
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM flights")?.count).toBe(0);
  });

  test("requires ident and date", async () => {
    const harness = await Harness.create({ now: NOW });
    expect((await harness.request("GET", "/v1/flights/search?ident=UA123")).status).toBe(400);
  });
});

describe("GET /v1/flights", () => {
  test("lists active flights plus archived flights that departed in the last 48 hours", async () => {
    const harness = await harnessWithFlight();
    const upcoming = await harness.addFlight();
    const recent = await harness.addFlight({ ident: "UA200", date: "2026-11-29", force: true });
    const old = await harness.addFlight({ ident: "UA300", date: "2026-11-27", force: true });
    harness.db.sqlite.run("UPDATE flights SET archived = 1 WHERE id IN (?, ?)", [recent.id, old.id]);

    const flights = await harness.listFlights();
    expect(flights.map((flight) => flight.id)).toEqual([recent.id, upcoming.id]);
    expect(flights[0]?.archived).toBe(true);
  });

  test("normalizes stored fractional position fields to integers on read", async () => {
    const harness = await harnessWithFlight();
    const tracked = await harness.addFlight();
    const row = harness.row<{ status_json: string }>("SELECT status_json FROM flights WHERE id = ?", tracked.id);
    if (row === null) throw new Error("expected stored flight");
    const status = JSON.parse(row.status_json) as Record<string, unknown>;
    const statusWithFloats = {
      ...status,
      position: {
        latitude: 35.893616,
        longitude: -125.466156,
        altitude_ft: 32000.6,
        groundspeed_kts: 423.6,
        heading: 44.52,
        timestamp: "2026-12-01T19:10:00Z",
      },
    };
    const inboundWithFloats = {
      ...status,
      fa_flight_id: "UA456:2026-12-01:DEN:SFO",
      ident: "UA456",
      position: {
        latitude: 39.8561,
        longitude: -104.6737,
        altitude_ft: -0.1,
        groundspeed_kts: 309.8,
        heading: 110.6,
        timestamp: "2026-12-01T16:10:00Z",
      },
    };
    harness.db.sqlite.run("UPDATE flights SET status_json = ?, inbound_json = ? WHERE id = ?", [
      JSON.stringify(statusWithFloats),
      JSON.stringify(inboundWithFloats),
      tracked.id,
    ]);

    const [listed] = await harness.listFlights();
    expect(listed?.status?.position).toEqual({
      latitude: 35.893616,
      longitude: -125.466156,
      altitude_ft: 32001,
      groundspeed_kts: 424,
      heading: 45,
      timestamp: "2026-12-01T19:10:00Z",
    });
    expect(listed?.inbound?.position).toEqual({
      latitude: 39.8561,
      longitude: -104.6737,
      altitude_ft: 0,
      groundspeed_kts: 310,
      heading: 111,
      timestamp: "2026-12-01T16:10:00Z",
    });
    expect(Object.is(listed?.inbound?.position?.altitude_ft, 0)).toBe(true);
  });
});

describe("DELETE /v1/flights/:id", () => {
  test("removes the flight with its tokens and alerts, then 404s", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight();
    await harness.request("POST", "/v1/devices", { device_id: "phone", apns_token: "aa", environment: "sandbox" });
    await harness.request("POST", `/v1/flights/${flight.id}/live-activity`, { device_id: "phone", push_token: "la" });
    harness.db.sqlite.run("INSERT INTO sent_alerts (flight_id, alert_key, sent_at) VALUES (?, 'x', 0)", [flight.id]);

    expect((await harness.request("DELETE", `/v1/flights/${flight.id}`)).status).toBe(204);
    expect(await harness.listFlights()).toEqual([]);
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM live_activity_tokens")?.count).toBe(0);
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM sent_alerts")?.count).toBe(0);
    expect((await harness.request("DELETE", `/v1/flights/${flight.id}`)).status).toBe(404);
  });
});

describe("PATCH /v1/flights/:id", () => {
  async function move(harness: Harness, id: string, body: Record<string, unknown>) {
    const response = await harness.request("PATCH", `/v1/flights/${id}`, body);
    return { status: response.status, body: (await response.json()) as { flight: TrackedFlight; error?: string } };
  }

  test("moves a flight to another one under the same ID, keeping booking details and history but not the old seat", async () => {
    const harness = await harnessWithFlight();
    harness.setLeg(ua123({ number: "1659", date: "2026-12-04", origin: "ORD", out: "2026-12-05T00:29:00Z", in: "2026-12-05T02:56:00Z" }));
    const flight = await harness.addFlight({ seat: "28E", confirmation_code: "P0JR71" });
    harness.db.sqlite.run("INSERT INTO sent_alerts (flight_id, alert_key, sent_at) VALUES (?, 'check_in', 0)", [flight.id]);

    const moved = await move(harness, flight.id, { ident: "UA 1659", date: "2026-12-04" });
    expect(moved.status).toBe(200);
    expect(moved.body.flight).toMatchObject({
      id: flight.id,
      ident: "UA1659",
      flight_date: "2026-12-04",
      seat: null,
      confirmation_code: "P0JR71",
      moved_from: [{ ident: "UA123", flight_date: "2026-12-01" }],
    });
    expect(moved.body.flight.status?.origin.code).toBe("ORD");
    expect(await harness.listFlights()).toEqual([moved.body.flight]);
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM sent_alerts")?.count).toBe(0);

    const back = await move(harness, flight.id, { ident: "UA123", date: "2026-12-01" });
    expect(back.body.flight.moved_from).toEqual([
      { ident: "UA123", flight_date: "2026-12-01" },
      { ident: "UA1659", flight_date: "2026-12-04" },
    ]);
  });

  test("ends the old flight's Live Activity and forgets its token", async () => {
    const harness = await harnessWithFlight();
    harness.setLeg(ua456());
    const flight = await harness.addFlight();
    await harness.request("POST", "/v1/devices", { device_id: "phone", apns_token: "aa", environment: "sandbox" });
    await harness.request("POST", `/v1/flights/${flight.id}/live-activity`, { device_id: "phone", push_token: "la" });

    expect((await move(harness, flight.id, { ident: "UA456", date: "2026-12-01" })).status).toBe(200);
    const pushes = harness.pushes();
    expect(pushes.map((push) => push.url.pathname)).toEqual(["/3/device/la"]);
    expect((pushBody(pushes[0]!).aps as { event: string }).event).toBe("end");
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM live_activity_tokens")?.count).toBe(0);
  });

  test("moving to the same flight fetches it from the airline again", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight({ seat: "28E" });
    harness.setLeg(ua123({ gateOrigin: "F9", boarding: "2026-12-01T17:15:00Z" }));
    harness.advanceTo("2026-11-30T12:05:00Z");
    const same = await move(harness, flight.id, { ident: "UA123", date: "2026-12-01" });
    expect(same.status).toBe(200);
    expect(same.body.flight.id).toBe(flight.id);
    expect(same.body.flight.moved_from).toEqual([]);
    expect(same.body.flight.seat).toBe("28E");
    expect(same.body.flight.status?.origin.gate).toBe("F9");
    expect(same.body.flight.status?.boarding_time).toBe("2026-12-01T17:15:00Z");
    expect(same.body.flight.last_polled_at).toBe("2026-11-30T12:05:00Z");
  });

  test("refuses a flight that is already tracked, an unknown flight and an unknown ID", async () => {
    const harness = await harnessWithFlight();
    harness.setLeg(ua456());
    const flight = await harness.addFlight();
    await harness.addFlight({ ident: "UA456" });

    const taken = await move(harness, flight.id, { ident: "UA456", date: "2026-12-01" });
    expect(taken.status).toBe(409);
    expect(taken.body.error).toBe("already_tracked");
    expect((await move(harness, flight.id, { ident: "UA999", date: "2026-12-01" })).body.error).toBe("flight_not_found");
    expect((await move(harness, "flt_missing", { ident: "UA456", date: "2026-12-01" })).status).toBe(404);
    expect((await harness.listFlights()).map((tracked) => tracked.ident).sort()).toEqual(["UA123", "UA456"]);
  });

  test("a United flight too far out for status comes from the schedule along the old route", async () => {
    const harness = await harnessWithFlight();
    harness.setLeg(ua123({ number: "785", date: "2026-12-02", origin: "ORD" }));
    const flight = await harness.addFlight({ ident: "UA785", date: "2026-12-02" });
    harness.schedules.set("UA1659:2026-12-04:ORD:EWR", workerFixture("united-schedule-ua785.json"));

    const moved = await move(harness, flight.id, { ident: "UA1659", date: "2026-12-04", force: true });
    expect(moved.status).toBe(200);
    expect(moved.body.flight.status).toMatchObject({ schedule_only: true, origin: { code: "ORD" }, destination: { code: "EWR" } });
  });

  test("an unpublished flight keeps the old route so a later lookup finds its schedule", async () => {
    const harness = await harnessWithFlight();
    harness.setLeg(ua123({ number: "785", date: "2026-12-02", origin: "ORD" }));
    const flight = await harness.addFlight({ ident: "UA785", date: "2026-12-02" });

    const waiting = await move(harness, flight.id, { ident: "UA1659", date: "2026-12-04", force: true });
    expect(waiting.body.flight.status).toBeNull();

    harness.schedules.set("UA1659:2026-12-04:ORD:EWR", workerFixture("united-schedule-ua785.json"));
    harness.advanceTo("2026-11-30T19:00:00Z");
    const again = await move(harness, flight.id, { ident: "UA1659", date: "2026-12-04", fa_flight_id: "UA1659:2026-12-04:ORD:EWR" });
    expect(again.status).toBe(200);
    expect(again.body.flight.status?.schedule_only).toBe(true);
    expect(again.body.flight.moved_from).toEqual([{ ident: "UA785", flight_date: "2026-12-02" }]);
  });

  test("force keeps an unpublished flight and polls for it", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight();
    const forced = await move(harness, flight.id, { ident: "UA999", date: "2026-12-20", force: true });
    expect(forced.status).toBe(200);
    expect(forced.body.flight).toMatchObject({ ident: "UA999", flight_date: "2026-12-20", status: null, archived: false });
  });
});

describe("POST /v1/flights/:id/refresh", () => {
  test("fetches fresh airline status for the tracked flight without mutating move history or alerts", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight();
    harness.db.sqlite.run("INSERT INTO sent_alerts (flight_id, alert_key, sent_at) VALUES (?, 'check_in', 0)", [flight.id]);
    harness.setLeg(ua123({ gateOrigin: "F19" }));
    harness.advanceTo("2026-11-30T12:05:00Z");

    const response = await harness.request("POST", `/v1/flights/${flight.id}/refresh`);
    expect(response.status).toBe(200);
    const { flight: refreshed } = (await response.json()) as { flight: TrackedFlight };
    expect(refreshed.id).toBe(flight.id);
    expect(refreshed.moved_from).toEqual([]);
    expect(refreshed.status?.origin.gate).toBe("F19");
    expect(refreshed.last_polled_at).toBe("2026-11-30T12:05:00Z");
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM sent_alerts")?.count).toBe(1);
    expect((await harness.request("POST", "/v1/flights/flt_missing/refresh")).status).toBe(404);
  });

  test("keeps a seat posted while the airline answers", async () => {
    const harness = await Harness.create({ now: NOW });
    const flight = await harness.addFlight({ seat: "4D", force: true });
    harness.setLeg(ua123());
    harness.advanceTo("2026-11-30T12:05:00Z");
    harness.duringLookup = () =>
      harness.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot", seat: "11B" });
    expect((await harness.request("POST", `/v1/flights/${flight.id}/refresh`)).status).toBe(200);
    expect((await harness.listFlights())[0]).toMatchObject({ seat: "11B", status: { ident: "UA123" } });
  });
});

describe("POST /v1/devices", () => {
  test("registers and re-registers a device", async () => {
    const harness = await Harness.create({ now: NOW });
    const register = (body: Record<string, unknown>) => harness.request("POST", "/v1/devices", body);
    expect((await register({ device_id: "phone", apns_token: "aa", environment: "sandbox" })).status).toBe(204);
    expect(
      (await register({ device_id: "phone", apns_token: "bb", live_activity_start_token: "start", environment: "production" }))
        .status,
    ).toBe(204);
    expect(harness.row("SELECT apns_token, live_activity_start_token, environment FROM devices WHERE id = 'phone'")).toEqual({
      apns_token: "bb",
      live_activity_start_token: "start",
      environment: "production",
    });
  });

  test("rejects an unknown environment", async () => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("POST", "/v1/devices", { device_id: "phone", apns_token: "aa", environment: "dev" });
    expect(response.status).toBe(400);
  });
});

describe("live activity tokens", () => {
  test("registers, replaces and removes a token for a tracked flight", async () => {
    const harness = await harnessWithFlight();
    const flight = await harness.addFlight();
    await harness.request("POST", "/v1/devices", { device_id: "phone", apns_token: "aa", environment: "sandbox" });
    const path = `/v1/flights/${flight.id}/live-activity`;

    expect((await harness.request("POST", path, { device_id: "phone", push_token: "one" })).status).toBe(204);
    expect((await harness.request("POST", path, { device_id: "phone", push_token: "two" })).status).toBe(204);
    expect(harness.db.sqlite.query("SELECT push_token FROM live_activity_tokens").all()).toEqual([{ push_token: "two" }]);

    expect((await harness.request("DELETE", `${path}?device_id=phone`)).status).toBe(204);
    expect(harness.row<{ count: number }>("SELECT COUNT(*) AS count FROM live_activity_tokens")?.count).toBe(0);
  });

  test("an unknown flight is 404", async () => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("POST", "/v1/flights/flt_missing/live-activity", {
      device_id: "phone",
      push_token: "one",
    });
    expect(response.status).toBe(404);
  });
});

describe("relay", () => {
  test("hands out queued airline requests and stores what the relay fetched", async () => {
    const harness = await Harness.create({ now: NOW });
    harness.relayDown = true;
    await harness.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot" });

    const polled = await harness.request("GET", "/v1/relay/requests?wait=0");
    expect(polled.status).toBe(200);
    expect(await polled.json()).toEqual({
      requests: [
        { key: "UA123:2026-12-01", airline: "UA", flight_number: "123", date: "2026-12-01", origin: null, destination: null },
      ],
      fetches: [],
    });

    const posted = await harness.request("POST", "/v1/relay/results", {
      results: [{ key: "UA123:2026-12-01", status: 200, body: JSON.stringify(unitedBody([ua123()])) }],
    });
    expect(posted.status).toBe(204);
    const search = await harness.request("GET", "/v1/flights/search?ident=UA123&date=2026-12-01");
    const { matches } = (await search.json()) as { matches: { fa_flight_id: string }[] };
    expect(matches.map((match) => match.fa_flight_id)).toEqual([FLIGHT_ID]);
  });

  test("hands out adsb.lol fetches and answers the Worker's request with what the relay fetched", async () => {
    const harness = await Harness.create({ now: NOW });
    harness.relayDown = true;
    const context = harness.context();
    harness.db.sqlite.run("INSERT INTO relay_heartbeat (id, last_seen) VALUES (1, ?)", [harness.now]);
    const url = "https://api.adsb.lol/v2/reg/N34535";
    let relayAnswered = false;
    const relayedFetch = createRelayedFetch(context.env.DB, context.now, async () => {
      if (relayAnswered) return;
      relayAnswered = true;
      const polled = await harness.request("GET", "/v1/relay/requests?wait=0");
      expect(await polled.json()).toEqual({ requests: [], fetches: [{ url }] });
      const posted = await harness.request("POST", "/v1/relay/results", { fetches: [{ url, status: 200, body: '{"ac":[]}' }] });
      expect(posted.status).toBe(204);
    }, { maxAge: 30, waitMs: 10_000 });

    const response = await relayedFetch(url, {});
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ ac: [] });
  });

  test("a fetch the Worker gave up on a minute ago is not handed out", async () => {
    const harness = await Harness.create({ now: NOW });
    harness.relayDown = true;
    harness.db.sqlite.run("INSERT INTO url_fetches (url, requested_at) VALUES (?, ?)", ["https://api.adsb.lol/v2/reg/N1", harness.now - 61]);
    const polled = await harness.request("GET", "/v1/relay/requests?wait=0");
    expect(await polled.json()).toEqual({ requests: [], fetches: [] });
  });

  test("hands out Flightradar24 tail list fetches and answers with what the relay fetched", async () => {
    const harness = await Harness.create({ now: NOW });
    harness.relayDown = true;
    const context = harness.context();
    harness.db.sqlite.run("INSERT INTO relay_heartbeat (id, last_seen) VALUES (1, ?)", [harness.now]);
    const url = "https://api.flightradar24.com/common/v1/flight/list.json?query=N203JQ&fetchBy=reg&limit=50";
    let relayAnswered = false;
    const relayedFetch = createRelayedFetch(
      context.env.DB,
      context.now,
      async () => {
        if (relayAnswered) return;
        relayAnswered = true;
        const polled = await harness.request("GET", "/v1/relay/requests?wait=0");
        expect(await polled.json()).toEqual({ requests: [], fetches: [{ url }] });
        const posted = await harness.request("POST", "/v1/relay/results", {
          fetches: [{ url, status: 200, body: '{"result":{"response":{"data":[]}}}' }],
        });
        expect(posted.status).toBe(204);
      },
      { maxAge: 300, waitMs: 10_000 },
    );

    const response = await relayedFetch(url, {});
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ result: { response: { data: [] } } });
  });

  test("the relay fetches only from allowed origins", async () => {
    const harness = await Harness.create({ now: NOW });
    const context = harness.context();
    const relayedFetch = createRelayedFetch(context.env.DB, context.now, context.sleep, { maxAge: 30, waitMs: 10_000 });
    await expect(relayedFetch("https://example.com/", {})).rejects.toThrow();
    await expect(relayedFetch("https://api.flightradar24.com/common/v1/airport.json?code=BOS", {})).rejects.toThrow();
    expect(harness.row("SELECT url FROM url_fetches")).toBeNull();
  });

  test("rejects malformed results", async () => {
    const harness = await Harness.create({ now: NOW });
    const response = await harness.request("POST", "/v1/relay/results", { results: [{ key: "UA1:2026-12-01", status: "ok" }] });
    expect(response.status).toBe(400);
  });

  test("requires the API token", async () => {
    const harness = await Harness.create({ now: NOW });
    expect((await harness.request("GET", "/v1/relay/requests?wait=0", undefined, null)).status).toBe(401);
  });
});

describe("Southwest via Flightradar24", () => {
  const list = /list\.json\?query=WN2113&fetchBy=flight&limit=50$/;
  const leg = {
    identification: { number: { default: "WN2113" } },
    airport: {
      origin: { code: { iata: "HOU" }, timezone: { offset: -21600 } },
      destination: { code: { iata: "LGA" } },
    },
    time: { scheduled: { departure: 1797795300, arrival: 1797807300 }, estimated: { departure: 1797796080 } },
  };
  const body = (...data: unknown[]) => ({ result: { response: { data } } });

  test("matches the local departure date and keeps runway events separate from gates", async () => {
    const harness = await Harness.create({ now: "2026-12-21T05:00:00Z" });
    const night = {
      ...leg,
      time: { scheduled: { departure: 1797811200, arrival: 1797823200 }, real: { departure: 1797812000, arrival: 1797823000 } },
    };
    harness.network.onJson("GET", list, body(night, { ...night, identification: { number: { default: "WN55" } } }));
    const flight = await harness.addFlight({ ident: "WN2113", date: "2026-12-20" });
    expect(flight.status?.times.off.actual).toBe("2026-12-21T00:13:20Z");
    expect(flight.status?.times.on.actual).toBe("2026-12-21T03:16:40Z");
    expect(flight.status?.times.in).toEqual({ scheduled: "2026-12-21T03:20:00Z", estimated: "2026-12-21T03:26:40Z", actual: null });
    expect(flight.status?.progress_percent).toBe(100);
  });

  test("a late flight reaches the gate a taxi after its expected touchdown", async () => {
    const harness = await Harness.create({ now: "2026-12-20T21:00:00Z" });
    const eta = 1797810180;
    const airborne = {
      ...leg,
      time: { ...leg.time, real: { departure: 1797798000 }, estimated: { arrival: eta }, other: { eta } },
    };
    harness.network.onJson("GET", list, body(airborne));
    const flight = await harness.addFlight({ ident: "WN2113", date: "2026-12-20" });
    expect(flight.status?.times.on.estimated).toBe("2026-12-20T23:43:00Z");
    expect(flight.status?.times.in.estimated).toBe("2026-12-20T23:53:00Z");
  });

  test("polling resolves an imported flight when its date enters the live window", async () => {
    const harness = await Harness.create({ now: "2026-12-10T16:00:00Z" });
    harness.network.onJson("GET", list, body());
    const saved = await harness.addFlight({ ident: "WN2113", date: "2026-12-20", force: true });
    expect(saved.status).toBeNull();
    harness.advanceTo("2026-12-19T16:00:00Z");
    harness.network.onJson("GET", list, body(leg));
    await harness.tick();
    expect(await harness.listFlights()).toMatchObject([
      { id: saved.id, status: { fa_flight_id: "WN2113:2026-12-20:HOU:LGA" } },
    ]);
  });

  test("SWA search and WN import use the same Southwest leg", async () => {
    const harness = await Harness.create({ now: "2026-12-20T16:00:00Z" });
    harness.network.onJson("GET", list, body(leg));
    const search = await harness.request("GET", "/v1/flights/search?ident=SWA2113&date=2026-12-20");
    expect(search.status).toBe(200);
    const { matches } = await search.json() as { matches: TrackedFlight["status"][] };
    expect(matches).toMatchObject([{ ident: "WN2113", ident_icao: "SWA2113", times: { out: { estimated: "2026-12-20T19:48:00Z" } }, fa_flight_id: "WN2113:2026-12-20:HOU:LGA" }]);
    const add = await harness.request("POST", "/v1/flights", { ident: "WN2113", date: "2026-12-20", source: "scobot" });
    expect(add.status).toBe(201);
    expect((await add.json() as { flight: TrackedFlight }).flight.status).toEqual(matches[0]!);
  });

  test("a date Flightradar24 doesn't list yet comes from Southwest's schedule for the route the flight flies", async () => {
    const harness = await Harness.create({ now: "2026-12-20T16:00:00Z" });
    harness.network.onJson("GET", list, body(leg));
    harness.schedules.set("WN2113:2027-01-05:HOU:LGA", workerFixture("southwest-schedule-wn2113.json"));
    const search = await harness.request("GET", "/v1/flights/search?ident=WN2113&date=2027-01-05");
    expect(await search.json()).toMatchObject({
      matches: [
        {
          fa_flight_id: "WN2113:2027-01-05:HOU:LGA",
          schedule_only: true,
          aircraft_type: "Boeing 737-800",
          origin: { code: "HOU" },
          destination: { code: "LGA" },
          times: { out: { scheduled: "2027-01-05T19:35:00Z" }, in: { scheduled: "2027-01-05T22:55:00Z" } },
        },
      ],
    });
  });

  test("a flight saved from the schedule switches to Flightradar24 once its date is listed", async () => {
    const harness = await Harness.create({ now: "2026-12-20T16:00:00Z" });
    harness.network.onJson("GET", list, body(leg));
    harness.schedules.set("WN2113:2027-01-05:HOU:LGA", workerFixture("southwest-schedule-wn2113.json"));
    const saved = await harness.addFlight({ ident: "WN2113", date: "2027-01-05" });
    expect(saved.status).toMatchObject({ fa_flight_id: "WN2113:2027-01-05:HOU:LGA", schedule_only: true });
    harness.advanceTo("2027-01-04T16:00:00Z");
    const listed = { ...leg, time: { scheduled: { departure: 1799177700, arrival: 1799189700 }, estimated: { departure: 1799178000 } } };
    harness.network.onJson("GET", list, body(leg, listed));
    await harness.tick();
    expect(await harness.listFlights()).toMatchObject([
      { id: saved.id, status: { fa_flight_id: "WN2113:2027-01-05:HOU:LGA", schedule_only: false, times: { out: { estimated: "2027-01-05T19:40:00Z" } } } },
    ]);
  });

  test("an unpublished date has no match and a failed lookup is an upstream error", async () => {
    const harness = await Harness.create({ now: "2026-12-20T16:00:00Z" });
    harness.network.onJson("GET", list, body(leg));
    const future = await harness.request("GET", "/v1/flights/search?ident=WN2113&date=2027-02-01");
    expect(await future.json()).toEqual({ matches: [] });
    harness.advanceTo("2026-12-20T16:02:00Z");
    harness.network.onJson("GET", list, {}, 503);
    expect((await harness.request("GET", "/v1/flights/search?ident=WN2113&date=2026-12-20")).status).toBe(502);
  });
});
