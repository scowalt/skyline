import { UpstreamError } from "./adsb";
import { isAuthorized } from "./auth";
import type { Context } from "./context";
import {
  deleteFlight,
  deleteLiveActivityToken,
  findFlight,
  findFlightByFaFlightId,
  findFlightByIdentDate,
  flightsDepartingSince,
  insertFlight,
  mergeFlightDetails,
  saveMovedFlight,
  upsertDevice,
  upsertLiveActivityToken,
  type StoredFlight,
} from "./db";
import { reportError, reportIncident } from "./errorTracking";
import { errorResponse, json, noContent } from "./http";
import {
  parseAddFlight,
  parseDeviceRegistration,
  parseFlightQuery,
  parseLiveActivityRegistration,
  parseMoveFlight,
  type AddFlightRequest,
  type FlightChoice,
  type Parsed,
} from "./requests";
import { SUPPORTED_AIRLINE_NAMES, UnsupportedAirlineError } from "./lookup";
import { parseRelayResults, recordRelayResults, waitForRelayRequests } from "./relay";
import { activityContent, endPayload, updatePayload } from "./liveActivity";
import { nativeError } from "./nativeErrors";
import { createNotifier } from "./notifier";
import { pollNow } from "./poller";
import { resolvedPollDecision, unresolvedPollDecision } from "./schedule";
import { flightLookupFor } from "./services";
import { DAY, toIso } from "./time";
import { RECENT_PAST, newFlightId, toTrackedFlight, visibleFlights } from "./tracked";
import { parseIdent, type FlightIdent } from "./ident";
import type { FlightStatus } from "./types";

type Handler = (context: Context, request: Request, url: URL, id: string) => Promise<Response>;

interface Route {
  method: string;
  pattern: RegExp;
  handler: Handler;
}

const FLIGHT_ID = "([A-Za-z0-9_]+)";

const routes: Route[] = [
  { method: "GET", pattern: /^\/v1\/flights$/, handler: listFlights },
  { method: "POST", pattern: /^\/v1\/flights$/, handler: addFlight },
  { method: "GET", pattern: /^\/v1\/flights\/search$/, handler: searchFlights },
  { method: "PATCH", pattern: new RegExp(`^/v1/flights/${FLIGHT_ID}$`), handler: moveFlight },
  { method: "POST", pattern: new RegExp(`^/v1/flights/${FLIGHT_ID}/refresh$`), handler: refreshFlight },
  { method: "DELETE", pattern: new RegExp(`^/v1/flights/${FLIGHT_ID}$`), handler: removeFlight },
  { method: "POST", pattern: /^\/v1\/devices$/, handler: registerDevice },
  { method: "POST", pattern: /^\/v1\/native-errors$/, handler: nativeError },
  { method: "POST", pattern: new RegExp(`^/v1/flights/${FLIGHT_ID}/live-activity$`), handler: registerLiveActivity },
  { method: "DELETE", pattern: new RegExp(`^/v1/flights/${FLIGHT_ID}/live-activity$`), handler: removeLiveActivity },
  { method: "GET", pattern: /^\/v1\/relay\/requests$/, handler: relayRequests },
  { method: "POST", pattern: /^\/v1\/relay\/results$/, handler: relayResults },
];

export async function handleRequest(request: Request, context: Context): Promise<Response> {
  try {
    return await routeRequest(request, context);
  } catch (error) {
    console.error("Request failed", error);
    await reportError(context, { kind: "fetch", method: request.method, url: request.url }, error);
    return errorResponse(500, "internal_error");
  }
}

