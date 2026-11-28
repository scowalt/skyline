import { describe, expect, test } from "bun:test";
import { createAeroApi } from "../src/aeroapi";
import { createAirportDirectory } from "../src/airports";
import { createFlightLookup, departsOnLocalDate, flightsSearchWindow } from "../src/lookup";
import { parseIdent, type FlightIdent } from "../src/ident";
import { D1Shim } from "./support/d1";
import { aeroFlights, at, scheduledStatus, workerFixture } from "./support/fixtures";
import { FakeNetwork } from "./support/network";

function ua123(): FlightIdent {
  const ident = parseIdent("UA123");
  if (ident === null) throw new Error("UA123 should parse");
  return ident;
}

describe("local departure date matching", () => {
  test("a late-evening Los Angeles departure belongs to the local date, not the UTC date", () => {
    const status = scheduledStatus({ times: { out: { scheduled: "2026-12-02T07:30:00Z" } } });
    expect(departsOnLocalDate(status, "2026-12-01")).toBe(true);
    expect(departsOnLocalDate(status, "2026-12-02")).toBe(false);
  });

  test("an early-morning Tokyo departure belongs to the next local date", () => {
    const status = scheduledStatus({
      origin: { code: "NRT", timezone: "Asia/Tokyo" },
      times: { out: { scheduled: "2026-11-30T23:30:00Z" } },
    });
    expect(departsOnLocalDate(status, "2026-12-01")).toBe(true);
  });

  test("an unknown timezone falls back to UTC", () => {
    const status = scheduledStatus({ origin: { timezone: "Mars/Olympus" }, times: { out: { scheduled: "2026-12-01T23:30:00Z" } } });
    expect(departsOnLocalDate(status, "2026-12-01")).toBe(true);
  });
});

describe("flights search window", () => {
  test("covers the local day on both sides of UTC", () => {
    expect(flightsSearchWindow("2026-12-01", at("2026-11-30T12:00:00Z"))).toEqual({
      start: "2026-11-30T00:00:00Z",
      end: "2026-12-02T11:55:00Z",
    });
  });

  test("returns null beyond AeroAPI's two-day horizon", () => {
    expect(flightsSearchWindow("2026-12-20", at("2026-12-01T00:00:00Z"))).toBeNull();
  });
});

function lookupWith(network: FakeNetwork, now: number) {
  const api = createAeroApi("test-key", network.fetch);
  return createFlightLookup(api, createAirportDirectory(new D1Shim().asD1(), api, now), now);
}

function withAirports(network: FakeNetwork): FakeNetwork {
  return network
    .onJson("GET", /\/airports\/KSFO$/, workerFixture("aeroapi-airport-ksfo.json"))
    .onJson("GET", /\/airports\/KEWR$/, workerFixture("aeroapi-airport-kewr.json"));
}

describe("flight lookup", () => {
  test("picks only the flight departing on the requested local date", async () => {
    const network = withAirports(new FakeNetwork()).onJson("GET", /\/flights\/UA123\?/, { flights: aeroFlights() });
    const matches = await lookupWith(network, at("2026-11-30T12:00:00Z")).search(ua123(), "2026-12-01");
    expect(matches.map((match) => match.fa_flight_id)).toEqual(["UAL123-1796000000-airline-0123"]);
    const request = network.requests[0];
    expect(request?.headers.get("x-apikey")).toBe("test-key");
    expect(request?.url.searchParams.get("start")).toBe("2026-11-30T00:00:00Z");
  });

  test("falls back to schedules for far-future flights", async () => {
    const network = withAirports(new FakeNetwork()).onJson(
      "GET",
      /\/schedules\/2027-03-09\/2027-03-11\?airline=UA&flight_number=123$/,
      workerFixture("aeroapi-schedules-ua123.json"),
    );
    const matches = await lookupWith(network, at("2026-12-01T00:00:00Z")).search(ua123(), "2027-03-10");
    expect(matches).toHaveLength(1);
    expect(matches[0]).toMatchObject({ schedule_only: true, times: { out: { scheduled: "2027-03-10T18:00:00Z" } } });
    expect(network.requests.some((request) => request.url.pathname.includes("/flights/"))).toBe(false);
  });

  test("caches airports in D1 across lookups", async () => {
    const db = new D1Shim();
    const network = withAirports(new FakeNetwork()).onJson("GET", /\/flights\/UA123\?/, { flights: aeroFlights() });
    const now = at("2026-11-30T12:00:00Z");
    for (let round = 0; round < 2; round += 1) {
      const api = createAeroApi("test-key", network.fetch);
      await createFlightLookup(api, createAirportDirectory(db.asD1(), api, now), now).search(ua123(), "2026-12-01");
    }
    expect(network.requests.filter((request) => request.url.pathname.includes("/airports/"))).toHaveLength(2);
  });
});
