import { flightStats } from "../relay/flightstats";
import { UpstreamError } from "./adsb";
import { queryKey, supportedAirline, type AirlineQuery, type RouteQuery } from "./airlines";
import type { FetchFn } from "./context";
import { asArray, asObject, numberField, stringField, type JsonObject } from "./json";
import type { UnixSeconds } from "./types";

const RELAY_STALE_AFTER = 3 * 60;
const MAX_LONG_POLL_MS = 20_000;
const POLL_INTERVAL_MS = 1_000;
const UNAPPLIED_MAX_AGE = 10 * 60;
/** A URL fetch the Worker stopped waiting for is not handed to the relay. */
const URL_FETCH_EXPIRY = 60;
/** Origins the relay fetches arbitrary URLs from. Matches `FETCH_ORIGINS` in relay/relay.ts. */
export const RELAY_FETCH_ORIGINS = [
  "https://api.adsb.lol/",
  "https://api.flightradar24.com/common/v1/flight/list.json?",
] as const;

export function isAllowedRelayFetchUrl(url: string): boolean {
  return RELAY_FETCH_ORIGINS.some((origin) => url.startsWith(origin));
}

export interface FeedOptions {
  maxAge: number;
  waitMs: number;
  /** Reuse a stored 200 fetched after this timestamp (within 10m) even when older than `maxAge`. */
  unappliedSince?: UnixSeconds | null;
}

export interface AirlineFeed {
  status(query: AirlineQuery | RouteQuery, options: FeedOptions): Promise<unknown | null>;
}

interface FetchRow {
  requested_at: number;
  fetched_at: number | null;
  http_status: number | null;
  body: string | null;
}

export type Sleep = (ms: number) => Promise<void>;

export const realSleep: Sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function readRow(db: D1Database, key: string): Promise<FetchRow | null> {
  return db
    .prepare("SELECT requested_at, fetched_at, http_status, body FROM airline_fetches WHERE query_key = ?")
    .bind(key)
    .first<FetchRow>();
}

function rowBody(row: FetchRow): unknown | null {
  if (row.http_status === 404) return null;
  if (row.http_status !== 200 || row.body === null) throw new UpstreamError("relay", row.http_status ?? 0, true);
  try {
    return JSON.parse(row.body);
  } catch {
    throw new UpstreamError("relay", row.http_status ?? 0, true);
  }
}

export async function relayIsAlive(db: D1Database, now: UnixSeconds): Promise<boolean> {
  const row = await db.prepare("SELECT last_seen FROM relay_heartbeat WHERE id = 1").first<{ last_seen: number }>();
  return row !== null && now - row.last_seen <= RELAY_STALE_AFTER;
}

export function createAirlineFeed(db: D1Database, now: UnixSeconds, sleep: Sleep, fetcher: FetchFn): AirlineFeed {
  return {
    async status(query, { maxAge, waitMs, unappliedSince }) {
      const key = queryKey(query);
      const cached = await readRow(db, key);
      if (cached !== null && cached.fetched_at !== null) {
        const answered = cached.http_status === 200 || cached.http_status === 404;
        const fresh = now - cached.fetched_at <= maxAge;
        const unapplied =
          unappliedSince !== undefined &&
          cached.http_status === 200 &&
          cached.requested_at > (unappliedSince ?? 0) &&
          cached.fetched_at > (unappliedSince ?? 0) &&
          now - cached.fetched_at <= UNAPPLIED_MAX_AGE;
        if ((answered && fresh) || unapplied) return rowBody(cached);
      }
      if (query.airline === "WN") {
        const signal = AbortSignal.timeout(waitMs);
        const legs = await flightStats("WN", query.number, query.date, async (url) => {
          const response = await fetcher(url, { signal, headers: { accept: "application/json" } });
          return { status: response.status, body: await response.text() };
        }).catch(() => null);
        if (legs === null) throw new UpstreamError("FlightStats", 0, true);
        const result = legs.length ? { flightstats_legs: legs } : null;
        await db.prepare(
          `INSERT INTO airline_fetches (query_key, airline, flight_number, flight_date, requested_at, fetched_at, http_status, body)
           VALUES (?, 'WN', ?, ?, ?, ?, ?, ?)
           ON CONFLICT (query_key) DO UPDATE SET requested_at = excluded.requested_at, fetched_at = excluded.fetched_at,
             http_status = excluded.http_status, body = excluded.body`,
        ).bind(key, query.number, query.date, now, now, result ? 200 : 404, result ? JSON.stringify(result) : null).run();
        return result;
      }
      await db
        .prepare(
          `INSERT INTO airline_fetches (query_key, airline, flight_number, flight_date, origin, destination, requested_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT (query_key) DO UPDATE SET requested_at = excluded.requested_at, fetched_at = NULL`,
        )
        .bind(key, query.airline, query.number, query.date, "route" in query ? query.route.origin : null, "route" in query ? query.route.destination : null, now)
        .run();
      const alive = await relayIsAlive(db, now);
      const deadline = Date.now() + (alive ? waitMs : 0);
      while (Date.now() < deadline) {
        await sleep(POLL_INTERVAL_MS);
        const row = await readRow(db, key);
        if (row?.fetched_at != null) return rowBody(row);
      }
      throw new UpstreamError("relay", 0, true);
    },
  };
}

interface UrlFetchRow {
  fetched_at: number | null;
  http_status: number | null;
  body: string | null;
}

function readUrlRow(db: D1Database, url: string): Promise<UrlFetchRow | null> {
  return db.prepare("SELECT fetched_at, http_status, body FROM url_fetches WHERE url = ?").bind(url).first<UrlFetchRow>();
}

