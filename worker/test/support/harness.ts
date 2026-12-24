import type { Context, Env } from "../../src/context";
import { runCronTick } from "../../src/heartbeat";
import { runPollerTick } from "../../src/poller";
import { handleRequest } from "../../src/router";
import type { TrackedFlight } from "../../src/types";
import { D1Shim } from "./d1";
import { unitedBody, type LegSpec } from "./airline";
import { at, workerFixture } from "./fixtures";
import { generateSigningKey } from "./keys";
import { FakeNetwork, jsonResponse, type RecordedRequest } from "./network";

export const API_TOKEN = "test-api-token";
export const FLIGHT_ID = "UA123:2026-12-01:SFO:EWR";
export const INBOUND_ID = "UA456:2026-12-01:DEN:SFO";
export const APPLE_SANDBOX = "api.sandbox.push.apple.com";

interface ApnsReply {
  status: number;
  reason?: string;
}

export class Harness {
  readonly network = new FakeNetwork();
  readonly legs = new Map<string, LegSpec[]>();
  /** United schedule bodies by route key, e.g. `UA785:2026-12-02:ORD:EWR`. */
  readonly schedules = new Map<string, unknown>();
  /** Raw airline responses by query key, e.g. `DL5736:2026-12-15`. */
  readonly rawBodies = new Map<string, unknown>();
  readonly apnsReplies = new Map<string, ApnsReply>();
  readonly relayFetches: string[] = [];
  readonly relayFailures = new Map<string, number>();
  /** Runs once, while the next airline lookup waits for its answer. */
  duringLookup: (() => Promise<unknown>) | null = null;
  relayFailure: number | null = null;
  relayDown = false;
  now: number;

  private constructor(
    readonly db: D1Shim,
    readonly env: Env,
    now: string,
  ) {
    this.now = at(now);
    this.network.onJson("GET", /^https:\/\/api\.adsb\.lol\/v2\//, workerFixture("adsblol-reg-n17438.json"));
    this.network.onJson("GET", /^https:\/\/api\.flightradar24\.com\/common\/v1\/flight\/list\.json\?/, {
      result: { response: { data: [] } },
    });
    this.network.on("POST", /^https:\/\/api(\.sandbox)?\.push\.apple\.com\/3\/device\//, (request) => {
      const token = request.url.pathname.split("/").pop() ?? "";
      const reply = this.apnsReplies.get(token) ?? { status: 200 };
      return reply.reason === undefined ? new Response(null, { status: reply.status }) : jsonResponse({ reason: reply.reason }, reply.status);
    });
  }

  static async create(options: { now: string; apns?: boolean; env?: Partial<Env> }): Promise<Harness> {
    const db = new D1Shim();
    const env: Env = {
      DB: db.asD1(),
      SKYLINE_API_TOKEN: API_TOKEN,
      APNS_BUNDLE_ID: "com.scowalt.skyline",
      ...(options.apns === false
        ? {}
        : { APNS_KEY_ID: "KEY1234567", APNS_TEAM_ID: "TEAM123456", APNS_PRIVATE_KEY: (await generateSigningKey()).pem }),
      ...options.env,
    };
    return new Harness(db, env, options.now);
  }

  setLeg(leg: LegSpec): void {
    const key = `UA${leg.number}:${leg.date}`;
    const others = (this.legs.get(key) ?? []).filter((existing) => existing.origin !== leg.origin);
    this.legs.set(key, [...others, leg]);
  }

  advanceTo(iso: string): void {
    this.now = at(iso);
  }

  context(): Context {
    if (!this.relayDown) {
      this.db.sqlite.run(
        "INSERT INTO relay_heartbeat (id, last_seen) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET last_seen = excluded.last_seen",
        [this.now],
      );
    }
    return { env: this.env, fetch: this.network.fetch, now: this.now, sleep: () => this.serveRelay() };
  }

  private async serveRelay(): Promise<void> {
    const during = this.duringLookup;
    this.duringLookup = null;
    await during?.();
    if (this.relayDown) return;
    const urls = this.db.sqlite.query<{ url: string }, []>("SELECT url FROM url_fetches WHERE fetched_at IS NULL").all();
    for (const { url } of urls) {
      const response = await this.network.fetch(url, {});
      this.db.sqlite.run("UPDATE url_fetches SET fetched_at = ?, http_status = ?, body = ? WHERE url = ?", [
        this.now,
        response.status,
        await response.text(),
        url,
      ]);
    }
    const pending = this.db.sqlite
      .query<{ query_key: string }, []>("SELECT query_key FROM airline_fetches WHERE fetched_at IS NULL")
      .all();
    for (const { query_key: key } of pending) {
      this.relayFetches.push(key);
      const legs = this.legs.get(key);
      const schedule = this.schedules.get(key);
      const rawBody = this.rawBodies.get(key);
      const status =
        this.relayFailures.get(key) ??
        this.relayFailure ??
        (legs === undefined && schedule === undefined && rawBody === undefined ? 404 : 200);
      const body = status !== 200 ? null : JSON.stringify(rawBody ?? schedule ?? unitedBody(legs ?? []));
      this.db.sqlite.run(
        "UPDATE airline_fetches SET fetched_at = ?, http_status = ?, body = CASE ? WHEN 200 THEN ? WHEN 404 THEN NULL ELSE body END WHERE query_key = ?",
        [this.now, status, status, body, key],
      );
    }
  }

  request(method: string, path: string, body?: unknown, token: string | null = API_TOKEN): Promise<Response> {
    const headers = new Headers();
    if (token !== null) headers.set("authorization", `Bearer ${token}`);
    if (body !== undefined) headers.set("content-type", "application/json");
    const init: RequestInit = { method, headers };
    if (body !== undefined) init.body = typeof body === "string" ? body : JSON.stringify(body);
    return handleRequest(new Request(`https://skyline.test${path}`, init), this.context());
  }

  async addFlight(body: Record<string, unknown> = {}): Promise<TrackedFlight> {
    const response = await this.request("POST", "/v1/flights", { ident: "UA123", date: "2026-12-01", source: "scobot", ...body });
    if (response.status !== 201) throw new Error(`addFlight returned ${response.status}: ${await response.text()}`);
    const { flight } = (await response.json()) as { flight: TrackedFlight };
    return flight;
  }

  async listFlights(): Promise<TrackedFlight[]> {
    const response = await this.request("GET", "/v1/flights");
    const { flights } = (await response.json()) as { flights: TrackedFlight[] };
    return flights;
  }

  tick(): Promise<void> {
    return runPollerTick(this.context());
  }

  cron(): Promise<void> {
    return runCronTick(this.context(), "*/5 * * * *");
  }

  pushes(): RecordedRequest[] {
    return this.network.requests.filter((request) => request.url.host.endsWith("push.apple.com"));
  }

  adsbRequests(): RecordedRequest[] {
    return this.network.sent("api.adsb.lol");
  }

  row<T>(sql: string, ...params: (string | number)[]): T | null {
    return this.db.sqlite.query<T, (string | number)[]>(sql).get(...params);
  }
}

export function pushBody(request: RecordedRequest): Record<string, unknown> {
  return JSON.parse(request.body ?? "{}") as Record<string, unknown>;
}
