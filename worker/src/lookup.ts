import { AeroApiError, type AeroApi } from "./aeroapi";
import type { AirportDirectory } from "./airports";
import type { FlightIdent } from "./ident";
import {
  airportKey,
  normalizeFlight,
  normalizePosition,
  normalizeScheduledFlight,
  withAirports,
} from "./normalize";
import { isAirborne } from "./status";
import { DAY, MINUTE, localDate, shiftDate, startOfDate, toIso } from "./time";
import type { FlightStatus, UnixSeconds } from "./types";

export interface FlightLookup {
  search(ident: FlightIdent, date: string): Promise<FlightStatus[]>;
  refresh(faFlightId: string): Promise<FlightStatus | null>;
}

const FLIGHTS_PAST_LIMIT = 10 * DAY;
const FLIGHTS_FUTURE_LIMIT = 2 * DAY;
const WINDOW_MARGIN = 5 * MINUTE;

export interface SearchWindow {
  start: string;
  end: string;
}

export function flightsSearchWindow(date: string, now: UnixSeconds): SearchWindow | null {
  const start = Math.max(startOfDate(date) - DAY, now - FLIGHTS_PAST_LIMIT + WINDOW_MARGIN);
  const end = Math.min(startOfDate(date) + 2 * DAY, now + FLIGHTS_FUTURE_LIMIT - WINDOW_MARGIN);
  return start < end ? { start: toIso(start), end: toIso(end) } : null;
}

export function departsOnLocalDate(status: FlightStatus, date: string): boolean {
  return localDate(status.times.out.scheduled, status.origin.timezone) === date;
}

function compact<T>(values: readonly (T | null)[]): T[] {
  return values.filter((value): value is T => value !== null);
}

export function createFlightLookup(api: AeroApi, airports: AirportDirectory, now: UnixSeconds): FlightLookup {
  async function located(status: FlightStatus): Promise<FlightStatus> {
    const [origin, destination] = await Promise.all([
      airports.lookup(airportKey(status.origin)),
      airports.lookup(airportKey(status.destination)),
    ]);
    return withAirports(status, origin, destination);
  }

  async function onDate(statuses: FlightStatus[], date: string): Promise<FlightStatus[]> {
    const withPlaces = await Promise.all(statuses.map(located));
    return withPlaces
      .filter((status) => departsOnLocalDate(status, date))
      .sort((a, b) => a.times.out.scheduled.localeCompare(b.times.out.scheduled));
  }

  async function liveMatches(ident: FlightIdent, date: string): Promise<FlightStatus[]> {
    const window = flightsSearchWindow(date, now);
    if (window === null) return [];
    try {
      const raw = await api.flightsByIdent(ident.normalized, window.start, window.end);
      return onDate(compact(raw.map(normalizeFlight)), date);
    } catch (error) {
      if (error instanceof AeroApiError && !error.transient) return [];
      throw error;
    }
  }

  async function scheduledMatches(ident: FlightIdent, date: string): Promise<FlightStatus[]> {
    const raw = await api.schedules(shiftDate(date, -1), shiftDate(date, 1), ident.airline, ident.number);
    const statuses = compact(raw.map(normalizeScheduledFlight));
    const unique = new Map(statuses.map((status) => [`${status.origin.code}:${status.times.out.scheduled}`, status]));
    return onDate([...unique.values()], date);
  }

  return {
    async search(ident, date) {
      const live = await liveMatches(ident, date);
      return live.length > 0 ? live : scheduledMatches(ident, date);
    },
    async refresh(faFlightId) {
      const status = normalizeFlight(await api.flight(faFlightId));
      if (status === null) return null;
      const placed = await located(status);
      if (!isAirborne(placed)) return placed;
      const position = await api.position(faFlightId).then(normalizePosition, () => null);
      return { ...placed, position };
    },
  };
}
