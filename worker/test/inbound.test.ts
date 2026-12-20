import { describe, expect, test } from "bun:test";
import { parseAirlineStatus } from "../src/airlines";
import { createTailInboundSource, FR24_LIST_BASE, parseFlightRadar24Inbound } from "../src/inbound";
import { HOUR } from "../src/time";
import type { FlightStatus } from "../src/types";
import { at, workerFixture } from "./support/fixtures";
import { FakeNetwork } from "./support/network";

function dl5736Status(): FlightStatus {
  const [status] = parseAirlineStatus(
    { airline: "DL", number: "5736", date: "2026-12-15" },
    workerFixture("delta-flightstats-dl5736.json"),
    at("2026-12-15T18:20:00Z"),
  );
  if (status === undefined) throw new Error("expected DL5736 fixture to parse");
  return status;
}

interface Fr24LegSpec {
  flight: string;
  origin: string;
  destination: string;
  scheduledDeparture: number;
  scheduledArrival?: number;
  originTzOffset?: number | null;
  statusText?: string;
  genericStatusText?: string;
}

function fr24Body(legs: Fr24LegSpec[]): unknown {
  return {
    result: {
      response: {
        data: legs.map((leg) => ({
          identification: { number: { default: leg.flight } },
          status: {
            text: leg.statusText ?? "Landed",
            generic: { status: { text: leg.genericStatusText ?? "landed" } },
          },
          airport: {
            origin: {
              code: { iata: leg.origin },
              timezone: leg.originTzOffset === null ? {} : { offset: leg.originTzOffset ?? -18000 },
            },
            destination: { code: { iata: leg.destination } },
          },
          time: {
            scheduled: {
              departure: leg.scheduledDeparture,
              arrival: leg.scheduledArrival ?? leg.scheduledDeparture + 2 * HOUR,
            },
          },
        })),
      },
    },
  };
}

