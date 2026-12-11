import { describe, expect, test } from "bun:test";
import { createAdsbSources } from "../src/adsb";
import { parseAirlineStatus, parseFlightKeyId, queryKey } from "../src/airlines";
import { parseIdent, type FlightIdent } from "../src/ident";
import { createFlightLookup, UnsupportedAirlineError } from "../src/lookup";
import type { AirlineFeed } from "../src/relay";
import { at, workerFixture } from "./support/fixtures";
import { FakeNetwork } from "./support/network";
import { unitedBody } from "./support/airline";

const NOW = at("2026-11-28T20:00:00Z");

function ident(text: string): FlightIdent {
  const parsed = parseIdent(text);
  if (parsed === null) throw new Error(`${text} should parse`);
  return parsed;
}

function feedOf(bodies: Record<string, unknown>): AirlineFeed & { asked: string[] } {
  const asked: string[] = [];
  return {
    asked,
    async status(query) {
      const key = queryKey(query);
      asked.push(key);
      return bodies[key] ?? null;
    },
  };
}

describe("United flight status", () => {
  const legs = parseAirlineStatus({ airline: "UA", number: "2380", date: "2026-11-28" }, workerFixture("united-status-ua2380.json"), NOW);

  test("each leg becomes its own flight keyed by route", () => {
    expect(legs.map((leg) => leg.fa_flight_id)).toEqual(["UA2380:2026-11-28:MSP:SFO", "UA2380:2026-11-28:SFO:HNL"]);
  });

  test("an airborne leg carries actual out and off, the arrival estimate, and its inbound flight", () => {
    const leg = legs[1];
    expect(leg?.times.out.actual).toBe("2026-11-28T18:55:00Z");
    expect(leg?.times.off.actual).toBe("2026-11-28T19:13:00Z");
    expect(leg?.times.in.estimated).toBe("2026-11-29T00:43:00Z");
    expect(leg?.registration).toBe("N17438");
    expect(leg?.destination).toMatchObject({ code: "HNL", gate: "G1", baggage_claim: "Carousel 31", timezone: "Pacific/Honolulu" });
    expect(leg?.inbound_fa_flight_id).toBe("UA2661:2026-11-28:PHL:SFO");
    expect(leg?.progress_percent).toBe(14);
  });

  test("United's HOLD placeholder is not a gate", () => {
    const held = JSON.parse(JSON.stringify(workerFixture("united-status-ua2380.json")).replace('"ArrivalGate":"G1"', '"ArrivalGate":"HOLD"'));
    const [, leg] = parseAirlineStatus({ airline: "UA", number: "2380", date: "2026-11-28" }, held, NOW);
    expect(leg?.destination.gate).toBeNull();
  });

  test("boarding starts when United's estimated board start says", () => {
    expect(legs.map((leg) => leg.boarding_time)).toEqual(["2026-11-28T12:25:00Z", "2026-11-28T18:15:00Z"]);
  });

  test("an arrived leg is complete", () => {
    expect(legs[0]?.progress_percent).toBe(100);
    expect(legs[0]?.status_text).toBe("Arrived Gate 8 Minutes Early");
  });
});

describe("American flight status", () => {
  const [leg] = parseAirlineStatus({ airline: "AA", number: "1", date: "2026-11-28" }, workerFixture("american-flightinfo-aa1.json"), NOW);

  test("local times with offsets become UTC", () => {
    expect(leg?.times.out).toEqual({ scheduled: "2026-11-28T14:00:00Z", estimated: "2026-11-28T13:59:00Z", actual: "2026-11-28T13:59:00Z" });
    expect(leg?.times.in.actual).toBe("2026-11-28T19:47:00Z");
  });

  test("the prior leg is the inbound flight, arriving at this origin", () => {
    expect(leg?.inbound_fa_flight_id).toBe("AA95:2026-11-24::JFK");
    expect(parseFlightKeyId("AA95:2026-11-24::JFK")).toEqual({ airline: "AA", number: "95", date: "2026-11-24", origin: null, destination: "JFK" });
  });

  test("the ship number is not reported as a registration", () => {
    expect(leg?.registration).toBeNull();
  });

  test("American publishes boarding on the day of the flight, not before", () => {
    expect(leg?.boarding_time).toBeNull();
    const [dayOf] = parseAirlineStatus(
      { airline: "AA", number: "100", date: "2026-12-03" },
      workerFixture("american-flightinfo-aa100.json"),
      at("2026-12-03T20:00:00Z"),
    );
    expect(dayOf?.times.out.scheduled).toBe("2026-12-03T23:25:00Z");
    expect(dayOf?.boarding_time).toBe("2026-12-03T22:35:00Z");
  });
});

