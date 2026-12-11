import type { FetchFn } from "./context";
import { asArray, asObject, numberField, stringField, type JsonObject } from "./json";
import type { AircraftPosition, UnixSeconds } from "./types";

export const ADSBDB_BASE = "https://api.adsbdb.com/v0";
export const ADSBLOL_BASE = "https://api.adsb.lol/v2";
const TIMEOUT_MS = 10_000;

export class UpstreamError extends Error {
  constructor(
    readonly source: string,
    readonly status: number,
    readonly transient: boolean,
  ) {
    super(`${source} request failed with status ${status}`);
  }
}

export interface RouteAirport {
  iata: string;
  icao: string | null;
  name: string | null;
  city: string | null;
  latitude: number | null;
  longitude: number | null;
}

export interface Route {
  callsignIcao: string | null;
  airlineIata: string | null;
  airlineIcao: string | null;
  origin: RouteAirport;
  destination: RouteAirport;
}

export interface LiveAircraft {
  hex: string;
  callsign: string | null;
  registration: string | null;
  aircraftType: string | null;
  position: AircraftPosition | null;
}

export interface AdsbSources {
  route(callsign: string): Promise<Route | null>;
  aircraftByCallsign(callsignIcao: string): Promise<LiveAircraft[]>;
  aircraftByRegistration(registration: string): Promise<LiveAircraft[]>;
}

function isTransient(status: number): boolean {
  return status === 0 || status === 429 || status >= 500;
}

async function getJson(fetch: FetchFn, source: string, url: string): Promise<unknown | null> {
  let response: Response;
  try {
    response = await fetch(url, {
      headers: { accept: "application/json", "user-agent": "skyline-worker" },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    });
  } catch {
    throw new UpstreamError(source, 0, true);
  }
  if (response.status === 404) return null;
  if (!response.ok) throw new UpstreamError(source, response.status, isTransient(response.status));
  try {
    return await response.json();
  } catch {
    throw new UpstreamError(source, response.status, true);
  }
}

function routeAirport(raw: JsonObject | null): RouteAirport | null {
  const iata = stringField(raw, "iata_code");
  if (iata === null) return null;
  return {
    iata,
    icao: stringField(raw, "icao_code"),
    name: stringField(raw, "name"),
    city: stringField(raw, "municipality"),
    latitude: numberField(raw, "latitude"),
    longitude: numberField(raw, "longitude"),
  };
}

export function parseRoute(body: unknown): Route | null {
  const route = asObject(asObject(asObject(body)?.["response"])?.["flightroute"]);
  const origin = routeAirport(asObject(route?.["origin"]));
  const destination = routeAirport(asObject(route?.["destination"]));
  if (route === null || origin === null || destination === null) return null;
  const airline = asObject(route["airline"]);
  return {
    callsignIcao: stringField(route, "callsign_icao"),
    airlineIata: stringField(airline, "iata"),
    airlineIcao: stringField(airline, "icao"),
    origin,
    destination,
  };
}

function roundInteger(value: number | null): number | null {
  return value == null ? null : Math.round(value) || 0;
}

export function normalizePosition(position: AircraftPosition): AircraftPosition {
  return {
    ...position,
    altitude_ft: roundInteger(position.altitude_ft),
    groundspeed_kts: roundInteger(position.groundspeed_kts),
    heading: roundInteger(position.heading),
  };
}

function livePosition(raw: JsonObject, now: UnixSeconds): AircraftPosition | null {
  const latitude = numberField(raw, "lat");
  const longitude = numberField(raw, "lon");
  if (latitude === null || longitude === null) return null;
  const altitude = numberField(raw, "alt_baro");
  const seen = numberField(raw, "seen_pos") ?? 0;
  return normalizePosition({
    latitude,
    longitude,
    altitude_ft: altitude,
    groundspeed_kts: numberField(raw, "gs"),
    heading: numberField(raw, "track"),
    timestamp: new Date(Math.round((now - seen) * 1000)).toISOString().replace(/\.\d{3}Z$/, "Z"),
  });
}

export function parseAircraft(body: unknown, now: UnixSeconds): LiveAircraft[] {
  return asArray(asObject(body)?.["ac"]).flatMap((entry) => {
    const raw = asObject(entry);
    const hex = stringField(raw, "hex");
    if (raw === null || hex === null) return [];
    return [
      {
        hex,
        callsign: stringField(raw, "flight"),
        registration: stringField(raw, "r"),
        aircraftType: stringField(raw, "t"),
        position: livePosition(raw, now),
      },
    ];
  });
}

export function createAdsbSources(fetch: FetchFn, now: UnixSeconds): AdsbSources {
  const segment = encodeURIComponent;
  return {
    async route(callsign) {
      return parseRoute(await getJson(fetch, "adsbdb", `${ADSBDB_BASE}/callsign/${segment(callsign)}`));
    },
    async aircraftByCallsign(callsignIcao) {
      return parseAircraft(await getJson(fetch, "adsb.lol", `${ADSBLOL_BASE}/callsign/${segment(callsignIcao)}`), now);
    },
    async aircraftByRegistration(registration) {
      return parseAircraft(await getJson(fetch, "adsb.lol", `${ADSBLOL_BASE}/reg/${segment(registration)}`), now);
    },
  };
}