async function routeRequest(request: Request, context: Context): Promise<Response> {
  const url = new URL(request.url);
  if (request.method === "GET" && url.pathname === "/health") {
    return json({ ok: true, service: "skyline-worker" });
  }
  if (!url.pathname.startsWith("/v1/")) return errorResponse(404, "not_found");
  if (!(await isAuthorized(request, context.env.SKYLINE_API_TOKEN))) return errorResponse(401, "unauthorized");

  const matching = routes.filter((route) => route.pattern.test(url.pathname));
  const route = matching.find((candidate) => candidate.method === request.method);
  if (route === undefined) {
    return matching.length > 0 ? errorResponse(405, "method_not_allowed") : errorResponse(404, "not_found");
  }
  const id = route.pattern.exec(url.pathname)?.[1] ?? "";
  try {
    return await route.handler(context, request, url, id);
  } catch (error) {
    if (error instanceof UpstreamError) {
      const report = reportIncident(context, "FlightLookupUnavailable", error.status === 0 ? "unavailable" : "upstream_response");
      if (context.waitUntil) context.waitUntil(report);
      else await report;
      return errorResponse(502, "upstream_unavailable", "The airline did not answer. Try again shortly.");
    }
    if (error instanceof UnsupportedAirlineError) {
      return errorResponse(422, "unsupported_airline", `${error.message} Supported: ${SUPPORTED_AIRLINE_NAMES.join(", ")}.`);
    }
    throw error;
  }
}

async function readJson(request: Request): Promise<Parsed<unknown>> {
  try {
    return { ok: true, value: await request.json() };
  } catch {
    return { ok: false, message: "Body must be valid JSON." };
  }
}

async function parsedBody<T>(request: Request, parse: (raw: unknown) => Parsed<T>): Promise<Parsed<T>> {
  const body = await readJson(request);
  return body.ok ? parse(body.value) : body;
}

function invalid(message: string): Response {
  return errorResponse(400, "invalid_request", message);
}

async function listFlights(context: Context): Promise<Response> {
  const earliest = toIso(context.now - RECENT_PAST - DAY).slice(0, 10);
  const flights = visibleFlights(await flightsDepartingSince(context.env.DB, earliest), context.now);
  return json({ flights: flights.map(toTrackedFlight) });
}

async function searchFlights(context: Context, _request: Request, url: URL): Promise<Response> {
  const query = parseFlightQuery(url.searchParams);
  if (!query.ok) return invalid(query.message);
  const matches = await flightLookupFor(context).search(query.value.ident, query.value.date);
  return json({ matches });
}

async function existingFlight(context: Context, request: AddFlightRequest): Promise<StoredFlight | null> {
  const db = context.env.DB;
  const byIdent = await findFlightByIdentDate(db, request.ident.normalized, request.date);
  if (byIdent !== null || request.faFlightId === null) return byIdent;
  return findFlightByFaFlightId(db, request.faFlightId);
}

async function mergedResponse(context: Context, flight: StoredFlight, request: AddFlightRequest): Promise<Response> {
  await mergeFlightDetails(context.env.DB, flight.id, request.details, context.now);
  const merged = (await findFlight(context.env.DB, flight.id)) ?? flight;
  if (merged.status !== null && merged.seat !== flight.seat) {
    const content = activityContent(merged.status, merged.inbound, merged.seat, context.now);
    await createNotifier(context).updateActivity(merged.id, updatePayload(content, context.now));
  }
  return json({ flight: toTrackedFlight(merged) }, 200);
}

/**
 * The airline's record for the chosen flight, or null when it has none (or didn't answer and `force` is set).
 * When the search has nothing but the route is known (`routeId`, a flight key like `UA1659:2026-12-04:ORD:EWR`),
 * the lookup's refresh is asked too, which for United falls back to the published schedule.
 */
async function chosenStatus(context: Context, choice: FlightChoice, routeId: string | null = null): Promise<FlightStatus | null> {
  const lookup = flightLookupFor(context);
  try {
    const matches = await lookup.search(choice.ident, choice.date);
    const found =
      choice.faFlightId === null
        ? (matches[0] ?? null)
        : (matches.find((match) => match.fa_flight_id === choice.faFlightId) ?? null);
    const id = choice.faFlightId ?? routeId;
    return found ?? (id === null ? null : await lookup.refresh(id));
  } catch (error) {
    if (choice.force && (error instanceof UpstreamError || error instanceof UnsupportedAirlineError)) return null;
    throw error;
  }
}

/** The flight key for `ident` on `date` along the route `status` flew, if it has one. */
function routeId(ident: FlightIdent, date: string, status: FlightStatus | null): string | null {
  if (status === null) return null;
  return `${ident.normalized}:${date}:${status.origin.code}:${status.destination.code}`;
}

