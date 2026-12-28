import { matchesFlightKeyId } from "./airlines";
import { DAY, HOUR, MINUTE, startOfDate, toSeconds } from "./time";
import { departureAt, presumedGateArrival } from "./status";
import type { FlightStatus, UnixSeconds } from "./types";

export type PollDecision =
  | { kind: "archive" }
  | { kind: "poll"; afterSeconds: number; includeInbound: boolean };

const FAST_POLL = 5 * MINUTE;
const GATE_WATCH_WINDOW = 3 * DAY;
const ARCHIVE_AFTER_ARRIVAL = 30 * MINUTE;
const STALE_AFTER_SCHEDULED_ARRIVAL = 12 * HOUR;

function poll(afterSeconds: number, includeInbound = false): PollDecision {
  return { kind: "poll", afterSeconds, includeInbound };
}

export function inboundStillFlying(status: FlightStatus, inbound: FlightStatus | null): boolean {
  if (status.inbound_fa_flight_id === null) return false;
  if (inbound === null || !matchesFlightKeyId(status.inbound_fa_flight_id, inbound.fa_flight_id)) return true;
  return inbound.times.in.actual === null;
}

export function resolvedPollDecision(
  status: FlightStatus,
  inbound: FlightStatus | null,
  now: UnixSeconds,
): PollDecision {
  if (status.cancelled) return { kind: "archive" };
  const gateArrival = status.times.in.actual;
  const archiveAt =
    gateArrival === null ? presumedGateArrival(status) : toSeconds(gateArrival) + ARCHIVE_AFTER_ARRIVAL;
  if (archiveAt !== null) return now >= archiveAt ? { kind: "archive" } : poll(FAST_POLL);
  if (now >= toSeconds(status.times.in.scheduled) + STALE_AFTER_SCHEDULED_ARRIVAL) return { kind: "archive" };
  const untilDeparture = departureAt(status) - now;
  if (untilDeparture > GATE_WATCH_WINDOW) return poll(Math.min(6 * HOUR, untilDeparture - GATE_WATCH_WINDOW));
  if (untilDeparture > DAY) return poll(Math.min(HOUR, untilDeparture - DAY));
  const includeInbound = inboundStillFlying(status, inbound);
  if (untilDeparture > 3 * HOUR) return poll(Math.min(30 * MINUTE, untilDeparture - 3 * HOUR), includeInbound);
  return poll(FAST_POLL, includeInbound);
}

export function unresolvedPollDecision(flightDate: string, now: UnixSeconds): PollDecision {
  const day = startOfDate(flightDate);
  if (now >= day + 2 * DAY) return { kind: "archive" };
  return poll(day - now > 2 * DAY ? 6 * HOUR : 30 * MINUTE);
}
