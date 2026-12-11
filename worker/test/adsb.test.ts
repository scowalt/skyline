import { describe, expect, test } from "bun:test";
import { createAdsbSources, parseAircraft, UpstreamError } from "../src/adsb";
import { FakeNetwork, jsonResponse } from "./support/network";
import route from "./fixtures/adsbdb-callsign-ua2380.json";
import byReg from "./fixtures/adsblol-reg-n17438.json";

const now = Date.parse("2026-11-28T12:00:00Z") / 1000;

describe("adsbdb route lookup", () => {
  test("reads the airline and both airports for a flight number", async () => {
    const network = new FakeNetwork().onJson("GET", /adsbdb\.com\/v0\/callsign\/UA2380$/, route);
    const result = await createAdsbSources(network.fetch, now).route("UA2380");
    expect(result).toEqual({
      callsignIcao: "UAL2380",
      airlineIata: "UA",
      airlineIcao: "UAL",
      origin: {
        iata: "SFO",
        icao: "KSFO",
        name: "San Francisco International Airport",
        city: "San Francisco",
        latitude: 37.619,
        longitude: -122.375,
      },
      destination: {
        iata: "HNL",
        icao: "PHNL",
        name: "Daniel K Inouye International Airport",
        city: "Honolulu",
        latitude: 21.32062,
        longitude: -157.92423,
      },
    });
  });

  test("an unknown callsign is no route", async () => {
    const network = new FakeNetwork().onJson("GET", /callsign\/ZZ9999$/, { response: "unknown callsign" }, 404);
    expect(await createAdsbSources(network.fetch, now).route("ZZ9999")).toBeNull();
  });
});

describe("adsb.lol aircraft lookup", () => {
  test("reads the tail, type and position of an airborne aircraft", async () => {
    const network = new FakeNetwork().onJson("GET", /adsb\.lol\/v2\/reg\/N17438$/, byReg);
    const [aircraft] = await createAdsbSources(network.fetch, now).aircraftByRegistration("N17438");
    expect(aircraft?.registration).toBe("N17438");
    expect(aircraft?.aircraftType).toBe("B39M");
    expect(aircraft?.callsign).toBe("UAL2380");
    expect(aircraft?.position?.altitude_ft).toBe(32000);
    expect(aircraft?.position?.groundspeed_kts).toBe(412);
    expect(aircraft?.position?.heading).toBe(232);
    expect(aircraft?.position?.timestamp).toBe("2026-11-28T11:59:51Z");
  });

  test("parseAircraft rounds fractional altitude, groundspeed and heading to integers without -0", () => {
    const [fromFixture] = parseAircraft(byReg, now);
    expect(fromFixture?.position).toMatchObject({
      altitude_ft: 32000,
      groundspeed_kts: 412,
      heading: 232,
    });

    const [fractional] = parseAircraft(
      {
        ac: [
          {
            hex: "abc123",
            lat: 39.1,
            lon: -104.2,
            alt_baro: 35999.6,
            gs: -0.1,
            track: 44.52,
            seen_pos: 0,
          },
        ],
      },
      now,
    );
    expect(fractional?.position).toMatchObject({
      altitude_ft: 36000,
      groundspeed_kts: 0,
      heading: 45,
    });
    expect(Object.is(fractional?.position?.groundspeed_kts, 0)).toBe(true);

    const [negZeroAlt] = parseAircraft(
      {
        ac: [
          {
            hex: "def456",
            lat: 39.1,
            lon: -104.2,
            alt_baro: -0.1,
            gs: 423.6,
            track: -0.1,
            seen_pos: 0,
          },
        ],
      },
      now,
    );
    expect(negZeroAlt?.position).toMatchObject({
      altitude_ft: 0,
      groundspeed_kts: 424,
      heading: 0,
    });
    expect(Object.is(negZeroAlt?.position?.altitude_ft, 0)).toBe(true);
    expect(Object.is(negZeroAlt?.position?.heading, 0)).toBe(true);
  });

  test("no aircraft in the air is an empty list", async () => {
    const network = new FakeNetwork().onJson("GET", /callsign\/UAL1$/, { ac: [], total: 0 });
    expect(await createAdsbSources(network.fetch, now).aircraftByCallsign("UAL1")).toEqual([]);
  });

  test("rate limiting is a transient upstream error", async () => {
    const network = new FakeNetwork().on("GET", /callsign\/UAL1$/, () => jsonResponse({}, 429));
    const failure = createAdsbSources(network.fetch, now).aircraftByCallsign("UAL1");
    expect(failure).rejects.toBeInstanceOf(UpstreamError);
    expect(failure).rejects.toMatchObject({ transient: true, source: "adsb.lol" });
  });
});
