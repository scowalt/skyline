import { describe, expect, test } from "bun:test";
import { deltaFlightStats, isAllowedFetchUrl } from "../relay/relay";

import { flightStatsLegRefs, trimFlightStatsLeg } from "../relay/flightstats";

describe("FlightStats relay helpers", () => {
  test("extracts every leg matching the requested date, including single-digit months and days", () => {
    const body = JSON.stringify({
      data: [
        {
          date1: "04-Jan",
          flights: [
            { url: "/flight-tracker/DL/5736?year=2026&month=1&date=4&flightId=100" },
          ],
        },
        {
          date1: "05-Jan",
          flights: [
            { url: "/flight-tracker/DL/5736?year=2026&month=1&date=5&flightId=201" },
            { url: "/flight-tracker/DL/5736?year=2026&month=01&date=05&flightId=202" },
          ],
        },
      ],
    });
    expect(flightStatsLegRefs(body, "2026-01-05")).toEqual([
      { year: "2026", month: "1", day: "5", flightId: "201" },
      { year: "2026", month: "01", day: "05", flightId: "202" },
    ]);
    expect(flightStatsLegRefs(body, "2026-01-10")).toEqual([]);
  });

  test("trims FlightStats radar positions down to newest and oldest while preserving tailNumber", () => {
    const leg = {
      flightId: 1,
      positional: {
        flexTrack: {
          tailNumber: "N539DN",
          positions: [
            { date: "2026-12-15T18:17:50Z", altitudeFt: 35000 },
            { date: "2026-12-15T17:00:00Z", altitudeFt: 35000 },
            { date: "2026-12-15T16:00:00Z", altitudeFt: 33000 },
            { date: "2026-12-15T15:07:09Z", altitudeFt: 11 },
          ],
        },
      },
    };
    expect(trimFlightStatsLeg(leg)).toEqual({
      flightId: 1,
      positional: {
        flexTrack: {
          tailNumber: "N539DN",
          positions: [
            { date: "2026-12-15T18:17:50Z", altitudeFt: 35000 },
            { date: "2026-12-15T15:07:09Z", altitudeFt: 11 },
          ],
        },
      },
    });
  });

  test("returns null rather than caching a partial multi-leg response or null data payload", async () => {
    const request = { key: "DL400:2026-12-15", airline: "DL", flight_number: "400", date: "2026-12-15", origin: null, destination: null };
    const otherDays = JSON.stringify({
      data: [
        {
          flights: [
            { url: "/flight-tracker/DL/400?year=2026&month=12&date=15&flightId=1" },
            { url: "/flight-tracker/DL/400?year=2026&month=12&date=15&flightId=2" },
          ],
        },
      ],
    });
    const partial = await deltaFlightStats(request, async (url) => {
      if (url.includes("other-days")) return { status: 200, body: otherDays };
      if (url.endsWith("/1")) return { status: 200, body: JSON.stringify({ data: { flightId: 1 } }) };
      return { status: 502, body: "" };
    });
    expect(partial).toBeNull();

    const nullData = await deltaFlightStats(request, async (url) => {
      if (url.includes("other-days")) return { status: 200, body: otherDays };
      return { status: 200, body: JSON.stringify({ data: null }) };
    });
    expect(nullData).toBeNull();
  });
});

describe("relay URL fetch allowlist", () => {
  test("allows adsb.lol and Flightradar24 flight list URLs and rejects all others", () => {
    expect(isAllowedFetchUrl("https://api.adsb.lol/v2/reg/N17438")).toBe(true);
    expect(isAllowedFetchUrl("https://api.flightradar24.com/common/v1/flight/list.json?query=N203JQ&fetchBy=reg&limit=50")).toBe(true);

    expect(isAllowedFetchUrl("https://api.flightradar24.com/common/v1/flight/list.json")).toBe(false);
    expect(isAllowedFetchUrl("https://api.flightradar24.com/common/v1/airport.json?code=BOS")).toBe(false);
    expect(isAllowedFetchUrl("https://api.adsb.lol.evil.com/v2/reg/N17438")).toBe(false);
    expect(isAllowedFetchUrl("https://example.com/")).toBe(false);
  });
});
