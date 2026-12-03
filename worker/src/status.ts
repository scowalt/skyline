import { MINUTE, toSeconds } from "./time";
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

export function arrivedAt(status: FlightStatus): UnixSeconds | null {
  const arrival = status.times.in.actual ?? status.times.on.actual;
  return arrival === null ? null : toSeconds(arrival);
}

export function isAirborne(status: FlightStatus): boolean {
  return status.times.off.actual !== null && status.times.on.actual === null;
}

export function cityOf(endpoint: FlightStatus["origin"]): string {
  return endpoint.city ?? endpoint.name ?? endpoint.code;
}
