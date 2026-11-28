import type { Context, Env } from "../../src/context";
import { runPollerTick } from "../../src/poller";
import { handleRequest } from "../../src/router";
import type { TrackedFlight } from "../../src/types";
import { D1Shim } from "./d1";
import { aeroFlight, at, workerFixture, type AeroFlight } from "./fixtures";
import { generateSigningKey } from "./keys";
import { FakeNetwork, jsonResponse, type RecordedRequest } from "./network";

export const API_TOKEN = "test-api-token";
export const FLIGHT_ID = "UAL123-1796000000-airline-0123";
export const INBOUND_ID = "UAL456-1795990000-airline-0456";
export const APPLE_SANDBOX = "api.sandbox.push.apple.com";

const SCHEDULED_FIELDS = {
  estimated_out: null,
  actual_out: null,
  estimated_off: null,
  actual_off: null,
  estimated_on: null,
  actual_on: null,
  estimated_in: null,
  actual_in: null,
  progress_percent: 0,
  status: "Scheduled",
};

export function scheduledAeroFlight(overrides: AeroFlight = {}): AeroFlight {
  return { ...aeroFlight(), ...SCHEDULED_FIELDS, ...overrides };
}

export function inboundAeroFlight(overrides: AeroFlight = {}): AeroFlight {
  return {
    ...aeroFlight(),
    ...SCHEDULED_FIELDS,
    ident: "UAL456",
    ident_iata: "UA456",
    ident_icao: "UAL456",
    flight_number: "456",
    fa_flight_id: INBOUND_ID,
    inbound_fa_flight_id: null,
    origin: { code: "KDEN", code_icao: "KDEN", code_iata: "DEN", timezone: "America/Denver", name: "Denver Intl", city: "Denver" },
    destination: { code: "KSFO", code_icao: "KSFO", code_iata: "SFO", timezone: "America/Los_Angeles", name: "San Francisco Int'l", city: "San Francisco" },
    scheduled_out: "2026-12-01T14:30:00Z",
    scheduled_off: "2026-12-01T14:45:00Z",
    scheduled_on: "2026-12-01T16:45:00Z",
    scheduled_in: "2026-12-01T17:00:00Z",
    gate_origin: "B20",
    gate_destination: "F12",
    terminal_destination: "3",
    baggage_claim: null,
    ...overrides,
  };
}

const DENVER = {
  code_icao: "KDEN",
  code_iata: "DEN",
  name: "Denver Intl",
  city: "Denver",
  timezone: "America/Denver",
  latitude: 39.8617,
  longitude: -104.6731,
};

interface ApnsReply {
  status: number;
  reason?: string;
}

export class Harness {
  readonly network = new FakeNetwork();
  readonly flights = new Map<string, AeroFlight>();
  readonly apnsReplies = new Map<string, ApnsReply>();
  searchResults: AeroFlight[] = [];
  aeroFailure: number | null = null;
  now: number;

  private constructor(
    readonly db: D1Shim,
    readonly env: Env,
    now: string,
  ) {
    this.now = at(now);
    this.network.on("GET", /^https:\/\/aeroapi\.flightaware\.com\//, (request) => this.aeroapi(request));
    this.network.on("POST", /^https:\/\/api(\.sandbox)?\.push\.apple\.com\/3\/device\//, (request) => {
      const token = request.url.pathname.split("/").pop() ?? "";
      const reply = this.apnsReplies.get(token) ?? { status: 200 };
      return reply.reason === undefined ? new Response(null, { status: reply.status }) : jsonResponse({ reason: reply.reason }, reply.status);
    });
  }

  static async create(options: { now: string; apns?: boolean }): Promise<Harness> {
    const db = new D1Shim();
    const env: Env = {
      DB: db.asD1(),
      SKYLINE_API_TOKEN: API_TOKEN,
      FLIGHTAWARE_API_KEY: "aero-key",
      APNS_BUNDLE_ID: "com.scowalt.skyline",
      ...(options.apns === false
        ? {}
        : { APNS_KEY_ID: "KEY1234567", APNS_TEAM_ID: "TEAM123456", APNS_PRIVATE_KEY: (await generateSigningKey()).pem }),
    };
    return new Harness(db, env, options.now);
  }

  setFlight(flight: AeroFlight): void {
    const id = flight["fa_flight_id"];
    if (typeof id !== "string") throw new Error("AeroAPI fixture flight needs an fa_flight_id");
    this.flights.set(id, flight);
  }

  advanceTo(iso: string): void {
    this.now = at(iso);
  }

  context(): Context {
    return { env: this.env, fetch: this.network.fetch, now: this.now };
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

  pushes(): RecordedRequest[] {
    return this.network.requests.filter((request) => request.url.host.endsWith("push.apple.com"));
  }

  aeroRequests(): RecordedRequest[] {
    return this.network.sent("aeroapi.flightaware.com");
  }

  row<T>(sql: string, ...params: (string | number)[]): T | null {
    return this.db.sqlite.query<T, (string | number)[]>(sql).get(...params);
  }

  private aeroapi(request: RecordedRequest): Response {
    if (this.aeroFailure !== null) return jsonResponse({ title: "unavailable" }, this.aeroFailure);
    const path = request.url.pathname.replace(/^\/aeroapi/, "");
    const airport = /^\/airports\/(\w+)$/.exec(path)?.[1];
    if (airport === "KSFO") return jsonResponse(workerFixture("aeroapi-airport-ksfo.json"));
    if (airport === "KEWR") return jsonResponse(workerFixture("aeroapi-airport-kewr.json"));
    if (airport === "KDEN") return jsonResponse(DENVER);
    if (airport !== undefined) return jsonResponse({ title: "not found" }, 404);
    if (/^\/schedules\//.test(path)) return jsonResponse(workerFixture("aeroapi-schedules-ua123.json"));
    const position = /^\/flights\/([^/]+)\/position$/.exec(path)?.[1];
    if (position !== undefined) return jsonResponse(workerFixture("aeroapi-position.json"));
    const ident = decodeURIComponent(/^\/flights\/([^/]+)$/.exec(path)?.[1] ?? "");
    const flight = this.flights.get(ident);
    if (flight !== undefined) return jsonResponse({ flights: [flight], links: null, num_pages: 1 });
    if (/^[A-Z0-9]{2,3}\d+$/.test(ident)) return jsonResponse({ flights: this.searchResults, links: null, num_pages: 1 });
    return jsonResponse({ title: "not found" }, 404);
  }
}

export function pushBody(request: RecordedRequest): Record<string, unknown> {
  return JSON.parse(request.body ?? "{}") as Record<string, unknown>;
}
