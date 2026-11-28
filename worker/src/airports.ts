import type { AeroApi } from "./aeroapi";
import { getCachedAirport, putCachedAirport } from "./db";
import { normalizeAirport, type AirportInfo } from "./normalize";
import type { UnixSeconds } from "./types";

export interface AirportDirectory {
  lookup(code: string): Promise<AirportInfo | null>;
}

export function createAirportDirectory(db: D1Database, api: AeroApi, now: UnixSeconds): AirportDirectory {
  const pending = new Map<string, Promise<AirportInfo | null>>();

  async function load(code: string): Promise<AirportInfo | null> {
    const cached = await getCachedAirport(db, code);
    if (cached !== null) return cached;
    try {
      const airport = normalizeAirport(code, await api.airport(code));
      if (airport !== null) await putCachedAirport(db, airport, now);
      return airport;
    } catch {
      return null;
    }
  }

  return {
    lookup(code) {
      const existing = pending.get(code);
      if (existing !== undefined) return existing;
      const loading = load(code);
      pending.set(code, loading);
      return loading;
    },
  };
}