async function refetchFlight(context: Context, flight: StoredFlight, move: FlightChoice): Promise<Response> {
  if (flight.status !== null) {
    await pollNow(context, flight);
    return json({ flight: toTrackedFlight((await findFlight(context.env.DB, flight.id)) ?? flight) });
  }
  const status = await chosenStatus(context, { ...move, force: true });
  if (status === null) return json({ flight: toTrackedFlight(flight) });
  const found: StoredFlight = {
    ...flight,
    faFlightId: status.fa_flight_id ?? flight.faFlightId,
    status,
    ...pollState(context, flight.flightDate, status),
    updatedAt: context.now,
  };
  if (!(await saveMovedFlight(context.env.DB, found))) return alreadyTracked(move);
  return json({ flight: toTrackedFlight(found) });
}

function flightNotFound(choice: FlightChoice): Response {
  return errorResponse(404, "flight_not_found", `The airline has no ${choice.ident.normalized} on ${choice.date}.`);
}

function pollState(context: Context, date: string, status: FlightStatus | null) {
  const { now } = context;
  const decision = status === null ? unresolvedPollDecision(date, now) : resolvedPollDecision(status, null, now);
  return {
    nextPollAt: decision.kind === "poll" ? now + decision.afterSeconds : now,
    archived: decision.kind === "archive",
    lastPolledAt: status === null ? null : now,
  };
}

function newFlight(context: Context, request: AddFlightRequest, status: FlightStatus | null): StoredFlight {
  const { now } = context;
  return {
    id: newFlightId(),
    faFlightId: status?.fa_flight_id ?? request.faFlightId,
    ident: request.ident.normalized,
    flightDate: request.date,
    source: request.source,
    confirmationCode: request.details.confirmationCode,
    seat: request.details.seat || null,
    notes: request.details.notes,
    status,
    inbound: null,
    ...pollState(context, request.date, status),
    baselines: { departure: null, arrival: null, inboundProjection: null },
    movedFrom: [],
    createdAt: now,
    updatedAt: now,
  };
}

async function addFlight(context: Context, request: Request): Promise<Response> {
  const parsed = await parsedBody(request, parseAddFlight);
  if (!parsed.ok) return invalid(parsed.message);
  const add = parsed.value;

  const existing = await existingFlight(context, add);
  if (existing !== null) return mergedResponse(context, existing, add);

  const status = await chosenStatus(context, add);
  if (status === null && !add.force) return flightNotFound(add);

  if (status !== null && status.fa_flight_id !== null) {
    const sameFlight = await findFlightByFaFlightId(context.env.DB, status.fa_flight_id);
    if (sameFlight !== null) return mergedResponse(context, sameFlight, add);
  }

  const flight = newFlight(context, add, status);
  if (await insertFlight(context.env.DB, flight)) return json({ flight: toTrackedFlight(flight) }, 201);
  const racer = await existingFlight(context, { ...add, faFlightId: flight.faFlightId });
  return racer === null ? errorResponse(409, "conflict") : mergedResponse(context, racer, add);
}

/**
 * Points a tracked flight at the flight the user was rebooked onto, keeping its ID, booking details
 * and a record of where it was. The seat was on the old flight, so it is cleared. Alerts start over,
 * and any Live Activity for the old flight ends; the usual start window brings one back for the new flight.
 */
