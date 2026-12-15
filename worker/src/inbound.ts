import { flightKeyId, supportedAirline, type FlightKey } from "./airlines";
import { airportByIata } from "./airports";
import type { FetchFn } from "./context";
import { parseIdent } from "./ident";
import { asArray, asObject, numberField, stringField } from "./json";
import { DAY, toSeconds } from "./time";
import type { FlightStatus, UnixSeconds } from "./types";

export const FR24_LIST_BASE = "https://api.flightradar24.com/common/v1/flight/list.json";

const TAIL_INBOUND_TIMEOUT_MS = 10_000;

export type TailInboundResult =
  | { kind: "found"; inboundId: string }
  | { kind: "none" }
  | { kind: "error" };

export interface TailInboundSource {
  inboundFor(status: FlightStatus): Promise<TailInboundResult>;
}

interface CandidateLeg {
  airline: FlightKey["airline"];
  number: string;
  origin: string;
  destination: string;
  originTzOffset: number | null;
  scheduledDeparture: UnixSeconds;
  cancelled: boolean;
}

function candidateLocalDate(scheduledDeparture: UnixSeconds, origin: string, originTzOffset: number | null): string {
  if (originTzOffset !== null) {
    return new Date((scheduledDeparture + originTzOffset) * 1000).toISOString().slice(0, 10);
  }
  const timeZone = airportByIata(origin)?.timezone ?? null;
  if (timeZone !== null) {
    return new Intl.DateTimeFormat("en-CA", {
      timeZone,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    }).format(new Date(scheduledDeparture * 1000));
  }
  return new Date(scheduledDeparture * 1000).toISOString().slice(0, 10);
}

function parseCandidate(raw: unknown): CandidateLeg | null {
  const entry = asObject(raw);
  const identText = stringField(asObject(asObject(entry?.["identification"])?.["number"]), "default");
  if (identText === null) return null;
  const ident = parseIdent(identText);
  if (ident === null) return null;
  const airline = supportedAirline(ident.airline);
  if (airline === null) return null;

  const airport = asObject(entry?.["airport"]);
  const originObj = asObject(airport?.["origin"]);
  const destObj = asObject(airport?.["destination"]);
  const origin = stringField(asObject(originObj?.["code"]), "iata")?.toUpperCase() ?? null;
  const destination = stringField(asObject(destObj?.["code"]), "iata")?.toUpperCase() ?? null;
  const scheduledDeparture = numberField(asObject(asObject(entry?.["time"])?.["scheduled"]), "departure");
  if (origin === null || destination === null || scheduledDeparture === null) return null;

  const originTzOffset = numberField(asObject(originObj?.["timezone"]), "offset");
  const entryStatus = asObject(entry?.["status"]);
  const genericStatusText = stringField(asObject(asObject(entryStatus?.["generic"])?.["status"]), "text");
  const statusText = stringField(entryStatus, "text");
  const cancelled =
    genericStatusText?.toLowerCase() === "canceled" ||
    genericStatusText?.toLowerCase() === "cancelled" ||
    /cancel/i.test(statusText ?? "");

  return {
    airline,
    number: ident.number,
    origin,
    destination,
    originTzOffset,
    scheduledDeparture,
    cancelled,
  };
}

export function parseFlightRadar24Inbound(body: unknown, status: FlightStatus): string | null {
  const response = asObject(asObject(asObject(body)?.["result"])?.["response"]);
  const entries = asArray(response?.["data"]);
  const targetDep = toSeconds(status.times.out.scheduled);
  const targetOrigin = status.origin.code.toUpperCase();

  const matching: CandidateLeg[] = [];
  for (const raw of entries) {
    const candidate = parseCandidate(raw);
    if (candidate === null) continue;
    if (candidate.destination !== targetOrigin) continue;
    if (candidate.scheduledDeparture >= targetDep) continue;
    if (targetDep - candidate.scheduledDeparture > DAY) continue;
    matching.push(candidate);
  }
  if (matching.length === 0) return null;

  const active = matching.filter((candidate) => !candidate.cancelled);
  const pool = active.length > 0 ? active : matching;
  const best = pool.reduce<CandidateLeg | null>(
    (latest, candidate) => (latest === null || candidate.scheduledDeparture > latest.scheduledDeparture ? candidate : latest),
    null,
  );
  if (best === null) return null;

  return flightKeyId({
    airline: best.airline,
    number: best.number,
    date: candidateLocalDate(best.scheduledDeparture, best.origin, best.originTzOffset),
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
