import type { AdsbSources } from "./adsb";
import {
  AIRLINES,
  parseAirlineStatus,
  parseFlightKeyId,
  parseUnitedSchedule,
  scheduleQuery,
  supportedAirline,
  type AirlineQuery,
} from "./airlines";
import type { FlightIdent } from "./ident";
import type { AirlineFeed, FeedOptions } from "./relay";
import { isAirborne } from "./status";
import type { FlightStatus, UnixSeconds } from "./types";

export interface FlightLookup {
  search(ident: FlightIdent, date: string): Promise<FlightStatus[]>;
  refresh(flightId: string): Promise<FlightStatus | null>;
}

export class UnsupportedAirlineError extends Error {
  constructor(readonly airline: string) {
    super(`Skyline can't look up ${airline} flights yet.`);
  }
}

export const SUPPORTED_AIRLINE_NAMES = Object.values(AIRLINES).map((airline) => airline.name);

const SEARCH: FeedOptions = { maxAge: 60, waitMs: 15_000 };
const REFRESH: FeedOptions = { maxAge: 60, waitMs: 20_000 };
const SCHEDULE: FeedOptions = { maxAge: 6 * 3600, waitMs: 20_000 };

export function createFlightLookup(feed: AirlineFeed, adsb: AdsbSources, now: UnixSeconds): FlightLookup {
  async function legs(query: AirlineQuery, options: FeedOptions): Promise<FlightStatus[]> {
    const body = await feed.status(query, options);
    return body === null ? [] : parseAirlineStatus(query, body, now);
  }

  async function withPosition(status: FlightStatus): Promise<FlightStatus> {
    if (!isAirborne(status) || status.ident_icao === null) return status;
    try {
      const aircraft = await (status.registration === null
        ? adsb.aircraftByCallsign(status.ident_icao)
        : adsb.aircraftByRegistration(status.registration));
      const position = aircraft.find((candidate) => candidate.position !== null)?.position ?? null;
      return { ...status, position, aircraft_type: status.aircraft_type ?? aircraft[0]?.aircraftType ?? null };
    } catch {
      return status;
    }
  }

  return {
    async search(ident, date) {
      const airline = supportedAirline(ident.airline);
      if (airline === null) throw new UnsupportedAirlineError(ident.airline);
      return legs({ airline, number: ident.number, date }, SEARCH);
    },
    async refresh(flightId) {
      const key = parseFlightKeyId(flightId);
      if (key === null) return null;
      const matches = await legs(key, REFRESH);
      const leg =
        matches.find(
          (candidate) =>
            (key.origin === null || candidate.origin.code === key.origin) &&
            (key.destination === null || candidate.destination.code === key.destination),
        ) ?? null;
      if (leg !== null) return withPosition(leg);
      const route = scheduleQuery(key);
      if (route === null) return null;
      const body = await feed.status(route, SCHEDULE);
      return body === null ? null : parseUnitedSchedule(route, body, now);
    },
  };
}
