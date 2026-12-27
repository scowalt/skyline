import { afterAll, beforeEach, describe, expect, test } from "bun:test";
import type { Env } from "../src/context";
import { waitingOutExports } from "../src/d1Export";
import worker from "../src/index";
import { D1Shim, EXPORT_RUNNING } from "./support/d1";
import { API_TOKEN } from "./support/harness";

const ADSB_URL = "https://api.adsb.lol/v2/reg/N17438";

interface Received {
  path: string;
  body: string;
}

const received: Received[] = [];
const outside = Bun.serve({
  hostname: "127.0.0.1",
  port: 0,
  async fetch(request) {
    const url = new URL(request.url);
    received.push({ path: `${url.pathname}${url.search}`, body: await request.text() });
    return new Response("{}");
  },
});
const OUTSIDE_URL = `http://127.0.0.1:${outside.port}`;

afterAll(() => outside.stop(true));
beforeEach(() => {
  received.length = 0;
});

function deployed(db: D1Shim): Env {
  return {
    DB: db.asD1(),
    SKYLINE_API_TOKEN: API_TOKEN,
    ERROR_TRACKING_HOST: OUTSIDE_URL,
    ERROR_TRACKING_KEY: "phc_testprojectkey123",
    ALERTS_URL: OUTSIDE_URL,
    ALERTS_HEARTBEAT_TOKEN: "heartbeat-token-0123456789",
  };
}

function relayRequest(db: D1Shim, method: string, path: string, body?: unknown): Promise<Response> {
  const init: RequestInit = { method, headers: { authorization: `Bearer ${API_TOKEN}` } };
  if (body !== undefined) init.body = JSON.stringify(body);
  const request = new Request(`https://skyline.test${path}`, init) as Parameters<typeof worker.fetch>[0];
  return worker.fetch(request, deployed(db));
}

async function cronTick(db: D1Shim): Promise<void> {
  const running: Promise<unknown>[] = [];
  const controller = { scheduledTime: Date.now(), cron: "*/5 * * * *", noRetry() {} } as ScheduledController;
  const executionContext = { waitUntil: (work: Promise<unknown>) => running.push(work) } as unknown as ExecutionContext;
  worker.scheduled(controller, deployed(db), executionContext);
  await Promise.all(running);
}

function errorReports(): string[] {
  return received
    .filter((request) => request.path === "/i/v0/e/")
    .map((request) => {
      const event = JSON.parse(request.body) as { properties: { $exception_list: { value: string }[] } };
      return event.properties.$exception_list[0]?.value ?? "";
    });
}

function heartbeats(): string[] {
  return received.filter((request) => request.path.startsWith("/heartbeat/")).map((request) => request.path);
}

describe("while D1 exports the database for its daily backup", () => {
  test("the relay's poll is answered once the export ends, with nothing reported", async () => {
    const db = new D1Shim();
    db.exportRefusals = 2;
    const response = await relayRequest(db, "GET", "/v1/relay/requests");
    expect(response.status).toBe(200);
    expect(await response.json()).toEqual({ requests: [], fetches: [] });
    expect(db.refused).toBe(2);
    expect(errorReports()).toEqual([]);
  });

  test("the relay's results are stored once the export ends", async () => {
    const db = new D1Shim();
    db.sqlite.run("INSERT INTO url_fetches (url, requested_at) VALUES (?, ?)", [ADSB_URL, 1]);
    db.exportRefusals = 2;
    const response = await relayRequest(db, "POST", "/v1/relay/results", { fetches: [{ url: ADSB_URL, status: 200, body: "{}" }] });
    expect(response.status).toBe(204);
    expect(db.refused).toBe(2);
    expect(db.sqlite.query<{ http_status: number; body: string }, [string]>("SELECT http_status, body FROM url_fetches WHERE url = ?").get(ADSB_URL)).toEqual({
      http_status: 200,
      body: "{}",
    });
    expect(errorReports()).toEqual([]);
  });

  test("the five-minute poller tick runs once the export ends and sends its heartbeat", async () => {
    const db = new D1Shim();
    db.exportRefusals = 2;
    await cronTick(db);
    expect(db.refused).toBe(2);
    expect(heartbeats()).toEqual(["/heartbeat/skyline/poller?every=15m"]);
    expect(errorReports()).toEqual([]);
  });

  test("an export that outlasts five seconds is reported as before", async () => {
    const db = new D1Shim();
    db.exportRefusals = Number.MAX_SAFE_INTEGER;
    const waits: number[] = [];
    const patient = waitingOutExports(db.asD1(), async (ms) => {
      waits.push(ms);
    });
    await expect(patient.prepare("SELECT 1 AS up").first()).rejects.toThrow(EXPORT_RUNNING);
    expect(waits.reduce((total, ms) => total + ms, 0)).toBe(5_000);
  });
});

describe("a D1 failure that is not an export", () => {
  test("a failed relay heartbeat check reports once and rejects the background tick after the poller beat", async () => {
    const db = new D1Shim();
    db.sqlite.run("ALTER TABLE relay_heartbeat RENAME TO relay_heartbeat_gone");
    await expect(cronTick(db)).rejects.toThrow("no such table: relay_heartbeat");
    expect(heartbeats()).toEqual(["/heartbeat/skyline/poller?every=15m"]);
    expect(errorReports()).toEqual(["Could not check the relay heartbeat"]);
  });

  test("is reported at once", async () => {
    const db = new D1Shim();
    db.sqlite.run("ALTER TABLE relay_heartbeat RENAME TO relay_heartbeat_gone");
    const response = await relayRequest(db, "GET", "/v1/relay/requests");
    expect(response.status).toBe(500);
    expect(errorReports()).toEqual(["no such table: relay_heartbeat"]);
  });
});
