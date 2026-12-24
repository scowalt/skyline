import { normalizePosition } from "./adsb";
import { terminalName } from "./airlines";
import type { DelayBaselines, FlightStatus, PreviousFlight, UnixSeconds } from "./types";

export interface StoredFlight {
  id: string;
  faFlightId: string | null;
  ident: string;
  flightDate: string;
  source: string;
  confirmationCode: string | null;
  seat: string | null;
  notes: string | null;
  status: FlightStatus | null;
  inbound: FlightStatus | null;
  nextPollAt: UnixSeconds;
  archived: boolean;
  lastPolledAt: UnixSeconds | null;
  baselines: DelayBaselines;
  movedFrom: PreviousFlight[];
  createdAt: UnixSeconds;
  updatedAt: UnixSeconds;
}

interface FlightRow {
  id: string;
  fa_flight_id: string | null;
  ident: string;
  flight_date: string;
  source: string;
  confirmation_code: string | null;
  seat: string | null;
  notes: string | null;
  status_json: string | null;
  inbound_json: string | null;
  next_poll_at: number;
  archived: number;
  last_polled_at: number | null;
  alerted_departure: number | null;
  alerted_arrival: number | null;
  alerted_inbound_projection: number | null;
  moved_from_json: string;
  created_at: number;
  updated_at: number;
}

function parseStatus(json: string | null): FlightStatus | null {
  if (json === null) return null;
  const status = JSON.parse(json) as FlightStatus;
  status.boarding_time ??= null; // stored before the field existed
  for (const end of [status.origin, status.destination]) {
    if (end.terminal) end.terminal = terminalName(end.terminal);
  }
  if (status.position != null) status.position = normalizePosition(status.position);
  return status;
}

function serializeStatus(status: FlightStatus | null): string | null {
  return status === null ? null : JSON.stringify(status);
}

