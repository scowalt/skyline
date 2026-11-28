import { describe, expect, test } from "bun:test";
import { POLL_BATCH_SIZE } from "../src/poller";
import { at } from "./support/fixtures";
import {
  APPLE_SANDBOX,
  FLIGHT_ID,
  Harness,
  inboundAeroFlight,
  pushBody,
  scheduledAeroFlight,
} from "./support/harness";
import type { RecordedRequest } from "./support/network";

const ADDED_AT = "2026-11-30T12:00:00Z";
const TWO_HOURS_OUT = "2026-12-01T16:00:00Z";

interface Tracked {
  harness: Harness;
  flightId: string;
}

async function trackedFlight(options: { apns?: boolean; startToken?: boolean } = {}): Promise<Tracked> {
  const harness = await Harness.create({ now: ADDED_AT, ...(options.apns === undefined ? {} : { apns: options.apns }) });
  harness.searchResults = [scheduledAeroFlight()];
  harness.setFlight(scheduledAeroFlight());
  harness.setFlight(inboundAeroFlight());
  const flight = await harness.addFlight();
  await harness.request("POST", "/v1/devices", {
    device_id: "phone",
    apns_token: "phone-alerts",
    environment: "sandbox",
    ...(options.startToken === false ? {} : { live_activity_start_token: "phone-start" }),
  });
  harness.network.clear();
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

  test("a gate change two hours out alerts with the old and new gate", async () => {
    const { harness } = await trackedFlight();
    harness.setFlight(scheduledAeroFlight({ gate_origin: "F14" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(alertPushes(harness).filter((push) => push.kind === "gate_change")).toEqual([
      {
        token: "phone-alerts",
        kind: "gate_change",
        title: "UA123 gate change",
        body: "Now departing from gate F14 (was F12).",
      },
    ]);
  });

  test("a 25 minute departure delay alerts with the new time", async () => {
    const { harness } = await trackedFlight();
    harness.setFlight(scheduledAeroFlight({ estimated_out: "2026-12-01T18:25:00Z" }));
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
    harness.setFlight(inboundAeroFlight({ estimated_in: "2026-12-01T17:50:00Z" }));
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
    const inboundFetches = harness.aeroRequests().filter((request) => request.url.pathname.endsWith("/UAL456-1795990000-airline-0456"));
    expect(inboundFetches).toHaveLength(1);
    expect(harness.row<{ inbound_json: string | null }>("SELECT inbound_json FROM flights WHERE id = ?", flightId)?.inbound_json).toContain(
      "UAL456",
    );
  });

  test("a landing alerts with the arrival gate and baggage claim", async () => {
    const { harness } = await trackedFlight();
    harness.setFlight(
      scheduledAeroFlight({
        actual_out: "2026-12-01T18:05:00Z",
        actual_off: "2026-12-01T18:20:00Z",
        actual_on: "2026-12-01T20:45:00Z",
        status: "Landed",
        progress_percent: 100,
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
    harness.setFlight(scheduledAeroFlight({ gate_origin: "F14" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    const firstCount = harness.pushes().length;
    expect(firstCount).toBeGreaterThan(0);

    harness.network.clear();
    harness.advanceTo("2026-12-01T16:05:00Z");
    await harness.tick();
    expect(harness.aeroRequests().length).toBeGreaterThan(0);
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
    harness.setFlight(scheduledAeroFlight({ gate_origin: "F14" }));
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(harness.pushes()).toEqual([]);
    const keys = harness.db.sqlite
      .query<{ alert_key: string }, [string]>("SELECT alert_key FROM sent_alerts WHERE flight_id = ? ORDER BY alert_key")
      .all(flightId)
      .map((row) => row.alert_key);
    expect(keys).toEqual(["check_in", "gate:origin:F12>F14", "la_start"]);
  });
});

describe("live activities", () => {
  test("push-to-start goes to the device start token within three hours of departure", async () => {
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
        attributes: { flightID: flightId, ident: "UA123", originCode: "SFO", destinationCode: "EWR" },
        alert: { title: "UA123 to EWR", body: "Departs 10:00 AM from SFO, gate F12." },
        "content-state": {
          phase: "scheduled",
          departureGate: "F12",
          departureTerminal: "3",
          arrivalGate: "C71",
          arrivalTerminal: "C",
          baggageClaim: "4",
          scheduledDeparture: at("2026-12-01T18:00:00Z"),
          departure: at("2026-12-01T18:00:00Z"),
          scheduledArrival: at("2026-12-01T21:00:00Z"),
          arrival: at("2026-12-01T21:00:00Z"),
          progress: 0,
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

  test("no push-to-start more than three hours out", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-12-01T14:30:00Z");
    await harness.tick();
    expect(activityPushes(harness)).toEqual([]);
  });

  test("a content change sends an update to the per-flight token", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.setFlight(scheduledAeroFlight({ gate_origin: "F14" }));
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

  test("an unchanged status sends no update", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.advanceTo("2026-11-30T18:30:00Z");
    await harness.tick();
    expect(activityPushes(harness)).toEqual([]);
  });

  test("archiving after arrival ends the activity and drops its token", async () => {
    const { harness, flightId } = await trackedFlight({ startToken: false });
    await harness.request("POST", `/v1/flights/${flightId}/live-activity`, { device_id: "phone", push_token: "la-token" });
    harness.network.clear();
    harness.setFlight(
      scheduledAeroFlight({
        actual_out: "2026-12-01T18:05:00Z",
        actual_off: "2026-12-01T18:20:00Z",
        actual_on: "2026-12-01T20:45:00Z",
        actual_in: "2026-12-01T20:55:00Z",
        status: "Arrived / Gate Arrival",
        progress_percent: 100,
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
});

describe("polling", () => {
  test("a FlightAware 503 retries in five minutes", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.aeroFailure = 503;
    harness.advanceTo(TWO_HOURS_OUT);
    await harness.tick();
    expect(storedFlight(harness, flightId)?.next_poll_at).toBe(at(TWO_HOURS_OUT) + 300);
    expect(storedFlight(harness, flightId)?.last_polled_at).toBe(at(ADDED_AT));
  });

  test("a resolved flight refreshes by fa_flight_id and fetches no position on the ground", async () => {
    const { harness } = await trackedFlight();
    harness.advanceTo("2026-11-30T18:30:00Z");
    await harness.tick();
    const paths = harness.aeroRequests().map((request) => request.url.pathname);
    expect(paths).toContain(`/aeroapi/flights/${FLIGHT_ID}`);
    expect(paths.some((path) => path.endsWith("/position"))).toBe(false);
  });

  test("an airborne flight also fetches its position", async () => {
    const { harness, flightId } = await trackedFlight();
    harness.setFlight(
      scheduledAeroFlight({ actual_out: "2026-12-01T18:05:00Z", actual_off: "2026-12-01T18:20:00Z", progress_percent: 42 }),
    );
    harness.advanceTo("2026-12-01T19:10:00Z");
    await harness.tick();
    expect(harness.aeroRequests().some((request) => request.url.pathname === `/aeroapi/flights/${FLIGHT_ID}/position`)).toBe(true);
    const [flight] = await harness.listFlights();
    expect(flight?.id).toBe(flightId);
    expect(flight?.status?.position?.altitude_ft).toBe(36000);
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
});
