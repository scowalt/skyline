import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { reportIncident } from "./reporting";

const WORKER_URL = process.env.SKYLINE_WORKER_URL ?? "https://skyline-worker.scowalt.workers.dev";
const API_TOKEN = process.env.SKYLINE_API_TOKEN ?? "";
const LONG_POLL_SECONDS = 20;
const ERROR_BACKOFF_MS = 15_000;
const UNITED_TOKEN_TTL_MS = 50 * 60 * 1000;

const BROWSER_HEADERS = {
  "user-agent":
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
  "accept-language": "en-US,en;q=0.9",
  "accept-encoding": "gzip, deflate, br",
  accept: "application/json",
};

interface RelayRequest {
  key: string;
  airline: string;
  flight_number: string;
  date: string;
  origin: string | null;
  destination: string | null;
}

interface RelayResult {
  key: string;
  status: number;
  body: string;
}

const ADSB_FETCH_ORIGIN = "https://api.adsb.lol/";
/** Origins the relay fetches arbitrary URLs from. Matches `RELAY_FETCH_ORIGINS` in src/relay.ts. */
const FETCH_ORIGINS = [
  ADSB_FETCH_ORIGIN,
  "https://api.flightradar24.com/common/v1/flight/list.json?",
] as const;

export function isAllowedFetchUrl(url: string): boolean {
  return FETCH_ORIGINS.some((origin) => url.startsWith(origin));
}

interface UrlFetch {
  url: string;
}

const AIRLINE_TIMEOUT_SECONDS = 20;
const STATUS_MARKER = "\n__skyline_status__";

interface Fetched {
  status: number;
  body: string;
}

async function curl(url: string, options: { headers?: Record<string, string>; body?: string } = {}): Promise<Fetched> {
  const headers = Object.entries({ ...BROWSER_HEADERS, ...options.headers }).flatMap(([name, value]) => ["-H", `${name}: ${value}`]);
  const body = options.body === undefined ? [] : ["--data-binary", options.body];
  const process = Bun.spawn(
    ["curl", "-sS", "--compressed", "-m", String(AIRLINE_TIMEOUT_SECONDS), "-w", `${STATUS_MARKER}%{http_code}`, ...headers, ...body, url],
    { stdout: "pipe", stderr: "pipe" },
  );
  const [output, errors, exitCode] = await Promise.all([new Response(process.stdout).text(), new Response(process.stderr).text(), process.exited]);
  if (exitCode !== 0) throw new Error(`curl ${url} exited ${exitCode}: ${errors.trim()}`);
  const split = output.lastIndexOf(STATUS_MARKER);
  return { status: Number(output.slice(split + STATUS_MARKER.length)), body: output.slice(0, split) };
}

let unitedToken: { value: string; expires: number } | null = null;

async function unitedAuth(): Promise<string> {
  if (unitedToken !== null && Date.now() < unitedToken.expires) return unitedToken.value;
  const response = await curl("https://www.united.com/api/auth/anonymous-token");
  const value = (JSON.parse(response.body) as { data?: { token?: { hash?: string } } }).data?.token?.hash;
  if (response.status !== 200 || value === undefined) throw new Error(`United token request returned ${response.status}`);
  unitedToken = { value, expires: Date.now() + UNITED_TOKEN_TTL_MS };
  return value;
}

async function united(request: RelayRequest): Promise<Fetched> {
  const url = `https://www.united.com/api/flightstatus/status/${request.flight_number}/${request.date}?carrierCode=UA`;
  const response = await curl(url, { headers: { "x-authorization-api": `bearer ${await unitedAuth()}` } });
  if (response.status === 401 || response.status === 403) unitedToken = null;
  return response;
}

function american(request: RelayRequest): Promise<Fetched> {
  return curl("https://www.aa.com/flightinfo/v1.2/", {
    headers: { "content-type": "application/json", "client-details": "aa-ct-aacom/flifoui" },
    body: JSON.stringify([
      { airlineCode: "AA", flightNumber: request.flight_number, fltOrgDate: request.date, orgAirportCode: "", destAirportCode: "" },
    ]),
  });
}

const STEALTHFOX = process.env.STEALTHFOX ?? `${process.env.HOME}/.local/bin/stealthfox`;
const DELTA_SCRIPT = new URL("./delta.py", import.meta.url).pathname;
const UNITED_SCHEDULE_SCRIPT = new URL("./united_schedule.py", import.meta.url).pathname;
const SOUTHWEST_SCHEDULE_SCRIPT = new URL("./southwest_schedule.py", import.meta.url).pathname;
const BROWSER_TIMEOUT_MS = 120_000;
const DELTA_SPACING_MS = 60_000;
let browserQueue: Promise<unknown> = Promise.resolve();
let deltaLast = 0;

function serialized<T>(task: () => Promise<T>): Promise<T> {
  const result = browserQueue.then(task);
  browserQueue = result.catch(() => undefined);
  return result;
}