function fromRow(row: FlightRow): StoredFlight {
  return {
    id: row.id,
    faFlightId: row.fa_flight_id,
    ident: row.ident,
    flightDate: row.flight_date,
    source: row.source,
    confirmationCode: row.confirmation_code,
    seat: row.seat,
    notes: row.notes,
    status: parseStatus(row.status_json),
    inbound: parseStatus(row.inbound_json),
    nextPollAt: row.next_poll_at,
    archived: row.archived === 1,
    lastPolledAt: row.last_polled_at,
    baselines: {
      departure: row.alerted_departure,
      arrival: row.alerted_arrival,
      inboundProjection: row.alerted_inbound_projection,
    },
    movedFrom: JSON.parse(row.moved_from_json) as PreviousFlight[],
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

async function selectFlights(statement: D1PreparedStatement): Promise<StoredFlight[]> {
  const { results } = await statement.all<FlightRow>();
  return results.map(fromRow);
}

async function selectFlight(statement: D1PreparedStatement): Promise<StoredFlight | null> {
  const row = await statement.first<FlightRow>();
  return row === null ? null : fromRow(row);
}

export function findFlight(db: D1Database, id: string): Promise<StoredFlight | null> {
  return selectFlight(db.prepare("SELECT * FROM flights WHERE id = ?").bind(id));
}

export function findFlightByIdentDate(db: D1Database, ident: string, flightDate: string): Promise<StoredFlight | null> {
  return selectFlight(db.prepare("SELECT * FROM flights WHERE ident = ? AND flight_date = ?").bind(ident, flightDate));
}

export function findFlightByFaFlightId(db: D1Database, faFlightId: string): Promise<StoredFlight | null> {
  return selectFlight(db.prepare("SELECT * FROM flights WHERE fa_flight_id = ?").bind(faFlightId));
}

export function flightsDepartingSince(db: D1Database, earliestFlightDate: string): Promise<StoredFlight[]> {
  return selectFlights(
    db.prepare("SELECT * FROM flights WHERE archived = 0 OR flight_date >= ?").bind(earliestFlightDate),
  );
}

export function dueFlights(db: D1Database, now: UnixSeconds, limit: number): Promise<StoredFlight[]> {
  return selectFlights(
    db
      .prepare("SELECT * FROM flights WHERE archived = 0 AND next_poll_at <= ? ORDER BY next_poll_at ASC LIMIT ?")
      .bind(now, limit),
  );
}

export function activeResolvedFlights(db: D1Database): Promise<StoredFlight[]> {
  return selectFlights(db.prepare("SELECT * FROM flights WHERE archived = 0 AND status_json IS NOT NULL"));
}

export async function insertFlight(db: D1Database, flight: StoredFlight): Promise<boolean> {
  const result = await db
    .prepare(
      `INSERT INTO flights (id, fa_flight_id, ident, flight_date, source, confirmation_code, seat, notes,
        status_json, inbound_json, next_poll_at, archived, last_polled_at, created_at, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT DO NOTHING`,
    )
    .bind(
      flight.id,
      flight.faFlightId,
      flight.ident,
      flight.flightDate,
      flight.source,
      flight.confirmationCode,
      flight.seat,
      flight.notes,
      serializeStatus(flight.status),
      serializeStatus(flight.inbound),
      flight.nextPollAt,
      flight.archived ? 1 : 0,
      flight.lastPolledAt,
      flight.createdAt,
      flight.updatedAt,
    )
    .run();
  return result.meta.changes === 1;
}

export interface FlightDetails {
  confirmationCode: string | null;
  /** Null keeps the stored seat, and an empty string clears it. */
  seat: string | null;
  notes: string | null;
}

export async function mergeFlightDetails(
  db: D1Database,
  id: string,
  details: FlightDetails,
  now: UnixSeconds,
): Promise<void> {
  if (details.confirmationCode === null && details.seat === null && details.notes === null) return;
  await db
    .prepare(
      `UPDATE flights SET confirmation_code = COALESCE(?, confirmation_code), seat = NULLIF(COALESCE(?, seat), ''),
        notes = COALESCE(?, notes), updated_at = ? WHERE id = ?`,
    )
    .bind(details.confirmationCode, details.seat, details.notes, now, id)
    .run();
}

export interface PollResult {
  faFlightId: string | null;
  status: FlightStatus | null;
  inbound: FlightStatus | null;
  nextPollAt: UnixSeconds;
  archived: boolean;
  baselines: DelayBaselines;
  polledAt: UnixSeconds;
}

/** Returns the seat stored now, which a POST may have changed while the airline answered. */
export async function savePollResult(db: D1Database, id: string, result: PollResult): Promise<string | null> {
  const row = await db
    .prepare(
      `UPDATE flights SET fa_flight_id = ?, status_json = ?, inbound_json = ?, next_poll_at = ?, archived = ?,
        alerted_departure = ?, alerted_arrival = ?, alerted_inbound_projection = ?, last_polled_at = ?, updated_at = ?
       WHERE id = ? RETURNING seat`,
    )
    .bind(
      result.faFlightId,
      serializeStatus(result.status),
      serializeStatus(result.inbound),
      result.nextPollAt,
      result.archived ? 1 : 0,
      result.baselines.departure,
      result.baselines.arrival,
      result.baselines.inboundProjection,
      result.polledAt,
      result.polledAt,
      id,
    )
    .first<{ seat: string | null }>();
  return row?.seat ?? null;
}

export async function deferPoll(db: D1Database, id: string, nextPollAt: UnixSeconds): Promise<void> {
  await db.prepare("UPDATE flights SET next_poll_at = ? WHERE id = ?").bind(nextPollAt, id).run();
}

/** Points the row at another flight. Sent alerts, Live Activity tokens and the seat belonged to the old one. */
export async function saveMovedFlight(db: D1Database, flight: StoredFlight): Promise<boolean> {
  const [, , updated] = await db.batch([
    db.prepare("DELETE FROM live_activity_tokens WHERE flight_id = ?").bind(flight.id),
    db.prepare("DELETE FROM sent_alerts WHERE flight_id = ?").bind(flight.id),
    db
      .prepare(
        `UPDATE OR IGNORE flights SET fa_flight_id = ?, ident = ?, flight_date = ?,
          seat = CASE WHEN ident = ? AND flight_date = ? THEN seat END, status_json = ?, inbound_json = NULL,
          next_poll_at = ?, archived = ?, last_polled_at = ?, alerted_departure = NULL, alerted_arrival = NULL,
          alerted_inbound_projection = NULL, moved_from_json = ?, updated_at = ? WHERE id = ?`,
      )
      .bind(
        flight.faFlightId,
        flight.ident,
        flight.flightDate,
        flight.ident,
        flight.flightDate,
        serializeStatus(flight.status),
        flight.nextPollAt,
        flight.archived ? 1 : 0,
        flight.lastPolledAt,
        JSON.stringify(flight.movedFrom),
        flight.updatedAt,
        flight.id,
      ),
  ]);
  return (updated?.meta.changes ?? 0) > 0;
}

export async function deleteFlight(db: D1Database, id: string): Promise<boolean> {
  const [, , deleted] = await db.batch([
    db.prepare("DELETE FROM live_activity_tokens WHERE flight_id = ?").bind(id),
    db.prepare("DELETE FROM sent_alerts WHERE flight_id = ?").bind(id),
    db.prepare("DELETE FROM flights WHERE id = ?").bind(id),
  ]);
  return (deleted?.meta.changes ?? 0) > 0;
}

export async function claimAlert(db: D1Database, flightId: string, key: string, now: UnixSeconds): Promise<boolean> {
  const result = await db
    .prepare("INSERT OR IGNORE INTO sent_alerts (flight_id, alert_key, sent_at) VALUES (?, ?, ?)")
    .bind(flightId, key, now)
    .run();
  return result.meta.changes === 1;
}

export type ApnsEnvironment = "sandbox" | "production";

export interface Device {
  id: string;
  apnsToken: string;
  liveActivityStartToken: string | null;
  environment: ApnsEnvironment;
}

interface DeviceRow {
  id: string;
  apns_token: string;
  live_activity_start_token: string | null;
  environment: string;
}

function environmentOf(value: string | null): ApnsEnvironment {
  return value === "sandbox" ? "sandbox" : "production";
}

export async function upsertDevice(db: D1Database, device: Device, now: UnixSeconds): Promise<void> {
  await db
    .prepare(
      `INSERT INTO devices (id, apns_token, live_activity_start_token, environment, updated_at) VALUES (?, ?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET apns_token = excluded.apns_token,
         live_activity_start_token = excluded.live_activity_start_token,
         environment = excluded.environment, updated_at = excluded.updated_at`,
    )
    .bind(device.id, device.apnsToken, device.liveActivityStartToken, device.environment, now)
    .run();
}

export async function listDevices(db: D1Database): Promise<Device[]> {
  const { results } = await db.prepare("SELECT * FROM devices").all<DeviceRow>();
  return results.map((row) => ({
    id: row.id,
    apnsToken: row.apns_token,
    liveActivityStartToken: row.live_activity_start_token,
    environment: environmentOf(row.environment),
  }));
}

export async function deleteDevice(db: D1Database, id: string): Promise<void> {
  await db.prepare("DELETE FROM devices WHERE id = ?").bind(id).run();
}

export async function clearLiveActivityStartToken(db: D1Database, id: string): Promise<void> {
  await db.prepare("UPDATE devices SET live_activity_start_token = NULL WHERE id = ?").bind(id).run();
}

export interface LiveActivityToken {
  deviceId: string;
  pushToken: string;
  environment: ApnsEnvironment;
}

export async function upsertLiveActivityToken(
  db: D1Database,
  flightId: string,
  deviceId: string,
  pushToken: string,
  now: UnixSeconds,
): Promise<void> {
  await db
    .prepare(
      `INSERT INTO live_activity_tokens (flight_id, device_id, push_token, updated_at) VALUES (?, ?, ?, ?)
       ON CONFLICT (flight_id, device_id) DO UPDATE SET push_token = excluded.push_token, updated_at = excluded.updated_at`,
    )
    .bind(flightId, deviceId, pushToken, now)
    .run();
}

export async function deleteLiveActivityToken(db: D1Database, flightId: string, deviceId: string): Promise<void> {
  await db
    .prepare("DELETE FROM live_activity_tokens WHERE flight_id = ? AND device_id = ?")
    .bind(flightId, deviceId)
    .run();
}

export async function liveActivityTokens(db: D1Database, flightId: string): Promise<LiveActivityToken[]> {
  const { results } = await db
    .prepare(
      `SELECT t.device_id, t.push_token, d.environment FROM live_activity_tokens t
       LEFT JOIN devices d ON d.id = t.device_id WHERE t.flight_id = ?`,
    )
    .bind(flightId)
    .all<{ device_id: string; push_token: string; environment: string | null }>();
  return results.map((row) => ({
    deviceId: row.device_id,
    pushToken: row.push_token,
    environment: environmentOf(row.environment),
  }));
}
