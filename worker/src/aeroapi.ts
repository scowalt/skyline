import type { FetchFn } from "./context";
import { asArray, asObject } from "./json";

export const AEROAPI_BASE = "https://aeroapi.flightaware.com/aeroapi";
const TIMEOUT_MS = 10_000;

export class AeroApiError extends Error {
  constructor(
    readonly status: number,
    readonly transient: boolean,
  ) {
    super(`AeroAPI request failed with status ${status}`);
  }
}

export interface AeroApi {
  flightsByIdent(ident: string, start: string, end: string): Promise<readonly unknown[]>;
  flight(faFlightId: string): Promise<unknown | null>;
  position(faFlightId: string): Promise<unknown | null>;
  airport(code: string): Promise<unknown | null>;
  schedules(startDate: string, endDate: string, airline: string, flightNumber: string): Promise<readonly unknown[]>;
}

function isTransient(status: number): boolean {
  return status === 429 || status >= 500;
}

export function createAeroApi(apiKey: string, fetch: FetchFn): AeroApi {
  async function get(path: string, query: Record<string, string> = {}): Promise<unknown | null> {
    const search = new URLSearchParams(query).toString();
    const url = `${AEROAPI_BASE}${path}${search === "" ? "" : `?${search}`}`;
    let response: Response;
    try {
      response = await fetch(url, {
        headers: { "x-apikey": apiKey, accept: "application/json" },
        signal: AbortSignal.timeout(TIMEOUT_MS),
      });
    } catch {
      throw new AeroApiError(0, true);
    }
    if (response.status === 404) return null;
    if (!response.ok) throw new AeroApiError(response.status, isTransient(response.status));
    try {
      return await response.json();
    } catch {
      throw new AeroApiError(response.status, true);
    }
  }

  const segment = encodeURIComponent;

  return {
    async flightsByIdent(ident, start, end) {
      return asArray(asObject(await get(`/flights/${segment(ident)}`, { start, end }))?.["flights"]);
    },
    async flight(faFlightId) {
      const flights = asArray(asObject(await get(`/flights/${segment(faFlightId)}`))?.["flights"]);
      return flights[0] ?? null;
    },
    async position(faFlightId) {
      return get(`/flights/${segment(faFlightId)}/position`);
    },
    async airport(code) {
      return get(`/airports/${segment(code)}`);
    },
    async schedules(startDate, endDate, airline, flightNumber) {
      const body = await get(`/schedules/${segment(startDate)}/${segment(endDate)}`, {
        airline,
        flight_number: flightNumber,
      });
      return asArray(asObject(body)?.["scheduled"]);
    },
  };
}