function urlResponse(row: UrlFetchRow): Response {
  return new Response(row.body, { status: row.http_status ?? 0 });
}

/**
 * A fetch that the relay makes from its residential IP, for APIs that refuse Cloudflare's network.
 * A relay that is down or slower than `waitMs` makes it throw, as a network failure would.
 */
export function createRelayedFetch(db: D1Database, now: UnixSeconds, sleep: Sleep, { maxAge, waitMs }: FeedOptions): FetchFn {
  return async (url) => {
    if (!isAllowedRelayFetchUrl(url)) throw new Error(`The relay does not fetch ${url}`);
    const cached = await readUrlRow(db, url);
    if (cached?.http_status === 200 && cached.fetched_at !== null && now - cached.fetched_at <= maxAge) return urlResponse(cached);
    await db
      .prepare(
        `INSERT INTO url_fetches (url, requested_at) VALUES (?, ?)
         ON CONFLICT (url) DO UPDATE SET requested_at = excluded.requested_at, fetched_at = NULL`,
      )
      .bind(url, now)
      .run();
    const deadline = Date.now() + ((await relayIsAlive(db, now)) ? waitMs : 0);
    while (Date.now() < deadline) {
      await sleep(POLL_INTERVAL_MS);
      const row = await readUrlRow(db, url);
      if (row?.fetched_at != null) return urlResponse(row);
    }
    throw new Error(`The relay did not fetch ${url}`);
  };
}

interface RelayRequest {
  key: string;
  airline: string;
  flight_number: string;
  date: string;
  origin: string | null;
  destination: string | null;
}

async function pending(db: D1Database): Promise<RelayRequest[]> {
  const { results } = await db
    .prepare(
      `SELECT query_key, airline, flight_number, flight_date, origin, destination FROM airline_fetches
       WHERE fetched_at IS NULL ORDER BY requested_at LIMIT 20`,
    )
    .all<{ query_key: string; airline: string; flight_number: string; flight_date: string; origin: string | null; destination: string | null }>();
  return results.map((row) => ({
    key: row.query_key,
    airline: row.airline,
    flight_number: row.flight_number,
    date: row.flight_date,
    origin: row.origin,
    destination: row.destination,
  }));
}

interface UrlFetchRequest {
  url: string;
}

async function pendingUrlFetches(db: D1Database, now: UnixSeconds): Promise<UrlFetchRequest[]> {
  const { results } = await db
    .prepare("SELECT url FROM url_fetches WHERE fetched_at IS NULL AND requested_at >= ? ORDER BY requested_at LIMIT 20")
    .bind(now - URL_FETCH_EXPIRY)
    .all<{ url: string }>();
  return results.map((row) => ({ url: row.url }));
}

export interface RelayWork {
  requests: RelayRequest[];
  fetches: UrlFetchRequest[];
}

export async function waitForRelayRequests(
  db: D1Database,
  now: UnixSeconds,
  waitMs: number,
  sleep: Sleep,
): Promise<RelayWork> {
  await db
    .prepare("INSERT INTO relay_heartbeat (id, last_seen) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET last_seen = excluded.last_seen")
    .bind(now)
    .run();
  const deadline = Date.now() + Math.min(waitMs, MAX_LONG_POLL_MS);
  for (;;) {
    const work = { requests: await pending(db), fetches: await pendingUrlFetches(db, now) };
    if (work.requests.length > 0 || work.fetches.length > 0 || Date.now() >= deadline) return work;
    await sleep(POLL_INTERVAL_MS);
  }
}

interface RelayResult {
  key: string;
  status: number;
  body: string;
}

interface UrlFetchResult {
  url: string;
  status: number;
  body: string;
}

export interface RelayResults {
  results: RelayResult[];
  fetches: UrlFetchResult[];
}

function fetched(raw: JsonObject | null): { status: number; body: string } | null {
  const status = numberField(raw, "status");
  const body = raw?.["body"];
  return status === null || typeof body !== "string" ? null : { status, body };
}

/** `{results?: [{key, status, body}], fetches?: [{url, status, body}]}` with at least one entry, or null. */
export function parseRelayResults(body: unknown): RelayResults | null {
  const root = asObject(body);
  const results = asArray(root?.["results"]).map((entry) => {
    const raw = asObject(entry);
    const key = stringField(raw, "key");
    const answer = fetched(raw);
    if (key === null || answer === null || supportedAirline(key.slice(0, 2)) === null) return null;
    return { key, ...answer };
  });
  const fetches = asArray(root?.["fetches"]).map((entry) => {
    const raw = asObject(entry);
    const url = stringField(raw, "url");
    const answer = fetched(raw);
    return url === null || answer === null ? null : { url, ...answer };
  });
  if (results.length + fetches.length === 0 || results.includes(null) || fetches.includes(null)) return null;
  return { results: results as RelayResult[], fetches: fetches as UrlFetchResult[] };
}

export async function recordRelayResults(db: D1Database, { results, fetches }: RelayResults, now: UnixSeconds): Promise<void> {
  await db.batch([
    ...results.map((result) =>
      db
        .prepare(
          `UPDATE airline_fetches SET fetched_at = ?, http_status = ?,
           body = CASE ? WHEN 200 THEN ? WHEN 404 THEN NULL ELSE body END WHERE query_key = ?`,
        )
        .bind(now, result.status, result.status, result.body, result.key),
    ),
    ...fetches.map((result) =>
      db
        .prepare("UPDATE url_fetches SET fetched_at = ?, http_status = ?, body = ? WHERE url = ?")
        .bind(now, result.status, result.body, result.url),
    ),
  ]);
}