async function stealthfox(script: string, args: string[]): Promise<Fetched> {
  const profile = mkdtempSync(join(tmpdir(), "skyline-browser-"));
  try {
    const process = Bun.spawn([STEALTHFOX, "run", "--profile", profile, script, ...args], { stdout: "pipe", stderr: "ignore" });
    const timer = setTimeout(() => process.kill(), BROWSER_TIMEOUT_MS);
    const output = await new Response(process.stdout).text();
    await process.exited;
    clearTimeout(timer);
    const line = output.trim().split("\n").at(-1) ?? "";
    if (!line.startsWith("{")) throw new Error(`stealthfox exited ${process.exitCode} without a result`);
    return JSON.parse(line) as Fetched;
  } finally {
    rmSync(profile, { recursive: true, force: true });
  }
}

export interface FlightStatsLegRef {
  year: string;
  month: string;
  day: string;
  flightId: string;
}

export function flightStatsLegRefs(otherDaysBody: string, date: string): FlightStatsLegRef[] {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date);
  if (match === null) return [];
  const targetYear = Number(match[1]);
  const targetMonth = Number(match[2]);
  const targetDay = Number(match[3]);
  const parsed = JSON.parse(otherDaysBody) as { data?: Array<{ flights?: Array<{ url?: string }> }> };
  const refs: FlightStatsLegRef[] = [];
  for (const dayEntry of parsed.data ?? []) {
    for (const flight of dayEntry.flights ?? []) {
      if (typeof flight.url !== "string") continue;
      const params = new URL(flight.url, "https://www.flightstats.com").searchParams;
      const year = params.get("year");
      const month = params.get("month");
      const day = params.get("date");
      const flightId = params.get("flightId");
      if (year === null || month === null || day === null || flightId === null) continue;
      if (Number(year) === targetYear && Number(month) === targetMonth && Number(day) === targetDay) {
        refs.push({ year, month, day, flightId });
      }
    }
  }
  return refs;
}

export function trimFlightStatsLeg(leg: Record<string, unknown>): Record<string, unknown> {
  const positional = leg["positional"];
  if (typeof positional !== "object" || positional === null) return leg;
  const flexTrack = (positional as Record<string, unknown>)["flexTrack"];
  if (typeof flexTrack !== "object" || flexTrack === null) return leg;
  const positions = (flexTrack as Record<string, unknown>)["positions"];
  if (!Array.isArray(positions) || positions.length <= 2) return leg;
  return {
    ...leg,
    positional: {
      ...(positional as Record<string, unknown>),
      flexTrack: {
        ...(flexTrack as Record<string, unknown>),
        positions: [positions[0], positions[positions.length - 1]],
      },
    },
  };
}

export async function deltaFlightStats(
  request: RelayRequest,
  fetcher: (url: string) => Promise<Fetched> = (url) => curl(url),
): Promise<Fetched | null> {
  try {
    const days = await fetcher(`https://www.flightstats.com/v2/api-next/flight-tracker/other-days/DL/${request.flight_number}`);
    if (days.status !== 200) return null;
    const refs = flightStatsLegRefs(days.body, request.date);
    if (refs.length === 0) return null;
    const legs: Record<string, unknown>[] = [];
    for (const ref of refs) {
      const detail = await fetcher(
        `https://www.flightstats.com/v2/api-next/flight-tracker/DL/${request.flight_number}/${ref.year}/${ref.month}/${ref.day}/${ref.flightId}`,
      );
      if (detail.status !== 200) return null;
      const data = (JSON.parse(detail.body) as { data?: Record<string, unknown> | null }).data;
      if (data == null || typeof data["flightId"] !== "number") return null;
      legs.push(trimFlightStatsLeg(data));
    }
    return { status: 200, body: JSON.stringify({ flightstats_legs: legs }) };
  } catch (error) {
    console.error(`${request.key} FlightStats lookup failed, falling back to Delta`, error);
    return null;
  }
}

async function deltaOnce(request: RelayRequest): Promise<Fetched> {
  await Bun.sleep(Math.max(0, deltaLast + DELTA_SPACING_MS - Date.now()));
  try {
    return await stealthfox(DELTA_SCRIPT, [request.flight_number, request.date]);
  } finally {
    deltaLast = Date.now();
  }
}

async function delta(request: RelayRequest): Promise<Fetched> {
  const fromFlightStats = await deltaFlightStats(request);
  if (fromFlightStats !== null) return fromFlightStats;
  return serialized(() => deltaOnce(request));
}

function unitedSchedule(request: RelayRequest, origin: string, destination: string): Promise<Fetched> {
  return serialized(() => stealthfox(UNITED_SCHEDULE_SCRIPT, [request.flight_number, request.date, origin, destination]));
}

function unitedAny(request: RelayRequest): Promise<Fetched> {
  if (request.origin !== null && request.destination !== null) return unitedSchedule(request, request.origin, request.destination);
  return united(request);
}

