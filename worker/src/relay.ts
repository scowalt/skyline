import { UpstreamError } from "./adsb";
import { queryKey, supportedAirline, type AirlineQuery, type RouteQuery } from "./airlines";
import { asArray, asObject, numberField, stringField } from "./json";
import type { UnixSeconds } from "./types";

const RELAY_STALE_AFTER = 3 * 60;
const MAX_LONG_POLL_MS = 20_000;
const POLL_INTERVAL_MS = 1_000;

export interface FeedOptions {
  maxAge: number;
  waitMs: number;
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

async function relayIsAlive(db: D1Database, now: UnixSeconds): Promise<boolean> {
  const row = await db.prepare("SELECT last_seen FROM relay_heartbeat WHERE id = 1").first<{ last_seen: number }>();
  return row !== null && now - row.last_seen <= RELAY_STALE_AFTER;
}

export function createAirlineFeed(db: D1Database, now: UnixSeconds, sleep: Sleep): AirlineFeed {
  return {
    async status(query, { maxAge, waitMs }) {
      const key = queryKey(query);
      const cached = await readRow(db, key);
      const answered = cached?.http_status === 200 || cached?.http_status === 404;
      if (answered && cached?.fetched_at != null && now - cached.fetched_at <= maxAge) return rowBody(cached);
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

export async function waitForRelayRequests(
  db: D1Database,
  now: UnixSeconds,
  waitMs: number,
  sleep: Sleep,
): Promise<RelayRequest[]> {
  await db
    .prepare("INSERT INTO relay_heartbeat (id, last_seen) VALUES (1, ?) ON CONFLICT (id) DO UPDATE SET last_seen = excluded.last_seen")
    .bind(now)
    .run();
  const deadline = Date.now() + Math.min(waitMs, MAX_LONG_POLL_MS);
  for (;;) {
    const requests = await pending(db);
    if (requests.length > 0 || Date.now() >= deadline) return requests;
    await sleep(POLL_INTERVAL_MS);
  }
}

interface RelayResult {
  key: string;
  status: number;
  body: string;
}

export function parseRelayResults(body: unknown): RelayResult[] | null {
  const results = asArray(asObject(body)?.["results"]).map((entry) => {
    const raw = asObject(entry);
    const key = stringField(raw, "key");
    const status = numberField(raw, "status");
    const payload = raw?.["body"];
    if (key === null || status === null || typeof payload !== "string") return null;
    return supportedAirline(key.slice(0, 2)) === null ? null : { key, status, body: payload };
  });
  return results.length === 0 || results.includes(null) ? null : (results as RelayResult[]);
}

export async function recordRelayResults(db: D1Database, results: RelayResult[], now: UnixSeconds): Promise<void> {
  await db.batch(
    results.map((result) =>
      db
        .prepare(
          `UPDATE airline_fetches SET fetched_at = ?, http_status = ?,
           body = CASE ? WHEN 200 THEN ? WHEN 404 THEN NULL ELSE body END WHERE query_key = ?`,
        )
        .bind(now, result.status, result.status, result.body, result.key),
    ),
  );
}