async function moveFlight(context: Context, request: Request, _url: URL, id: string): Promise<Response> {
  const parsed = await parsedBody(request, parseMoveFlight);
  if (!parsed.ok) return invalid(parsed.message);
  const move = parsed.value;
  const db = context.env.DB;

  const flight = await findFlight(db, id);
  if (flight === null) return errorResponse(404, "not_found");
  const same = flight.ident === move.ident.normalized && flight.flightDate === move.date;
  if (same) return refetchFlight(context, flight, move);

  const route = routeId(move.ident, move.date, flight.status);
  const status = await chosenStatus(context, move, route);
  if (status === null && !move.force) return flightNotFound(move);
  // An unpublished flight keeps the old route as its key, so polling can find it in the schedule.
  const faFlightId = status?.fa_flight_id ?? move.faFlightId ?? route;
  const taken =
    (await findFlightByIdentDate(db, move.ident.normalized, move.date)) ??
    (faFlightId === null ? null : await findFlightByFaFlightId(db, faFlightId));
  if (taken !== null && taken.id !== flight.id) return alreadyTracked(move);

  if (flight.status !== null) {
    const content = activityContent(flight.status, flight.inbound, flight.seat, context.now);
    await createNotifier(context).endActivity(flight.id, endPayload(content, context.now));
  }
  const moved: StoredFlight = {
    ...flight,
    faFlightId,
    ident: move.ident.normalized,
    flightDate: move.date,
    seat: null,
    status,
    inbound: null,
    ...pollState(context, move.date, status),
    baselines: { departure: null, arrival: null, inboundProjection: null },
    movedFrom: [...flight.movedFrom, { ident: flight.ident, flight_date: flight.flightDate }],
    updatedAt: context.now,
  };
  if (!(await saveMovedFlight(db, moved))) return alreadyTracked(move);
  return json({ flight: toTrackedFlight(moved) });
}

function alreadyTracked(choice: FlightChoice): Response {
  return errorResponse(409, "already_tracked", `${choice.ident.normalized} on ${choice.date} is already tracked.`);
}

async function refreshFlight(context: Context, _request: Request, _url: URL, id: string): Promise<Response> {
  const flight = await findFlight(context.env.DB, id);
  if (flight === null) return errorResponse(404, "not_found");
  const ident = parseIdent(flight.ident);
  if (flight.status === null && ident === null) return json({ flight: toTrackedFlight(flight) });
  return refetchFlight(context, flight, {
    ident: ident ?? { airline: "", number: "", normalized: flight.ident },
    date: flight.flightDate,
    faFlightId: flight.faFlightId,
    force: true,
  });
}

async function removeFlight(context: Context, _request: Request, _url: URL, id: string): Promise<Response> {
  return (await deleteFlight(context.env.DB, id)) ? noContent() : errorResponse(404, "not_found");
}

async function registerDevice(context: Context, request: Request): Promise<Response> {
  const parsed = await parsedBody(request, parseDeviceRegistration);
  if (!parsed.ok) return invalid(parsed.message);
  const device = parsed.value;
  await upsertDevice(
    context.env.DB,
    {
      id: device.deviceId,
      apnsToken: device.apnsToken,
      liveActivityStartToken: device.liveActivityStartToken,
      environment: device.environment,
    },
    context.now,
  );
  return noContent();
}

async function registerLiveActivity(context: Context, request: Request, _url: URL, id: string): Promise<Response> {
  const parsed = await parsedBody(request, parseLiveActivityRegistration);
  if (!parsed.ok) return invalid(parsed.message);
  if ((await findFlight(context.env.DB, id)) === null) return errorResponse(404, "not_found");
  await upsertLiveActivityToken(context.env.DB, id, parsed.value.deviceId, parsed.value.pushToken, context.now);
  return noContent();
}

async function removeLiveActivity(context: Context, _request: Request, url: URL, id: string): Promise<Response> {
  const deviceId = url.searchParams.get("device_id");
  if (deviceId === null || deviceId === "") return invalid("device_id is required.");
  await deleteLiveActivityToken(context.env.DB, id, deviceId);
  return noContent();
}

async function relayRequests(context: Context, _request: Request, url: URL): Promise<Response> {
  const waitSeconds = Number(url.searchParams.get("wait") ?? "0");
  const waitMs = Number.isFinite(waitSeconds) && waitSeconds > 0 ? waitSeconds * 1000 : 0;
  return json(await waitForRelayRequests(context.env.DB, context.now, waitMs, context.sleep));
}

async function relayResults(context: Context, request: Request): Promise<Response> {
  const body = await readJson(request);
  const results = body.ok ? parseRelayResults(body.value) : null;
  if (results === null) {
    return invalid("Body must be {\"results\": [{\"key\", \"status\", \"body\"}], \"fetches\": [{\"url\", \"status\", \"body\"}]}.");
  }
  await recordRelayResults(context.env.DB, results, context.now);
  return noContent();
}
