import { readFileSync } from "node:fs";
import { join } from "node:path";
import type { FlightStatus } from "../../src/types";

const REPO_ROOT = join(import.meta.dir, "..", "..", "..");

export function loadJson<T>(path: string): T {
  const value: unknown = JSON.parse(readFileSync(path, "utf8"));
  return value as T;
}

export function sharedFixture<T>(name: string): T {
  return loadJson<T>(join(REPO_ROOT, "fixtures", name));
}

export function workerFixture<T>(name: string): T {
  return loadJson<T>(join(import.meta.dir, "..", "fixtures", name));
}

export type AeroFlight = Record<string, unknown>;

export function aeroFlights(): AeroFlight[] {
  return workerFixture<{ flights: AeroFlight[] }>("aeroapi-flights-ua123.json").flights;
}

export function aeroFlight(faFlightId = "UAL123-1796000000-airline-0123"): AeroFlight {
  const flight = aeroFlights().find((candidate) => candidate["fa_flight_id"] === faFlightId);
  if (flight === undefined) throw new Error(`No AeroAPI fixture flight ${faFlightId}`);
  return flight;
}

export function expectedStatus(): FlightStatus {
  const response = sharedFixture<{ flights: { status: FlightStatus }[] }>("flights-response.json");
  const first = response.flights[0];
  if (first === undefined) throw new Error("flights-response.json has no flights");
  return first.status;
}

type StatusOverrides = Omit<Partial<FlightStatus>, "origin" | "destination" | "times"> & {
  origin?: Partial<FlightStatus["origin"]>;
  destination?: Partial<FlightStatus["destination"]>;
  times?: { [K in keyof FlightStatus["times"]]?: Partial<FlightStatus["times"][K]> };
};

export function scheduledStatus(overrides: StatusOverrides = {}): FlightStatus {
  const base = expectedStatus();
  const unflown = {
    ...base,
    status_text: "Scheduled",
    progress_percent: 0,
    position: null,
    times: {
      out: { scheduled: "2026-12-01T18:00:00Z", estimated: null, actual: null },
      off: { scheduled: "2026-12-01T18:15:00Z", estimated: null, actual: null },
      on: { scheduled: "2026-12-01T20:45:00Z", estimated: null, actual: null },
      in: { scheduled: "2026-12-01T21:00:00Z", estimated: null, actual: null },
    },
  };
  const times = overrides.times ?? {};
  return {
    ...unflown,
    ...overrides,
    origin: { ...unflown.origin, ...overrides.origin },
    destination: { ...unflown.destination, ...overrides.destination },
    times: {
      out: { ...unflown.times.out, ...times.out },
      off: { ...unflown.times.off, ...times.off },
      on: { ...unflown.times.on, ...times.on },
      in: { ...unflown.times.in, ...times.in },
    },
  };
}

export function at(iso: string): number {
  return Math.floor(Date.parse(iso) / 1000);
}
