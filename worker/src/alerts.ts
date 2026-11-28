import { cityOf, projectedTime } from "./status";
import { HOUR, MINUTE, clockTime, describeDuration, toSeconds } from "./time";
import type { DelayBaselines, Endpoint, FlightStatus, UnixSeconds } from "./types";

export type AlertKind =
  | "gate_change"
  | "terminal_change"
  | "delay"
  | "inbound_delay"
  | "check_in"
  | "boarding"
  | "landed"
  | "cancelled"
  | "diverted";

export interface Alert {
  kind: AlertKind;
  key: string;
  title: string;
  body: string;
}

export interface StatusAlertInput {
  previous: FlightStatus | null;
  next: FlightStatus;
  inbound: FlightStatus | null;
  now: UnixSeconds;
  baselines: DelayBaselines;
}

export interface StatusAlertResult {
  alerts: Alert[];
  baselines: DelayBaselines;
}

export const SIGNIFICANT_SHIFT = 10 * MINUTE;
export const MINIMUM_TURN = 35 * MINUTE;
const FIRST_GATE_WINDOW = 3 * HOUR;

type Side = "origin" | "destination";

const sideVerb: Record<Side, string> = { origin: "departing from", destination: "arriving at" };

function sentence(text: string): string {
  return `${text.charAt(0).toUpperCase()}${text.slice(1)}.`;
}

function endpointAlerts(
  ident: string,
  side: Side,
  previous: Endpoint | null,
  next: Endpoint,
  firstGateWindowOpen: boolean,
): Alert[] {
  const alerts: Alert[] = [];
  const verb = sideVerb[side];
  const previousGate = previous?.gate ?? null;
  if (next.gate !== null && previousGate !== null && next.gate !== previousGate) {
    alerts.push({
      kind: "gate_change",
      key: `gate:${side}:${previousGate}>${next.gate}`,
      title: `${ident} gate change`,
      body: sentence(`now ${verb} gate ${next.gate} (was ${previousGate})`),
    });
  } else if (next.gate !== null && previousGate === null && firstGateWindowOpen) {
    alerts.push({
      kind: "gate_change",
      key: `gate:${side}:>${next.gate}`,
      title: `${ident} gate assigned`,
      body: sentence(`${verb} gate ${next.gate}`),
    });
  }
  const previousTerminal = previous?.terminal ?? null;
  if (next.terminal !== null && previousTerminal !== null && next.terminal !== previousTerminal) {
    alerts.push({
      kind: "terminal_change",
      key: `terminal:${side}:${previousTerminal}>${next.terminal}`,
      title: `${ident} terminal change`,
      body: sentence(`now ${verb} terminal ${next.terminal} (was ${previousTerminal})`),
    });
  }
  return alerts;
}

function lateness(seconds: number): string {
  if (Math.abs(seconds) < MINUTE) return "on time";
  return `${describeDuration(seconds)} ${seconds > 0 ? "late" : "early"}`;
}

interface ShiftCheck {
  estimate: UnixSeconds;
  scheduled: UnixSeconds;
  baseline: UnixSeconds | null;
}

function shifted({ estimate, scheduled, baseline }: ShiftCheck): boolean {
  return Math.abs(estimate - (baseline ?? scheduled)) >= SIGNIFICANT_SHIFT;
}

function departureDelay(status: FlightStatus, baseline: UnixSeconds | null): Alert | null {
  const out = status.times.out;
  if (out.actual !== null) return null;
  const check = { estimate: projectedTime(out), scheduled: toSeconds(out.scheduled), baseline };
  if (!shifted(check)) return null;
  const later = check.estimate > (baseline ?? check.scheduled);
  const clock = clockTime(check.estimate, status.origin.timezone);
  return {
    kind: "delay",
    key: `delay:departure:${check.estimate}`,
    title: later ? `${status.ident} delayed` : `${status.ident} departing earlier`,
    body: `Now departing at ${clock}, ${lateness(check.estimate - check.scheduled)}.`,
  };
}

