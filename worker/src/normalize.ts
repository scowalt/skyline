import { asObject, booleanField, numberField, stringField, type JsonObject } from "./json";
import { parseInstant } from "./time";
import type { AircraftPosition, Endpoint, EventTimes, FlightStatus } from "./types";

export interface AirportInfo {
  code: string;
  icao: string | null;
  iata: string | null;
  name: string | null;
  city: string | null;
  timezone: string | null;
  latitude: number | null;
  longitude: number | null;
}

function instantField(source: JsonObject, key: string): string | null {
  const value = stringField(source, key);
  return value === null ? null : parseInstant(value);
}

function eventTimes(raw: JsonObject, name: string, scheduled: string): EventTimes {
  return {
    scheduled,
    estimated: instantField(raw, `estimated_${name}`),
    actual: instantField(raw, `actual_${name}`),
  };
}

function flightEndpoint(raw: JsonObject | null, side: "origin" | "destination", flight: JsonObject): Endpoint | null {
  const icao = stringField(raw, "code_icao");
  const code = stringField(raw, "code_iata") ?? icao ?? stringField(raw, "code");
  if (code === null) return null;
  return {
    code,
    icao,
    name: stringField(raw, "name"),
    city: stringField(raw, "city"),
    timezone: stringField(raw, "timezone"),
    latitude: null,
    longitude: null,
    terminal: stringField(flight, `terminal_${side}`),
    gate: stringField(flight, `gate_${side}`),
    baggage_claim: side === "destination" ? stringField(flight, "baggage_claim") : null,
  };
}

function clampedPercent(value: number | null): number | null {
  return value === null ? null : Math.min(100, Math.max(0, Math.round(value)));
}

export function normalizeFlight(value: unknown): FlightStatus | null {
  const raw = asObject(value);
  if (raw === null) return null;
  const origin = flightEndpoint(asObject(raw["origin"]), "origin", raw);
  const destination = flightEndpoint(asObject(raw["destination"]), "destination", raw);
  const scheduledOut = instantField(raw, "scheduled_out") ?? instantField(raw, "scheduled_off");
  const scheduledIn = instantField(raw, "scheduled_in") ?? instantField(raw, "scheduled_on");
  const ident = stringField(raw, "ident_iata") ?? stringField(raw, "ident");
  if (origin === null || destination === null || scheduledOut === null || scheduledIn === null || ident === null) {
    return null;
  }
  return {
    fa_flight_id: stringField(raw, "fa_flight_id"),
    ident,
    ident_icao: stringField(raw, "ident_icao"),
    airline_iata: stringField(raw, "operator_iata"),
    flight_number: stringField(raw, "flight_number"),
    aircraft_type: stringField(raw, "aircraft_type"),
    registration: stringField(raw, "registration"),
    status_text: stringField(raw, "status"),
    cancelled: booleanField(raw, "cancelled"),
    diverted: booleanField(raw, "diverted"),
    progress_percent: clampedPercent(numberField(raw, "progress_percent")),
    inbound_fa_flight_id: stringField(raw, "inbound_fa_flight_id"),
    schedule_only: false,
    origin,
    destination,
    times: {
      out: eventTimes(raw, "out", scheduledOut),
      off: eventTimes(raw, "off", instantField(raw, "scheduled_off") ?? scheduledOut),
      on: eventTimes(raw, "on", instantField(raw, "scheduled_on") ?? scheduledIn),
      in: eventTimes(raw, "in", scheduledIn),
    },
    position: null,
  };
}

function scheduledEndpoint(raw: JsonObject, side: "origin" | "destination"): Endpoint | null {
  const icao = stringField(raw, `${side}_icao`);
  const code = stringField(raw, `${side}_iata`) ?? icao ?? stringField(raw, side);
  if (code === null) return null;
  return {
    code,
    icao,
    name: null,
    city: null,
    timezone: null,
    latitude: null,
    longitude: null,
    terminal: null,
    gate: null,
    baggage_claim: null,
  };
}

function unscheduled(scheduled: string): EventTimes {
  return { scheduled, estimated: null, actual: null };
}

export function normalizeScheduledFlight(value: unknown): FlightStatus | null {
  const raw = asObject(value);
  if (raw === null) return null;
  const origin = scheduledEndpoint(raw, "origin");
  const destination = scheduledEndpoint(raw, "destination");
  const scheduledOut = instantField(raw, "scheduled_out");
  const scheduledIn = instantField(raw, "scheduled_in");
  const ident = stringField(raw, "ident_iata") ?? stringField(raw, "ident");
  if (origin === null || destination === null || scheduledOut === null || scheduledIn === null || ident === null) {
    return null;
  }
  const identIcao = stringField(raw, "ident_icao");
  return {
    fa_flight_id: stringField(raw, "fa_flight_id"),
    ident,
    ident_icao: identIcao,
    airline_iata: /^[A-Z0-9]{2}(?=\d)/.exec(ident)?.[0] ?? null,
    flight_number: /\d+$/.exec(ident)?.[0] ?? null,
    aircraft_type: stringField(raw, "aircraft_type"),
    registration: null,
    status_text: "Scheduled",
    cancelled: false,
    diverted: false,
    progress_percent: 0,
    inbound_fa_flight_id: null,
    schedule_only: true,
    origin,
    destination,
    times: {
      out: unscheduled(scheduledOut),
      off: unscheduled(scheduledOut),
      on: unscheduled(scheduledIn),
      in: unscheduled(scheduledIn),
    },
    position: null,
  };
}

export function normalizePosition(value: unknown): AircraftPosition | null {
  const raw = asObject(asObject(value)?.["last_position"]);
  const latitude = numberField(raw, "latitude");
  const longitude = numberField(raw, "longitude");
  const timestampText = stringField(raw, "timestamp");
  const timestamp = timestampText === null ? null : parseInstant(timestampText);
  if (latitude === null || longitude === null || timestamp === null) return null;
  const altitudeHundreds = numberField(raw, "altitude");
  return {
    latitude,
    longitude,
    altitude_ft: altitudeHundreds === null ? null : Math.round(altitudeHundreds * 100),
    groundspeed_kts: numberField(raw, "groundspeed"),
    heading: numberField(raw, "heading"),
    timestamp,
  };
}

export function normalizeAirport(requestedCode: string, value: unknown): AirportInfo | null {
  const raw = asObject(value);
  if (raw === null) return null;
  return {
    code: requestedCode,
    icao: stringField(raw, "code_icao"),
    iata: stringField(raw, "code_iata"),
    name: stringField(raw, "name"),
    city: stringField(raw, "city"),
    timezone: stringField(raw, "timezone"),
    latitude: numberField(raw, "latitude"),
    longitude: numberField(raw, "longitude"),
  };
}

function withAirport(endpoint: Endpoint, airport: AirportInfo | null): Endpoint {
  if (airport === null) return endpoint;
  return {
    ...endpoint,
    code: airport.iata ?? endpoint.code,
    icao: endpoint.icao ?? airport.icao,
    name: endpoint.name ?? airport.name,
    city: endpoint.city ?? airport.city,
    timezone: endpoint.timezone ?? airport.timezone,
    latitude: airport.latitude,
    longitude: airport.longitude,
  };
}

export function airportKey(endpoint: Endpoint): string {
  return endpoint.icao ?? endpoint.code;
}

export function withAirports(
  status: FlightStatus,
  origin: AirportInfo | null,
  destination: AirportInfo | null,
): FlightStatus {
  return {
    ...status,
    origin: withAirport(status.origin, origin),
    destination: withAirport(status.destination, destination),
  };
}
