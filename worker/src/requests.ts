import type { ApnsEnvironment, FlightDetails } from "./db";
import { parseIdent, type FlightIdent } from "./ident";
import { asObject, type JsonObject } from "./json";
import { isCalendarDate } from "./time";

export type Parsed<T> = { ok: true; value: T } | { ok: false; message: string };

class InvalidRequest extends Error {}

function fail(message: string): never {
  throw new InvalidRequest(message);
}

function parseWith<T>(read: () => T): Parsed<T> {
  try {
    return { ok: true, value: read() };
  } catch (error) {
    if (error instanceof InvalidRequest) return { ok: false, message: error.message };
    throw error;
  }
}

function bodyObject(body: unknown): JsonObject {
  return asObject(body) ?? fail("Body must be a JSON object.");
}

function optionalString(body: JsonObject, key: string): string | null {
  const value = body[key];
  if (value === undefined || value === null) return null;
  if (typeof value !== "string") fail(`${key} must be a string.`);
  const trimmed = value.trim();
  return trimmed === "" ? null : trimmed;
}

function requiredString(body: JsonObject, key: string): string {
  return optionalString(body, key) ?? fail(`${key} is required.`);
}

function identField(value: string | null): FlightIdent {
  if (value === null) fail("ident is required.");
  return parseIdent(value) ?? fail("ident must look like UA123, UA 123 or UAL123.");
}

function dateField(value: string | null): string {
  if (value === null) fail("date is required.");
  return isCalendarDate(value) ? value : fail("date must be a calendar date in YYYY-MM-DD form.");
}

export interface FlightQuery {
  ident: FlightIdent;
  date: string;
}

export interface FlightChoice extends FlightQuery {
  faFlightId: string | null;
  force: boolean;
}

export interface AddFlightRequest extends FlightChoice {
  source: string;
  details: FlightDetails;
}

function forceField(body: JsonObject): boolean {
  const force = body["force"];
  if (force !== undefined && force !== null && typeof force !== "boolean") fail("force must be a boolean.");
  return force === true;
}

function flightChoice(body: JsonObject): FlightChoice {
  return {
    ident: identField(optionalString(body, "ident")),
    date: dateField(optionalString(body, "date")),
    faFlightId: optionalString(body, "fa_flight_id"),
    force: forceField(body),
  };
}

export function parseAddFlight(raw: unknown): Parsed<AddFlightRequest> {
  return parseWith(() => {
    const body = bodyObject(raw);
    return {
      ...flightChoice(body),
      source: requiredString(body, "source"),
      details: {
        confirmationCode: optionalString(body, "confirmation_code"),
        seat: body["seat"] === "" ? "" : optionalString(body, "seat"),
        notes: optionalString(body, "notes"),
      },
    };
  });
}

export function parseMoveFlight(raw: unknown): Parsed<FlightChoice> {
  return parseWith(() => flightChoice(bodyObject(raw)));
}

export function parseFlightQuery(params: URLSearchParams): Parsed<FlightQuery> {
  return parseWith(() => ({
    ident: identField(params.get("ident")),
    date: dateField(params.get("date")),
  }));
}

export interface DeviceRegistration {
  deviceId: string;
  apnsToken: string;
  liveActivityStartToken: string | null;
  environment: ApnsEnvironment;
}

export function parseDeviceRegistration(raw: unknown): Parsed<DeviceRegistration> {
  return parseWith(() => {
    const body = bodyObject(raw);
    const environment = requiredString(body, "environment");
    if (environment !== "sandbox" && environment !== "production") {
      fail('environment must be "sandbox" or "production".');
    }
    return {
      deviceId: requiredString(body, "device_id"),
      apnsToken: requiredString(body, "apns_token"),
      liveActivityStartToken: optionalString(body, "live_activity_start_token"),
      environment,
    };
  });
}

export interface LiveActivityRegistration {
  deviceId: string;
  pushToken: string;
}

export function parseLiveActivityRegistration(raw: unknown): Parsed<LiveActivityRegistration> {
  return parseWith(() => {
    const body = bodyObject(raw);
    return { deviceId: requiredString(body, "device_id"), pushToken: requiredString(body, "push_token") };
  });
}