describe("Delta flight status", () => {
  const [leg] = parseAirlineStatus({ airline: "DL", number: "400", date: "2026-11-28" }, workerFixture("delta-status-dl400.json"), NOW);

  test("a landed leg carries actual out, off and on, and the arrival estimate", () => {
    expect(leg?.fa_flight_id).toBe("DL400:2026-11-28:SFO:BOS");
    expect(leg?.times.out).toEqual({ scheduled: "2026-11-28T15:00:00Z", estimated: "2026-11-28T14:55:00Z", actual: "2026-11-28T14:55:00Z" });
    expect(leg?.times.off.actual).toBe("2026-11-28T15:07:00Z");
    expect(leg?.times.on.actual).toBe("2026-11-28T20:01:00Z");
    expect(leg?.times.in).toEqual({ scheduled: "2026-11-28T20:30:00Z", estimated: "2026-11-28T20:03:00Z", actual: null });
    expect(leg?.progress_percent).toBe(100);
  });

  test("gates, terminals and the baggage claim come through", () => {
    expect(leg?.origin).toMatchObject({ code: "SFO", terminal: "1", gate: "C4" });
    expect(leg?.destination).toMatchObject({ code: "BOS", terminal: "A", gate: "A21", baggage_claim: "3", timezone: "America/New_York" });
    expect(leg?.ident_icao).toBe("DAL400");
  });

  test("Delta publishes no boarding time", () => {
    expect(leg?.boarding_time).toBeNull();
  });
});

