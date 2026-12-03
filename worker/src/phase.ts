import { boardingStart } from "./status";
import type { FlightStatus, UnixSeconds } from "./types";

export type FlightPhase =
  | "scheduled"
  | "boarding"
  | "taxiing"
  | "enRoute"
  | "landed"
  | "arrived"
  | "cancelled"
  | "diverted";

export function flightPhase(status: FlightStatus, now: UnixSeconds): FlightPhase {
  const { times } = status;
  if (status.cancelled) return "cancelled";
  if (status.diverted) return "diverted";
  if (times.in.actual !== null) return "arrived";
  if (times.on.actual !== null) return "landed";
  if (times.off.actual !== null) return "enRoute";
  if (times.out.actual !== null) return "taxiing";
  if (now >= boardingStart(status).at) return "boarding";
  return "scheduled";
}