/** The Worker reads Southwest's live status from Flightradar24 and asks here only for a route's schedule. */
async function southwestSchedule(request: RelayRequest): Promise<Fetched> {
  const { origin, destination } = request;
  if (origin === null || destination === null) return { status: 404, body: "" };
  return serialized(() => stealthfox(SOUTHWEST_SCHEDULE_SCRIPT, [request.flight_number, request.date, origin, destination]));
}

const FETCHERS: Record<string, (request: RelayRequest) => Promise<Fetched>> = {
  UA: unitedAny,
  AA: american,
  DL: delta,
  WN: southwestSchedule,
};

async function fetchOne(request: RelayRequest): Promise<RelayResult> {
  const fetcher = FETCHERS[request.airline];
  if (fetcher === undefined) return { key: request.key, status: 404, body: "" };
  try {
    const response = await fetcher(request);
    console.log(`${request.key} -> ${response.status}`);
    return { key: request.key, status: response.status === 400 ? 404 : response.status, body: response.body };
  } catch (error) {
    console.error(`${request.key} failed`, error);
    return { key: request.key, status: 0, body: "" };
  }
}

class WorkerError extends Error {
  constructor(readonly status: number, readonly reported: boolean) {
    super(`Worker returned ${status}`);
  }
}

function relayFailure(type: "RelayPollFailed" | "RelayDeliveryFailed", error: unknown): void {
  console.error(type, error instanceof WorkerError ? error.status : "no valid response");
  // The Worker already reports its own 500s. A cancelled poll is not an outage.
  if (error instanceof WorkerError && error.reported) return;
  if (error instanceof DOMException && error.name === "AbortError") return;
  const { ERROR_TRACKING_HOST, ERROR_TRACKING_KEY } = process.env;
  const failure = error instanceof WorkerError ? "upstream_response" : error instanceof SyntaxError ? "invalid_response" : "unavailable";
  void reportIncident({ env: { ERROR_TRACKING_HOST, ERROR_TRACKING_KEY }, fetch, now: Math.floor(Date.now() / 1000) }, type, failure);
}

async function worker(path: string, init: RequestInit = {}): Promise<Response> {
  const response = await fetch(`${WORKER_URL}${path}`, {
    signal: AbortSignal.timeout((LONG_POLL_SECONDS + 15) * 1000),
    ...init,
    headers: { authorization: `Bearer ${API_TOKEN}`, "content-type": "application/json", ...init.headers },
  });
  if (!response.ok) {
    const body: unknown = response.status === 500 ? await response.json().catch(() => null) : null;
    const reported = typeof body === "object" && body !== null && "error" in body && body.error === "internal_error";
    throw new WorkerError(response.status, reported);
  }
  return response;
}

async function fetchUrl({ url }: UrlFetch): Promise<Fetched> {
  if (!isAllowedFetchUrl(url)) return { status: 403, body: "" };
  try {
    const response = url.startsWith(ADSB_FETCH_ORIGIN)
      ? await curl(url, { headers: { "user-agent": "skyline-relay" } })
      : await curl(url);
    console.log(`${url} -> ${response.status}`);
    return response;
  } catch (error) {
    console.error(`${url} failed`, error);
    return { status: 0, body: "" };
  }
}

const inFlight = new Set<string>();
const BUSY_PAUSE_MS = 2_000;

async function deliver(request: RelayRequest): Promise<void> {
  try {
    const result = await fetchOne(request);
    await worker("/v1/relay/results", { method: "POST", body: JSON.stringify({ results: [result] }) });
  } catch (error) {
    relayFailure("RelayDeliveryFailed", error);
  } finally {
    inFlight.delete(request.key);
  }
}

async function deliverFetch(request: UrlFetch): Promise<void> {
  try {
    const { status, body } = await fetchUrl(request);
    await worker("/v1/relay/results", { method: "POST", body: JSON.stringify({ fetches: [{ url: request.url, status, body }] }) });
  } catch (error) {
    relayFailure("RelayDeliveryFailed", error);
  } finally {
    inFlight.delete(request.url);
  }
}

async function cycle(): Promise<void> {
  const { requests, fetches = [] } = (await (await worker(`/v1/relay/requests?wait=${LONG_POLL_SECONDS}`)).json()) as {
    requests: RelayRequest[];
    fetches?: UrlFetch[];
  };
  const fresh = requests.filter((request) => !inFlight.has(request.key));
  for (const request of fresh) {
    inFlight.add(request.key);
    void deliver(request);
  }
  const freshFetches = fetches.filter((request) => !inFlight.has(request.url));
  for (const request of freshFetches) {
    inFlight.add(request.url);
    void deliverFetch(request);
  }
  if (requests.length + fetches.length > 0 && fresh.length + freshFetches.length === 0) await Bun.sleep(BUSY_PAUSE_MS);
}

if (import.meta.main) {
  if (API_TOKEN === "") throw new Error("SKYLINE_API_TOKEN is required");
  console.log(`Skyline relay polling ${WORKER_URL}`);
  for (;;) {
    try {
      await cycle();
    } catch (error) {
      relayFailure("RelayPollFailed", error);
      await Bun.sleep(ERROR_BACKOFF_MS);
    }
  }
}
