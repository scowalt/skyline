import { describe, expect, spyOn, test } from "bun:test";
import type { Env } from "../src/context";
import { reportError } from "../src/errorTracking";
import { handleRequest } from "../src/router";
import { ua123 } from "./support/airline";
import { API_TOKEN, Harness } from "./support/harness";
import type { RecordedRequest } from "./support/network";

const NOW = "2026-11-30T12:00:00Z";
const ALERTS_URL = "https://alerts.test";
const HEARTBEAT_TOKEN = "heartbeat-token-0123456789";
const POSTHOG_HOST = "https://posthog.test";
const POSTHOG_KEY = "phc_testprojectkey123";

const ALERTING: Partial<Env> = {
  ALERTS_URL,
  ALERTS_HEARTBEAT_TOKEN: HEARTBEAT_TOKEN,
  ERROR_TRACKING_HOST: POSTHOG_HOST,
  ERROR_TRACKING_KEY: POSTHOG_KEY,
};

async function alertingHarness(env: Partial<Env> = ALERTING): Promise<Harness> {
  const harness = await Harness.create({ now: NOW, env });
  harness.network.on("POST", /^https:\/\/alerts\.test\/heartbeat\//, () => new Response("{}", { status: 200 }));
  harness.network.on("POST", /^https:\/\/posthog\.test\/i\/v0\/e\/$/, () => new Response("{}", { status: 200 }));
  return harness;
}

function heartbeats(harness: Harness): { url: string; authorization: string | null }[] {
  return harness.network
    .sent("alerts.test")
    .map((request) => ({ url: request.url.href, authorization: request.headers.get("authorization") }));
}

interface ExceptionEvent {
  api_key: string;
  event: string;
  distinct_id: string;
  properties: {
    $lib: string;
    handler: string;
    transaction: string;
    failure?: string;
    $exception_list: { type: string; value: string; mechanism: { type: string; handled: boolean; synthetic: boolean } }[];
  };
}

function exceptions(harness: Harness): ExceptionEvent[] {
  return harness.network.sent("posthog.test").map((request: RecordedRequest) => JSON.parse(request.body ?? "{}") as ExceptionEvent);
}

function breakFlightsTable(harness: Harness): void {
  harness.db.sqlite.run("ALTER TABLE flights RENAME TO flights_gone");
}

describe("poller and relay heartbeats", () => {
  test("a good tick beats the poller and, with the relay polling, the relay", async () => {
    const harness = await alertingHarness();
    await harness.cron();
    expect(heartbeats(harness)).toEqual([
      { url: `${ALERTS_URL}/heartbeat/skyline/poller?every=15m`, authorization: `Bearer ${HEARTBEAT_TOKEN}` },
      { url: `${ALERTS_URL}/heartbeat/skyline/relay?every=30m`, authorization: `Bearer ${HEARTBEAT_TOKEN}` },
    ]);
  });

  test("a relay that stopped polling gets no heartbeat, so the router raises its silence", async () => {
    const harness = await alertingHarness();
    harness.context();
    harness.relayDown = true;
    harness.advanceTo("2026-11-30T12:04:00Z");
    await harness.cron();
    expect(heartbeats(harness).map((beat) => beat.url)).toEqual([`${ALERTS_URL}/heartbeat/skyline/poller?every=15m`]);
  });

  test("a tick that fails sends no heartbeat and reports the error", async () => {
    const harness = await alertingHarness();
    breakFlightsTable(harness);
    await expect(harness.cron()).rejects.toThrow();
    expect(heartbeats(harness)).toEqual([]);
    const [event] = exceptions(harness);
    expect(event?.properties.handler).toBe("scheduled");
    expect(event?.properties.transaction).toBe("cron */5 * * * *");
    expect(event?.properties.$exception_list[0]?.mechanism).toEqual({ type: "scheduled", handled: false, synthetic: false });
  });

  test("without a heartbeat token the tick sends nothing to the router", async () => {
    const harness = await alertingHarness({ ALERTS_URL });
    await harness.cron();
    expect(heartbeats(harness)).toEqual([]);
  });

  test("a router that refuses the heartbeat does not fail the tick", async () => {
    const harness = await alertingHarness();
    harness.network.on("POST", /^https:\/\/alerts\.test\//, () => new Response("{}", { status: 503 }));
    await harness.cron();
    expect(heartbeats(harness)).toHaveLength(2);
  });
});

describe("handled failures", () => {
  test("a per-flight database failure reports once without changing deferrals or heartbeats", async () => {
    const harness = await alertingHarness();
    const flight = await harness.addFlight({ force: true, notes: "private notes" });
    harness.advanceTo("2026-11-30T12:30:00Z");
    const prepare = harness.db.prepare.bind(harness.db);
    spyOn(harness.db, "prepare").mockImplementation((sql) => {
      if (sql.includes("FROM airline_fetches")) throw new Error(`D1_ERROR: connection lost for ${flight.id} UA123`);
      return prepare(sql);
    });
    await harness.cron();
    const rows = harness.db.sqlite.query("SELECT next_poll_at FROM flights").all();
    expect(rows).toEqual([{ next_poll_at: harness.now + 1800 }]);
    expect(heartbeats(harness)).toHaveLength(2);
    const reports = exceptions(harness);
    expect(reports).toHaveLength(1);
    expect(reports[0]?.properties.failure).toBe("database");
    expect(reports[0]?.properties.$exception_list).toEqual([
      {
        type: "FlightPollFailed",
        value: "Could not poll a flight; deferred for 30 minutes",
        mechanism: { type: "scheduled", handled: true, synthetic: true },
      },
    ]);
    expect(reports[0]?.properties.$lib).toBe("skyline-worker");
    expect(reports[0]?.event).toBe("$exception");
    for (const value of [flight.id, "UA123", "private notes", "connection lost", "2026-12-01", API_TOKEN, HEARTBEAT_TOKEN]) {
      expect(JSON.stringify(reports)).not.toContain(value);
    }
    harness.db.sqlite.run("UPDATE flights SET next_poll_at = ?", [harness.now]);
    await harness.cron();
    expect(exceptions(harness)).toHaveLength(1);
  });

  test("an offline relay and a forced unsupported flight keep their normal retries without reporting", async () => {
    const harness = await alertingHarness();
    harness.setLeg(ua123());
    await harness.addFlight();
    await harness.addFlight({ ident: "B6400", force: true });
    harness.relayDown = true;
    harness.advanceTo("2026-12-01T16:00:00Z");
    await harness.cron();
    expect(harness.db.sqlite.query("SELECT next_poll_at FROM flights ORDER BY ident").all()).toEqual([
      { next_poll_at: harness.now + 1800 },
      { next_poll_at: harness.now + 300 },
    ]);
    expect(heartbeats(harness)).toHaveLength(1);
    expect(exceptions(harness)).toEqual([]);
  });

  test("search and refresh still return 502 when reporting is disabled or fails, without leaking either URL", async () => {
    const harness = await alertingHarness({});
    harness.setLeg(ua123());
    const { id } = await harness.addFlight();
    harness.relayDown = true;
    harness.advanceTo("2026-11-30T13:00:00Z");
    const path = "/v1/flights/search?ident=UA123&date=2026-12-01&extra=private";
    const search = () => harness.request("GET", path);
    expect((await search()).status).toBe(502);
    expect(exceptions(harness)).toEqual([]);
    Object.assign(harness.env, ALERTING);
    const delivery = Promise.withResolvers<Response>();
    harness.network.on("POST", /^https:\/\/posthog\.test\//, () => delivery.promise);
    const pending: Promise<unknown>[] = [];
    const request = new Request(`https://skyline.test${path}`, {
      headers: { authorization: `Bearer ${API_TOKEN}` },
    });
    const response = await handleRequest(request, { ...harness.context(), waitUntil: (work) => pending.push(work) });
    expect(response.status).toBe(502);
    expect(await response.json()).toEqual({ error: "upstream_unavailable", message: "The airline did not answer. Try again shortly." });
    expect(pending).toHaveLength(1);
    delivery.reject(new Error("offline"));
    await Promise.all(pending);
    expect((await search()).status).toBe(502);
    expect(exceptions(harness)).toHaveLength(1);
    harness.advanceTo("2026-11-30T13:15:00Z");
    expect((await harness.request("POST", `/v1/flights/${id}/refresh`)).status).toBe(502);
    const reports = exceptions(harness);
    expect(reports).toHaveLength(2);
    for (const report of reports) {
      expect(report.properties.$exception_list[0]?.type).toBe("FlightLookupUnavailable");
      expect(report.properties.$exception_list[0]?.mechanism.handled).toBe(true);
      expect(report.properties.handler).toBe("fetch");
      expect(report.properties.$lib).toBe("skyline-worker");
    }
    for (const value of [id, "UA123", "private", "2026-12-01", API_TOKEN, "skyline.test", "/v1/", "authorization"]) {
      expect(JSON.stringify(reports)).not.toContain(value);
    }
  });
});

describe("error tracking", () => {
  test("a request that fails unexpectedly still answers 500 and sends a $exception event", async () => {
    const harness = await alertingHarness();
    breakFlightsTable(harness);
    const response = await harness.request("GET", "/v1/flights?secret=abc");
    expect(response.status).toBe(500);
    expect(await response.json()).toEqual({ error: "internal_error" });
    const [event] = exceptions(harness);
    expect(event?.api_key).toBe(POSTHOG_KEY);
    expect(event?.event).toBe("$exception");
    expect(event?.distinct_id).toBe("skyline-worker");
    expect(event?.properties.$lib).toBe("skyline-worker");
    expect(event?.properties.handler).toBe("fetch");
    expect(event?.properties.transaction).toBe("GET /v1/flights");
    expect(event?.properties.$exception_list[0]?.value).toContain("flights");
  });

  test("expected answers such as 401 and 404 send nothing", async () => {
    const harness = await alertingHarness();
    await harness.request("GET", "/v1/flights", undefined, "wrong-token");
    await harness.request("GET", "/v1/nope");
    expect(exceptions(harness)).toEqual([]);
  });

  test("reports never carry the API token, the heartbeat token, a bearer header, an APNs token or a URL query", async () => {
    const harness = await alertingHarness();
    const deviceToken = "a".repeat(64);
    const failure = new Error(
      `relay said Authorization: Bearer ${API_TOKEN} for ${HEARTBEAT_TOKEN} at https://u:p@x.test/3/device/${deviceToken}?b=c`,
    );
    await reportError(harness.context(), { kind: "fetch", method: "GET", url: "https://skyline.test/v1/flights?token=abc" }, failure);
    const body = harness.network.sent("posthog.test")[0]?.body ?? "";
    for (const secret of [API_TOKEN, HEARTBEAT_TOKEN, deviceToken, "u:p@", "b=c", "token=abc"]) expect(body).not.toContain(secret);
    expect(body).toContain("[REDACTED]");
  });

  test("without ERROR_TRACKING_KEY a failing request reports nothing", async () => {
    const harness = await alertingHarness({ ERROR_TRACKING_HOST: POSTHOG_HOST });
    breakFlightsTable(harness);
    expect((await harness.request("GET", "/v1/flights")).status).toBe(500);
    expect(exceptions(harness)).toEqual([]);
  });

  test("a PostHog outage does not change the 500 answer", async () => {
    const harness = await alertingHarness();
    harness.network.on("POST", /^https:\/\/posthog\.test\//, () => {
      throw new Error("connection refused");
    });
    breakFlightsTable(harness);
    expect((await harness.request("GET", "/v1/flights")).status).toBe(500);
  });
});
