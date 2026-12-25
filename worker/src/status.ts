import { HOUR, MINUTE, toSeconds } from "./time";
import type { EventTimes, FlightStatus, UnixSeconds } from "./types";

export function bestTime(event: EventTimes): UnixSeconds {
  return toSeconds(event.actual ?? event.estimated ?? event.scheduled);
}

export function projectedTime(event: EventTimes): UnixSeconds {
  return toSeconds(event.estimated ?? event.scheduled);
}

export function departureAt(status: FlightStatus): UnixSeconds {
  return bestTime(status.times.out);
}

/** How long before gate departure boarding usually starts. Matches `Boarding.usualLead` in Core. */
export const BOARDING_LEAD = 40 * MINUTE;

export interface Boarding {
  at: UnixSeconds;
  /** The airline published no boarding time, so `at` is `BOARDING_LEAD` before the projected departure. */
  approximate: boolean;
}

export function boardingStart(status: FlightStatus): Boarding {
  return status.boarding_time === null
    ? { at: projectedTime(status.times.out) - BOARDING_LEAD, approximate: true }
    : { at: toSeconds(status.boarding_time), approximate: false };
}

export function arrivalAt(status: FlightStatus): UnixSeconds {
  return bestTime(status.times.in);
}

const GATE_ARRIVAL_GRACE = HOUR;

/**
 * When a landed flight counts as at the gate even if the airline never reports it: an hour after
 * the gate arrival was due. Null before touchdown. Matches `FlightTimes.presumedGateArrival` in Core.
 */
export function presumedGateArrival(status: FlightStatus): UnixSeconds | null {
  const touchdown = status.times.on.actual;
  return touchdown === null ? null : Math.max(toSeconds(touchdown), arrivalAt(status)) + GATE_ARRIVAL_GRACE;
}

export function isAirborne(status: FlightStatus): boolean {
  return status.times.off.actual !== null && status.times.on.actual === null;
}

export function cityOf(endpoint: FlightStatus["origin"]): string {
  return endpoint.city ?? endpoint.name ?? endpoint.code;
}