describe("parseFlightRadar24Inbound", () => {
  test("resolves DL5613 BNA->BOS from the live N203JQ fixture despite tail-swap schedArr > schedDep and duplicate DL5613 legs", () => {
    const status = dl5736Status();
    expect(parseFlightRadar24Inbound(workerFixture("fr24-reg-n203jq.json"), status)).toBe(
      "DL5613:2026-12-15:BNA:BOS",
    );
  });

  test("computes local departure date across midnight using FR24 origin timezone offset, airport timezone fallback, and UTC fallback", () => {
    const target = dl5736Status();
    const overnightDep = at("2026-12-15T01:25:00Z");

    const fromOffset = fr24Body([
      { flight: "DL5718", origin: "EWR", destination: "BOS", scheduledDeparture: overnightDep, originTzOffset: -18000 },
    ]);
    expect(parseFlightRadar24Inbound(fromOffset, target)).toBe("DL5718:2026-12-14:EWR:BOS");

    const fromAirportTz = fr24Body([
      { flight: "DL5718", origin: "EWR", destination: "BOS", scheduledDeparture: overnightDep, originTzOffset: null },
    ]);
    expect(parseFlightRadar24Inbound(fromAirportTz, target)).toBe("DL5718:2026-12-14:EWR:BOS");

    const fromUtcFallback = fr24Body([
      { flight: "DL5718", origin: "ZZZ", destination: "BOS", scheduledDeparture: overnightDep, originTzOffset: null },
    ]);
    expect(parseFlightRadar24Inbound(fromUtcFallback, target)).toBe("DL5718:2026-12-15:ZZZ:BOS");
  });

  test("prefers an active leg over a later cancelled leg, and falls back to cancelled only when all matching legs are cancelled", () => {
    const target = dl5736Status();
    const withActiveAndCancelled = fr24Body([
      {
        flight: "DL5613",
        origin: "BNA",
        destination: "BOS",
        scheduledDeparture: at("2026-12-15T17:30:00Z"),
        statusText: "Canceled",
        genericStatusText: "canceled",
      },
      {
        flight: "DL5696",
        origin: "LGA",
        destination: "BOS",
        scheduledDeparture: at("2026-12-15T15:00:00Z"),
        statusText: "Landed 16:20",
        genericStatusText: "landed",
      },
    ]);
    expect(parseFlightRadar24Inbound(withActiveAndCancelled, target)).toBe("DL5696:2026-12-15:LGA:BOS");

    const allCancelled = fr24Body([
      {
        flight: "DL5613",
        origin: "BNA",
        destination: "BOS",
        scheduledDeparture: at("2026-12-15T17:30:00Z"),
        statusText: "Canceled",
        genericStatusText: "estimated",
      },
      {
        flight: "DL5696",
        origin: "LGA",
        destination: "BOS",
        scheduledDeparture: at("2026-12-15T15:00:00Z"),
        statusText: "Estimated",
        genericStatusText: "canceled",
      },
    ]);
    expect(parseFlightRadar24Inbound(allCancelled, target)).toBe("DL5613:2026-12-15:BNA:BOS");
  });

  test("enforces the 24-hour lookback cutoff and rejects legs departing at or after target departure", () => {
    const target = dl5736Status();
    const targetDep = at("2026-12-15T20:00:00Z");

    const tooOld = fr24Body([
      { flight: "DL5613", origin: "BNA", destination: "BOS", scheduledDeparture: targetDep - 24 * HOUR - 1 },
    ]);
    expect(parseFlightRadar24Inbound(tooOld, target)).toBeNull();

    const exactBoundary = fr24Body([
      { flight: "DL5613", origin: "BNA", destination: "BOS", scheduledDeparture: targetDep - 24 * HOUR },
    ]);
    expect(parseFlightRadar24Inbound(exactBoundary, target)).toBe("DL5613:2026-12-14:BNA:BOS");

    const sameTimeOrLater = fr24Body([
      { flight: "DL5613", origin: "BNA", destination: "BOS", scheduledDeparture: targetDep },
      { flight: "DL5614", origin: "BNA", destination: "BOS", scheduledDeparture: targetDep + HOUR },
    ]);
    expect(parseFlightRadar24Inbound(sameTimeOrLater, target)).toBeNull();
  });

  test("skips unsupported airlines and ignores malformed entries", () => {
    const target = dl5736Status();
    const body = fr24Body([
      { flight: "YX5613", origin: "BNA", destination: "BOS", scheduledDeparture: at("2026-12-15T18:00:00Z") },
      { flight: "B6400", origin: "BNA", destination: "BOS", scheduledDeparture: at("2026-12-15T17:30:00Z") },
      { flight: "DL5696", origin: "LGA", destination: "BOS", scheduledDeparture: at("2026-12-15T15:00:00Z") },
    ]);
    expect(parseFlightRadar24Inbound(body, target)).toBe("DL5696:2026-12-15:LGA:BOS");
    expect(parseFlightRadar24Inbound({ result: { response: { data: [null, {}, "bad"] } } }, target)).toBeNull();
  });
});

describe("createTailInboundSource", () => {
  test("returns none without fetching when registration is null", async () => {
    const network = new FakeNetwork();
    const source = createTailInboundSource(network.fetch);
    const status = { ...dl5736Status(), registration: null };
    expect(await source.inboundFor(status)).toEqual({ kind: "none" });
    expect(network.requests).toEqual([]);
  });

  test("fetches FR24 tail list and returns found or none", async () => {
    const network = new FakeNetwork().onJson(
      "GET",
      new RegExp(`^${FR24_LIST_BASE.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")}\\?query=N203JQ&fetchBy=reg&limit=50$`),
      workerFixture("fr24-reg-n203jq.json"),
    );
    const source = createTailInboundSource(network.fetch);
    expect(await source.inboundFor(dl5736Status())).toEqual({ kind: "found", inboundId: "DL5613:2026-12-15:BNA:BOS" });

    network.onJson("GET", /flightradar24/, { result: { response: { data: [] } } });
    expect(await source.inboundFor(dl5736Status())).toEqual({ kind: "none" });
  });

  test("returns error on non-200 response, malformed JSON, or network failure", async () => {
    const status = dl5736Status();

    const rateLimited = new FakeNetwork().onJson("GET", /flightradar24/, { error: "rate limited" }, 429);
    expect(await createTailInboundSource(rateLimited.fetch).inboundFor(status)).toEqual({ kind: "error" });

    const invalidJson = new FakeNetwork().on("GET", /flightradar24/, () => new Response("not-json", { status: 200 }));
    expect(await createTailInboundSource(invalidJson.fetch).inboundFor(status)).toEqual({ kind: "error" });

    const throwing = createTailInboundSource(async () => {
      throw new Error("relay timed out");
    });
    expect(await throwing.inboundFor(status)).toEqual({ kind: "error" });
  });
});