describe("flight lookup", () => {
  const united = { "UA2380:2026-11-28": workerFixture("united-status-ua2380.json") };

  test("search returns every leg of the flight number on that date", async () => {
    const feed = feedOf(united);
    const lookup = createFlightLookup(feed, createAdsbSources(new FakeNetwork().fetch, NOW), NOW);
    const results = await lookup.search(ident("UAL2380"), "2026-11-28");
    expect(results.map((leg) => leg.origin.code)).toEqual(["MSP", "SFO"]);
    expect(feed.asked).toEqual(["UA2380:2026-11-28"]);
  });

  test("an airline Skyline can't read is refused", async () => {
    const lookup = createFlightLookup(feedOf({}), createAdsbSources(new FakeNetwork().fetch, NOW), NOW);
    expect(lookup.search(ident("WN400"), "2026-11-28")).rejects.toBeInstanceOf(UnsupportedAirlineError);
  });

  test("refresh picks the leg by route and adds the live position while airborne", async () => {
    const network = new FakeNetwork().onJson("GET", /api\.adsb\.lol\/v2\/reg\/N17438$/, workerFixture("adsblol-reg-n17438.json"));
    const lookup = createFlightLookup(feedOf(united), createAdsbSources(network.fetch, NOW), NOW);
    const leg = await lookup.refresh("UA2380:2026-11-28:SFO:HNL");
    expect(leg?.destination.code).toBe("HNL");
    expect(leg?.position).toMatchObject({ latitude: 35.893616, longitude: -125.466156, altitude_ft: 32000 });
  });

  test("refresh of a landed leg fetches no position", async () => {
    const network = new FakeNetwork();
    const lookup = createFlightLookup(feedOf(united), createAdsbSources(network.fetch, NOW), NOW);
    const leg = await lookup.refresh("UA2380:2026-11-28:MSP:SFO");
    expect(leg?.position).toBeNull();
    expect(network.requests).toEqual([]);
  });

  test("refresh of an unknown key or a vanished leg is null", async () => {
    const lookup = createFlightLookup(feedOf(united), createAdsbSources(new FakeNetwork().fetch, NOW), NOW);
    expect(await lookup.refresh("not-a-key")).toBeNull();
    expect(await lookup.refresh("UA2380:2026-11-28:SFO:LAX")).toBeNull();
  });

  test("a United flight too far out for status comes from the schedule for its route", async () => {
    const feed = feedOf({ "UA785:2026-12-02:ORD:EWR": workerFixture("united-schedule-ua785.json") });
    const lookup = createFlightLookup(feed, createAdsbSources(new FakeNetwork().fetch, NOW), NOW);
    const leg = await lookup.refresh("UA785:2026-12-02:ORD:EWR");
    expect(feed.asked).toEqual(["UA785:2026-12-02", "UA785:2026-12-02:ORD:EWR"]);
    expect(leg).toMatchObject({
      fa_flight_id: "UA785:2026-12-02:ORD:EWR",
      schedule_only: true,
      aircraft_type: "Airbus A321",
      origin: { code: "ORD", terminal: "1", timezone: "America/Chicago" },
      destination: { code: "EWR", terminal: "A" },
    });
    expect(leg?.times.out.scheduled).toBe("2026-12-02T16:57:00Z");
    expect(leg?.times.in.scheduled).toBe("2026-12-02T19:15:00Z");
  });

  test("once the status has the flight the schedule is not asked", async () => {
    const feed = feedOf(united);
    const lookup = createFlightLookup(feed, createAdsbSources(new FakeNetwork().fetch, NOW), NOW);
    await lookup.refresh("UA2380:2026-11-28:MSP:SFO");
    expect(feed.asked).toEqual(["UA2380:2026-11-28"]);
  });

  test("other airlines have no schedule fallback", async () => {
    const feed = feedOf({});
    const lookup = createFlightLookup(feed, createAdsbSources(new FakeNetwork().fetch, NOW), NOW);
    expect(await lookup.refresh("AA1:2026-12-20:JFK:LAX")).toBeNull();
    expect(feed.asked).toEqual(["AA1:2026-12-20"]);
  });
});

describe("progress of an airborne flight", () => {
  // UA1733 ORD-EWR on 2026-12-04 at 23:06Z, 24 minutes early: United put it at 66%, adsb.lol 60 miles from Newark.
  const NOW_UA1733 = at("2026-12-04T23:06:00Z");
  const ua1733 = unitedBody([
    {
      number: "1733",
      date: "2026-12-04",
      origin: "ORD",
      destination: "EWR",
      out: "2026-12-04T21:29:00Z",
      in: "2026-12-04T23:53:00Z",
      estimatedIn: "2026-12-04T23:29:00Z",
      actualOut: "2026-12-04T21:35:00Z",
      actualOff: "2026-12-04T21:53:00Z",
      tail: "N34535",
    },
  ]);
  const feed = feedOf({ "UA1733:2026-12-04": ua1733 });

  test("follows the reported position along the route", async () => {
    const network = new FakeNetwork().onJson("GET", /api\.adsb\.lol\/v2\/reg\/N34535$/, workerFixture("adsblol-reg-n34535.json"));
    const leg = await createFlightLookup(feed, createAdsbSources(network.fetch, NOW_UA1733), NOW_UA1733).refresh("UA1733:2026-12-04:ORD:EWR");
    expect(leg?.position).toMatchObject({
      latitude: 40.906128,
      longitude: -75.197937,
      altitude_ft: 10000,
      groundspeed_kts: 310,
      heading: 111,
    });
    expect(leg?.progress_percent).toBe(92);
  });

  test("without a position, an early gate arrival moves the landing earlier", async () => {
    const network = new FakeNetwork().onJson("GET", /api\.adsb\.lol\/v2\/reg\/N34535$/, { ac: [] });
    const leg = await createFlightLookup(feed, createAdsbSources(network.fetch, NOW_UA1733), NOW_UA1733).refresh("UA1733:2026-12-04:ORD:EWR");
    expect(leg?.position).toBeNull();
    expect(leg?.progress_percent).toBe(90);
  });
});
