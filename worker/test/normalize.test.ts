import { describe, expect, test } from "bun:test";
import {
  normalizeAirport,
  normalizeFlight,
  normalizePosition,
  normalizeScheduledFlight,
  withAirports,
} from "../src/normalize";
import { aeroFlight, expectedStatus, workerFixture } from "./support/fixtures";

const sfo = normalizeAirport("KSFO", workerFixture("aeroapi-airport-ksfo.json"));
const ewr = normalizeAirport("KEWR", workerFixture("aeroapi-airport-kewr.json"));

describe("AeroAPI /flights normalization", () => {
  test("produces the FlightStatus in fixtures/flights-response.json", () => {
    const status = normalizeFlight(aeroFlight());
    expect(status).not.toBeNull();
    if (status === null) return;
    const located = withAirports(status, sfo, ewr);
    const position = normalizePosition(workerFixture("aeroapi-position.json"));
    expect({ ...located, position }).toEqual(expectedStatus());
  });

  test("fills missing off/on schedules from out/in", () => {
    const raw = { ...aeroFlight(), scheduled_off: null, scheduled_on: null };
    const status = normalizeFlight(raw);
    expect(status?.times.off.scheduled).toBe("2026-12-01T18:00:00Z");
    expect(status?.times.on.scheduled).toBe("2026-12-01T21:00:00Z");
  });

  test("missing optional fields become null", () => {
    const raw: Record<string, unknown> = { ...aeroFlight() };
    for (const key of ["registration", "aircraft_type", "gate_origin", "terminal_destination", "baggage_claim", "progress_percent", "inbound_fa_flight_id", "status"]) {
      delete raw[key];
    }
    const status = normalizeFlight(raw);
    expect(status).toMatchObject({
      registration: null,
      aircraft_type: null,
      status_text: null,
      progress_percent: null,
      inbound_fa_flight_id: null,
      origin: { gate: null, latitude: null },
      destination: { terminal: null, baggage_claim: null },
    });
  });

  test("strips fractional seconds and normalizes offsets to Z", () => {
    const status = normalizeFlight({ ...aeroFlight(), estimated_in: "2026-12-01T15:55:00.000-05:00" });
    expect(status?.times.in.estimated).toBe("2026-12-01T20:55:00Z");
  });

  test("rejects flights without an origin or a schedule", () => {
    expect(normalizeFlight({ ...aeroFlight(), origin: null })).toBeNull();
    expect(normalizeFlight({ ...aeroFlight(), scheduled_out: null, scheduled_off: null })).toBeNull();
    expect(normalizeFlight("nonsense")).toBeNull();
  });

  test("falls back to ICAO codes when IATA is missing", () => {
    const raw = aeroFlight();
    const origin = { ...(raw["origin"] as Record<string, unknown>), code_iata: null };
    expect(normalizeFlight({ ...raw, origin })?.origin.code).toBe("KSFO");
    expect(normalizeFlight({ ...raw, origin })?.origin.icao).toBe("KSFO");
  });
});

describe("AeroAPI /schedules normalization", () => {
  test("produces a schedule-only status with no gates or estimates", () => {
    const { scheduled } = workerFixture<{ scheduled: unknown[] }>("aeroapi-schedules-ua123.json");
    const status = normalizeScheduledFlight(scheduled[0]);
    expect(status).not.toBeNull();
    if (status === null) return;
    expect(withAirports(status, sfo, ewr)).toEqual({
      fa_flight_id: null,
      ident: "UA123",
      ident_icao: "UAL123",
      airline_iata: "UA",
      flight_number: "123",
      aircraft_type: "B39M",
      registration: null,
      status_text: "Scheduled",
      cancelled: false,
      diverted: false,
      progress_percent: 0,
      inbound_fa_flight_id: null,
      schedule_only: true,
      origin: {
        code: "SFO",
        icao: "KSFO",
        name: "San Francisco Int'l",
        city: "San Francisco",
        timezone: "America/Los_Angeles",
        latitude: 37.6189,
        longitude: -122.375,
        terminal: null,
        gate: null,
        baggage_claim: null,
      },
      destination: {
        code: "EWR",
        icao: "KEWR",
        name: "Newark Liberty Intl",
        city: "Newark",
        timezone: "America/New_York",
        latitude: 40.6925,
        longitude: -74.1687,
        terminal: null,
        gate: null,
        baggage_claim: null,
      },
      times: {
        out: { scheduled: "2027-03-10T18:00:00Z", estimated: null, actual: null },
        off: { scheduled: "2027-03-10T18:00:00Z", estimated: null, actual: null },
        on: { scheduled: "2027-03-10T21:00:00Z", estimated: null, actual: null },
        in: { scheduled: "2027-03-10T21:00:00Z", estimated: null, actual: null },
      },
      position: null,
    });
  });
});

describe("AeroAPI position normalization", () => {
  test("converts altitude from hundreds of feet", () => {
    expect(normalizePosition(workerFixture("aeroapi-position.json"))?.altitude_ft).toBe(36000);
  });

  test("returns null without a last position", () => {
    expect(normalizePosition({ last_position: null })).toBeNull();
  });
});
