import { flightPhase, type FlightPhase } from "./phase";
import { arrivalAt, departureAt } from "./status";
import { HOUR, toSeconds } from "./time";
import type { FlightStatus, UnixSeconds } from "./types";

/** The plane flying in to operate the flight. Matches `FlightActivityContent.Inbound` in Core. */
export interface FlightActivityInbound {
  phase: FlightPhase;
  /** The inbound flight's gate arrival. */
  arrival: UnixSeconds;
}

export interface FlightActivityContent {
  phase: FlightPhase;
  departureGate: string | null;
  departureTerminal: string | null;
  arrivalGate: string | null;
  arrivalTerminal: string | null;
  baggageClaim: string | null;
  seat: string | null;
  scheduledDeparture: UnixSeconds;
  departure: UnixSeconds;
  /** `boarding_time` from the airline, or null when it publishes none. */
  airlineBoarding: UnixSeconds | null;
  scheduledArrival: UnixSeconds;
  arrival: UnixSeconds;
  progress: number;
  /** Set only before departure, when the inbound flight is known. */
  inbound: FlightActivityInbound | null;
  updatedAt: UnixSeconds;
}

export interface FlightActivityAttributes {
  flightID: string;
  ident: string;
  originCode: string;
  destinationCode: string;
  originTimezone: string | null;
  destinationTimezone: string | null;
}

const STALE_AFTER = HOUR;

const PRE_DEPARTURE: ReadonlySet<FlightPhase> = new Set(["scheduled", "boarding"]);

export function activityContent(
  status: FlightStatus,
  inbound: FlightStatus | null,
  seat: string | null,
  now: UnixSeconds,
): FlightActivityContent {
  const phase = flightPhase(status, now);
  return {
    phase,
    departureGate: status.origin.gate,
    departureTerminal: status.origin.terminal,
    arrivalGate: status.destination.gate,
    arrivalTerminal: status.destination.terminal,
    baggageClaim: status.destination.baggage_claim,
    seat,
    scheduledDeparture: toSeconds(status.times.out.scheduled),
    departure: departureAt(status),
    airlineBoarding: status.boarding_time === null ? null : toSeconds(status.boarding_time),
    scheduledArrival: toSeconds(status.times.in.scheduled),
    arrival: arrivalAt(status),
    progress: Math.min(1, Math.max(0, (status.progress_percent ?? 0) / 100)),
    inbound:
      inbound === null || !PRE_DEPARTURE.has(phase)
        ? null
        : { phase: flightPhase(inbound, now), arrival: arrivalAt(inbound) },
    updatedAt: now,
  };
}

export function sameActivityContent(a: FlightActivityContent, b: FlightActivityContent): boolean {
  return JSON.stringify({ ...a, updatedAt: 0 }) === JSON.stringify({ ...b, updatedAt: 0 });
}

export function activityAttributes(flightId: string, status: FlightStatus): FlightActivityAttributes {
  return {
    flightID: flightId,
    ident: status.ident,
    originCode: status.origin.code,
    destinationCode: status.destination.code,
    originTimezone: status.origin.timezone,
    destinationTimezone: status.destination.timezone,
  };
}

export function updatePayload(content: FlightActivityContent, now: UnixSeconds) {
  return {
    aps: { timestamp: now, event: "update", "content-state": content, "stale-date": now + STALE_AFTER },
  };
}

export function startPayload(
  attributes: FlightActivityAttributes,
  content: FlightActivityContent,
  alert: { title: string; body: string },
  now: UnixSeconds,
) {
  return {
    aps: {
      timestamp: now,
      event: "start",
      "content-state": content,
      "stale-date": now + STALE_AFTER,
      "attributes-type": "FlightActivityAttributes",
      attributes,
      alert,
    },
  };
}

export function endPayload(content: FlightActivityContent, now: UnixSeconds) {
  return {
    aps: { timestamp: now, event: "end", "content-state": content, "dismissal-date": now + HOUR },
  };
}