function arrivalDelay(status: FlightStatus, baseline: UnixSeconds | null): Alert | null {
  const { off, on } = status.times;
  if (off.actual === null || on.actual !== null) return null;
  const check = { estimate: projectedTime(status.times.in), scheduled: toSeconds(status.times.in.scheduled), baseline };
  if (!shifted(check)) return null;
  const later = check.estimate > (baseline ?? check.scheduled);
  const clock = clockTime(check.estimate, status.destination.timezone);
  return {
    kind: "delay",
    key: `delay:arrival:${check.estimate}`,
    title: later ? `${status.ident} arriving later` : `${status.ident} arriving earlier`,
    body: `Now arriving at ${clock}, ${lateness(check.estimate - check.scheduled)}.`,
  };
}

export function inboundProjection(status: FlightStatus, inbound: FlightStatus | null): UnixSeconds | null {
  if (inbound === null || inbound.fa_flight_id !== status.inbound_fa_flight_id) return null;
  if (inbound.times.in.actual !== null || status.times.out.actual !== null) return null;
  return projectedTime(inbound.times.in) + MINIMUM_TURN;
}

function inboundDelay(
  status: FlightStatus,
  inbound: FlightStatus,
  projection: UnixSeconds,
): Alert {
  const landing = clockTime(projectedTime(inbound.times.in), status.origin.timezone);
  const departure = clockTime(projection, status.origin.timezone);
  return {
    kind: "inbound_delay",
    key: `inbound_delay:${projection}`,
    title: `${status.ident} inbound plane late`,
    body: `Your plane from ${cityOf(inbound.origin)} gets in at ${landing}. Expect to leave around ${departure}.`,
  };
}

function landed(status: FlightStatus): Alert {
  const details = [
    status.destination.gate === null ? null : `gate ${status.destination.gate}`,
    status.destination.baggage_claim === null ? null : `baggage claim ${status.destination.baggage_claim}`,
  ].filter((part): part is string => part !== null);
  const arrivalText = `Landed in ${cityOf(status.destination)}.`;
  return {
    kind: "landed",
    key: "landed",
    title: `${status.ident} landed`,
    body: details.length === 0 ? arrivalText : `${arrivalText} ${sentence(details.join(", "))}`,
  };
}

export function statusAlerts({ previous, next, inbound, now, baselines }: StatusAlertInput): StatusAlertResult {
  const route = `${cityOf(next.origin)} to ${cityOf(next.destination)}`;
  if (next.cancelled) {
    const alerts: Alert[] = previous?.cancelled
      ? []
      : [{ kind: "cancelled", key: "cancelled", title: `${next.ident} cancelled`, body: `Your flight from ${route} is cancelled.` }];
    return { alerts, baselines };
  }

  const alerts: Alert[] = [];
  const updated: DelayBaselines = { ...baselines };

  if (next.diverted && !previous?.diverted) {
    alerts.push({
      kind: "diverted",
      key: "diverted",
      title: `${next.ident} diverted`,
      body: `Your flight to ${cityOf(next.destination)} is diverting.`,
    });
  }

  const firstGateWindowOpen = now >= projectedTime(next.times.out) - FIRST_GATE_WINDOW;
  if (next.times.out.actual === null) {
    alerts.push(...endpointAlerts(next.ident, "origin", previous?.origin ?? null, next.origin, firstGateWindowOpen));
  }
  if (next.times.in.actual === null) {
    alerts.push(
      ...endpointAlerts(next.ident, "destination", previous?.destination ?? null, next.destination, firstGateWindowOpen),
    );
  }

  const departure = departureDelay(next, baselines.departure);
  if (departure !== null) {
    alerts.push(departure);
    updated.departure = projectedTime(next.times.out);
  }

  const arrival = arrivalDelay(next, baselines.arrival);
  if (arrival !== null) {
    alerts.push(arrival);
    updated.arrival = projectedTime(next.times.in);
  }

  const projection = inboundProjection(next, inbound);
  if (
    inbound !== null &&
    projection !== null &&
    projection - projectedTime(next.times.out) >= SIGNIFICANT_SHIFT &&
    (baselines.inboundProjection === null || Math.abs(projection - baselines.inboundProjection) >= SIGNIFICANT_SHIFT)
  ) {
    alerts.push(inboundDelay(next, inbound, projection));
    updated.inboundProjection = projection;
  }

  if (next.times.on.actual !== null && (previous?.times.on.actual ?? null) === null && !next.diverted) {
    alerts.push(landed(next));
  }

  return { alerts, baselines: updated };
}
