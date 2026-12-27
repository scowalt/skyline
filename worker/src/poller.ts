import { UpstreamError } from "./adsb";
import { matchesFlightKeyId } from "./airlines";
import { statusAlerts, type Alert } from "./alerts";
import type { Context } from "./context";
import {
  activeResolvedFlights,
  deferPoll,
  dueFlights,
  findFlightByFaFlightId,
  listDevices,
  liveActivityTokens,
  savePollResult,
  type StoredFlight,
} from "./db";
import { reportIncident } from "./errorTracking";
import { parseIdent } from "./ident";
import {
  activityAttributes,
  activityContent,
  endPayload,
  sameActivityContent,
  startPayload,
  updatePayload,
} from "./liveActivity";
import { UnsupportedAirlineError, type FlightLookup } from "./lookup";
import { createNotifier, type Notifier } from "./notifier";
import { flightPhase, type FlightPhase } from "./phase";
import { dueReminders } from "./reminders";
import { resolvedPollDecision, unresolvedPollDecision, type PollDecision } from "./schedule";
import { flightLookupFor } from "./services";
import { departureAt } from "./status";
import { HOUR, MINUTE, clockTime } from "./time";
import type { FlightStatus, UnixSeconds } from "./types";

export const POLL_BATCH_SIZE = 25;
const TRANSIENT_RETRY = 5 * MINUTE;
const FAILED_RETRY = 30 * MINUTE;
const LIVE_ACTIVITY_START_WINDOW = 4 * HOUR;
const LIVE_PHASES: ReadonlySet<FlightPhase> = new Set(["scheduled", "boarding", "taxiing", "enRoute"]);
const TAIL_INBOUND_PHASES: ReadonlySet<FlightPhase> = new Set(["scheduled", "boarding"]);

function transientRetrySeconds(flight: StoredFlight, now: UnixSeconds): number {
  const decision =
    flight.status === null
      ? unresolvedPollDecision(flight.flightDate, now)
      : resolvedPollDecision(flight.status, flight.inbound, now);
  if (decision.kind !== "poll") return TRANSIENT_RETRY;
  return Math.max(TRANSIENT_RETRY, Math.min(decision.afterSeconds, HOUR));
}

export async function runPollerTick(context: Context): Promise<void> {
  const notifier = createNotifier(context);
  const lookup = flightLookupFor(context);
  for (const flight of await dueFlights(context.env.DB, context.now, POLL_BATCH_SIZE)) {
    try {
      await pollFlight(context, lookup, notifier, flight, true);
    } catch (error) {
      const transient = error instanceof UpstreamError && error.transient;
      const retry = transient ? transientRetrySeconds(flight, context.now) : FAILED_RETRY;
      console.error("Polling a flight failed; retrying in seconds:", retry);
      await deferPoll(context.env.DB, flight.id, context.now + retry);
      if (!transient && !(error instanceof UnsupportedAirlineError)) {
        const database = error instanceof Error && error.message.startsWith("D1_ERROR:");
        await reportIncident(context, "FlightPollFailed", database ? "database" : "unexpected");
      }
    }
  }
  await sendTimedNotifications(context, notifier);
}

export async function pollNow(context: Context, flight: StoredFlight): Promise<void> {
  await pollFlight(context, flightLookupFor(context), createNotifier(context), flight, false);
}

async function refreshedStatus(
  lookup: FlightLookup,
  flight: StoredFlight,
  reuseUnapplied: boolean,
): Promise<FlightStatus | null> {
  const current = flight.status;
  const id = current?.fa_flight_id ?? flight.faFlightId;
  if (id !== null) {
    return (await lookup.refresh(id, reuseUnapplied ? { unappliedSince: flight.lastPolledAt } : undefined)) ?? current;
  }
  const ident = parseIdent(flight.ident);
  if (ident === null) return current;
  const matches = await lookup.search(ident, flight.flightDate);
  return matches[0] ?? current;
}

async function withTailInbound(
  lookup: FlightLookup,
  previous: FlightStatus | null,
  next: FlightStatus,
  now: UnixSeconds,
): Promise<FlightStatus> {
  if (
    next.inbound_fa_flight_id !== null ||
    next.registration === null ||
    next.schedule_only ||
    !TAIL_INBOUND_PHASES.has(flightPhase(next, now))
  ) {
    return next;
  }
  const result = await lookup.inboundFor(next);
  switch (result.kind) {
    case "found":
      return { ...next, inbound_fa_flight_id: result.inboundId };
    case "error":
      return previous?.registration === next.registration && previous.inbound_fa_flight_id !== null
        ? { ...next, inbound_fa_flight_id: previous.inbound_fa_flight_id }
        : next;
    case "none":
      return next;
    default: {
      const _exhaustive: never = result;
      return _exhaustive;
    }
  }
}

