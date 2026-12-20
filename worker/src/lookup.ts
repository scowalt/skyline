import type { AdsbSources } from "./adsb";
import {
  AIRLINES,
  listedRoutes,
  parseAirlineStatus,
  parseFlightKeyId,
  parseSchedule,
  scheduleQuery,
  supportedAirline,
  type AirlineQuery,
  type RouteQuery,
} from "./airlines";
import type { FlightIdent } from "./ident";
import type { TailInboundResult, TailInboundSource } from "./inbound";
import type { AirlineFeed, FeedOptions } from "./relay";
import { isAirborne } from "./status";
import type { AircraftPosition, Endpoint, FlightStatus, UnixSeconds } from "./types";

export interface RefreshOptions {
  unappliedSince?: UnixSeconds | null;
}

export interface FlightLookup {
  search(ident: FlightIdent, date: string): Promise<FlightStatus[]>;
  refresh(flightId: string, options?: RefreshOptions): Promise<FlightStatus | null>;
  inboundFor(status: FlightStatus): Promise<TailInboundResult>;
}

const NO_TAIL_INBOUND: TailInboundSource = {
  inboundFor: async () => ({ kind: "none" }),
};

export class UnsupportedAirlineError extends Error {
  constructor(readonly airline: string) {
    super(`Skyline can't look up ${airline} flights yet.`);
  }
}

export const SUPPORTED_AIRLINE_NAMES = Object.values(AIRLINES).map((airline) => airline.name);

const SEARCH: FeedOptions = { maxAge: 60, waitMs: 15_000 };
const REFRESH: FeedOptions = { maxAge: 60, waitMs: 20_000 };
const SCHEDULE: FeedOptions = { maxAge: 6 * 3600, waitMs: 20_000 };

function radians(degrees: number): number {
  return (degrees * Math.PI) / 180;
}

function centralAngle(a: { latitude: number; longitude: number }, b: { latitude: number; longitude: number }): number {
  const dLat = radians(b.latitude - a.latitude);
  const dLon = radians(b.longitude - a.longitude);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(radians(a.latitude)) * Math.cos(radians(b.latitude)) * Math.sin(dLon / 2) ** 2;
  return 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
}

/** How far along the route the aircraft is, as the share of its flown plus remaining great-circle distance. */
export function positionProgress(origin: Endpoint, position: AircraftPosition, destination: Endpoint): number | null {
  if (origin.latitude === null || origin.longitude === null || destination.latitude === null || destination.longitude === null) {
    return null;
  }
  const flown = centralAngle({ latitude: origin.latitude, longitude: origin.longitude }, position);
  const remaining = centralAngle(position, { latitude: destination.latitude, longitude: destination.longitude });
  if (flown + remaining === 0) return null;
  return Math.max(0, Math.min(99, Math.round((flown / (flown + remaining)) * 100)));
}

export function createFlightLookup(
  feed: AirlineFeed,
  adsb: AdsbSources,
  now: UnixSeconds,
  tailInbound: TailInboundSource = NO_TAIL_INBOUND,
): FlightLookup {
  async function legs(query: AirlineQuery, options: FeedOptions): Promise<FlightStatus[]> {
    const body = await feed.status(query, options);
    return body === null ? [] : parseAirlineStatus(query, body, now);
  }

  async function scheduled(route: RouteQuery): Promise<FlightStatus | null> {
    const body = await feed.status(route, SCHEDULE);
    return body === null ? null : parseSchedule(route, body, now);
  }

  async function withPosition(status: FlightStatus): Promise<FlightStatus> {
    if (!isAirborne(status) || status.ident_icao === null) return status;
    try {
      const aircraft = await (status.registration === null
        ? adsb.aircraftByCallsign(status.ident_icao)
        : adsb.aircraftByRegistration(status.registration));
      const position = aircraft.find((candidate) => candidate.position !== null)?.position ?? null;
      const progress = position === null ? null : positionProgress(status.origin, position, status.destination);
      return {
        ...status,
        position,
        progress_percent: progress ?? status.progress_percent,
        aircraft_type: status.aircraft_type ?? aircraft[0]?.aircraftType ?? null,
      };
    } catch {
      return status;
    }
  }

  return {
    async search(ident, date) {
      const airline = supportedAirline(ident.airline);
      if (airline === null) throw new UnsupportedAirlineError(ident.airline);
      const query = { airline, number: ident.number, date };
      const body = await feed.status(query, SEARCH);
      if (body === null) return [];
      const found = parseAirlineStatus(query, body, now);
      if (found.length > 0) return found;
      const fromSchedule: FlightStatus[] = [];
      for (const route of listedRoutes(query, body)) {
        const leg = await scheduled(route);
        if (leg !== null) fromSchedule.push(leg);
      }
      return fromSchedule.sort((a, b) => a.times.out.scheduled.localeCompare(b.times.out.scheduled));
    },
    async refresh(flightId, options) {
      const key = parseFlightKeyId(flightId);
      if (key === null) return null;
      const refreshOptions: FeedOptions =
        options?.unappliedSince === undefined ? REFRESH : { ...REFRESH, unappliedSince: options.unappliedSince };
      const matches = await legs(key, refreshOptions);
      const leg =
        matches.find(
          (candidate) =>
            (key.origin === null || candidate.origin.code === key.origin) &&
            (key.destination === null || candidate.destination.code === key.destination),
        ) ?? null;
      if (leg !== null) return withPosition(leg);
      const route = scheduleQuery(key);
      return route === null ? null : scheduled(route);
    },
    inboundFor(status) {
      return tailInbound.inboundFor(status);
    },
  };
}
