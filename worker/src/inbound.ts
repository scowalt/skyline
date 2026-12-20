import { flightKeyId, flightRadarLocalDate, parseFlightRadarLeg, type FlightRadarLeg } from "./airlines";
import type { FetchFn } from "./context";
import { asArray, asObject } from "./json";
import { DAY, toSeconds } from "./time";
import type { FlightStatus } from "./types";

export const FR24_LIST_BASE = "https://api.flightradar24.com/common/v1/flight/list.json";

const TAIL_INBOUND_TIMEOUT_MS = 10_000;

export type TailInboundResult =
  | { kind: "found"; inboundId: string }
  | { kind: "none" }
  | { kind: "error" };

export interface TailInboundSource {
  inboundFor(status: FlightStatus): Promise<TailInboundResult>;
}

export function parseFlightRadar24Inbound(body: unknown, status: FlightStatus): string | null {
  const response = asObject(asObject(asObject(body)?.["result"])?.["response"]);
  const entries = asArray(response?.["data"]);
  const targetDep = toSeconds(status.times.out.scheduled);
  const targetOrigin = status.origin.code.toUpperCase();

  const matching: FlightRadarLeg[] = [];
  for (const raw of entries) {
    const candidate = parseFlightRadarLeg(raw);
    if (candidate === null) continue;
    if (candidate.destination !== targetOrigin) continue;
    if (candidate.scheduledDeparture >= targetDep) continue;
    if (targetDep - candidate.scheduledDeparture > DAY) continue;
    matching.push(candidate);
  }
  if (matching.length === 0) return null;

  const active = matching.filter((candidate) => !candidate.cancelled);
  const pool = active.length > 0 ? active : matching;
  const best = pool.reduce<FlightRadarLeg | null>(
    (latest, candidate) => (latest === null || candidate.scheduledDeparture > latest.scheduledDeparture ? candidate : latest),
    null,
  );
  if (best === null) return null;

  return flightKeyId({
    airline: best.airline,
    number: best.number,
    date: flightRadarLocalDate(best.scheduledDeparture, best.origin, best.originTzOffset),
    origin: best.origin,
    destination: best.destination,
  });
}

export function createTailInboundSource(fetch: FetchFn): TailInboundSource {
  return {
    async inboundFor(status) {
      if (status.registration === null) return { kind: "none" };
      const url = `${FR24_LIST_BASE}?query=${encodeURIComponent(status.registration)}&fetchBy=reg&limit=50`;
      try {
        const response = await fetch(url, {
          headers: { accept: "application/json" },
          signal: AbortSignal.timeout(TAIL_INBOUND_TIMEOUT_MS),
        });
        if (response.status !== 200) return { kind: "error" };
        const body: unknown = await response.json();
        const inboundId = parseFlightRadar24Inbound(body, status);
        return inboundId === null ? { kind: "none" } : { kind: "found", inboundId };
      } catch {
        return { kind: "error" };
      }
    },
  };
}