async function refreshedInbound(
  lookup: FlightLookup,
  previous: FlightStatus | null,
  next: FlightStatus,
  stored: FlightStatus | null,
  now: UnixSeconds,
): Promise<FlightStatus | null> {
  const inboundId = next.inbound_fa_flight_id;
  if (inboundId === null) return null;
  const current = stored !== null && matchesFlightKeyId(inboundId, stored.fa_flight_id) ? stored : null;
  const decision = resolvedPollDecision(next, current, now);
  const needsFetch =
    (decision.kind === "poll" && decision.includeInbound) || inboundId !== previous?.inbound_fa_flight_id;
  if (!needsFetch) return current;
  try {
    return (await lookup.refresh(inboundId)) ?? current;
  } catch {
    return current;
  }
}

async function storableFaFlightId(context: Context, flight: StoredFlight, status: FlightStatus): Promise<string | null> {
  const candidate = status.fa_flight_id;
  if (candidate === null || candidate === flight.faFlightId) return flight.faFlightId;
  const owner = await findFlightByFaFlightId(context.env.DB, candidate);
  return owner === null ? candidate : flight.faFlightId;
}

function nextPollAt(decision: PollDecision, now: UnixSeconds, fallback: UnixSeconds): UnixSeconds {
  return decision.kind === "poll" ? now + decision.afterSeconds : fallback;
}

async function sendAlerts(notifier: Notifier, flightId: string, alerts: Alert[]): Promise<void> {
  for (const alert of alerts) {
    if (await notifier.claim(flightId, alert.key)) await notifier.alert(flightId, alert);
  }
}

async function pollFlight(
  context: Context,
  lookup: FlightLookup,
  notifier: Notifier,
  flight: StoredFlight,
  reuseUnapplied: boolean,
): Promise<void> {
  const { now } = context;
  const db = context.env.DB;
  const previous = flight.status;
  const refreshed = await refreshedStatus(lookup, flight, reuseUnapplied);

  if (refreshed === null) {
    const decision = unresolvedPollDecision(flight.flightDate, now);
    await savePollResult(db, flight.id, {
      faFlightId: flight.faFlightId,
      status: null,
      inbound: null,
      nextPollAt: nextPollAt(decision, now, flight.nextPollAt),
      archived: decision.kind === "archive",
      baselines: flight.baselines,
      polledAt: now,
    });
    return;
  }

  const next = await withTailInbound(lookup, previous, refreshed, now);
  const inbound = await refreshedInbound(lookup, previous, next, flight.inbound, now);
  const decision = resolvedPollDecision(next, inbound, now);
  const archived = decision.kind === "archive";
  const { alerts, baselines } = statusAlerts({ previous, next, inbound, now, baselines: flight.baselines });

  const seat = await savePollResult(db, flight.id, {
    faFlightId: await storableFaFlightId(context, flight, next),
    status: next,
    inbound,
    nextPollAt: nextPollAt(decision, now, flight.nextPollAt),
    archived,
    baselines,
    polledAt: now,
  });

  await sendAlerts(notifier, flight.id, alerts);

  const content = activityContent(next, inbound, seat, now);
  if (archived) {
    await notifier.endActivity(flight.id, endPayload(content, now));
  } else if (previous !== null && !sameActivityContent(activityContent(previous, flight.inbound, flight.seat, flight.lastPolledAt ?? now), content)) {
    await notifier.updateActivity(flight.id, updatePayload(content, now));
  }
}

function wantsActivityStart(status: FlightStatus, now: UnixSeconds): boolean {
  return (
    !status.schedule_only &&
    LIVE_PHASES.has(flightPhase(status, now)) &&
    now >= departureAt(status) - LIVE_ACTIVITY_START_WINDOW
  );
}

function activityStartAlert(status: FlightStatus): { title: string; body: string } {
  const gate = status.origin.gate === null ? "" : `, gate ${status.origin.gate}`;
  return {
    title: `${status.ident} to ${status.destination.code}`,
    body: `Departs ${clockTime(departureAt(status), status.origin.timezone)} from ${status.origin.code}${gate}.`,
  };
}

async function sendTimedNotifications(context: Context, notifier: Notifier): Promise<void> {
  const { now } = context;
  const db = context.env.DB;
  const devices = await listDevices(db);
  const canStartActivities = devices.some((device) => device.liveActivityStartToken !== null);
  for (const flight of await activeResolvedFlights(db)) {
    const status = flight.status;
    if (status === null) continue;
    await sendAlerts(notifier, flight.id, dueReminders(status, now));
    if (!canStartActivities || !wantsActivityStart(status, now)) continue;
    if ((await liveActivityTokens(db, flight.id)).length > 0) continue;
    if (!(await notifier.claim(flight.id, "la_start"))) continue;
    await notifier.startActivity(
      startPayload(activityAttributes(flight.id, status), activityContent(status, flight.inbound, flight.seat, now), activityStartAlert(status), now),
    );
  }
}
