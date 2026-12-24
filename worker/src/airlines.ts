import { parseIdent } from "./ident";
import { airportByIata } from "./airports";
import { asArray, asObject, booleanField, numberField, stringField, type JsonObject } from "./json";
import { MINUTE, shiftDate, toIso, toSeconds, zonedInstant } from "./time";
import type { Endpoint, EventTimes, FlightStatus, IsoTimestamp, UnixSeconds } from "./types";

export const AIRLINES = {
  UA: { icao: "UAL", name: "United" },
  AA: { icao: "AAL", name: "American" },
  WN: { icao: "SWA", name: "Southwest" },
  DL: { icao: "DAL", name: "Delta" },
} as const;

type AirlineCode = keyof typeof AIRLINES;

const UNITED_GATE_PLACEHOLDERS = new Set(["HOLD", "TBD", "TBA"]);

function unitedGate(gate: string | null): string | null {
  return gate !== null && UNITED_GATE_PLACEHOLDERS.has(gate.toUpperCase()) ? null : gate;
}

export function supportedAirline(code: string): AirlineCode | null {
  if (Object.hasOwn(AIRLINES, code)) return code as AirlineCode;
  const byIcao = Object.entries(AIRLINES).find(([, airline]) => airline.icao === code);
  return byIcao === undefined ? null : (byIcao[0] as AirlineCode);
}

export interface AirlineQuery {
  airline: AirlineCode;
  number: string;
  date: string;
}

export interface FlightKey extends AirlineQuery {
  origin: string | null;
  destination: string | null;
}

export function flightKeyId(key: FlightKey): string {
  return `${key.airline}${key.number}:${key.date}:${key.origin ?? ""}:${key.destination ?? ""}`;
}

export function parseFlightKeyId(id: string): FlightKey | null {
  const match = /^([A-Z0-9]{2})(\d{1,4}):(\d{4}-\d{2}-\d{2}):([A-Z]{3})?:([A-Z]{3})?$/.exec(id);
  if (match === null) return null;
  const airline = supportedAirline(match[1] ?? "");
  if (airline === null) return null;
  return { airline, number: match[2] ?? "", date: match[3] ?? "", origin: match[4] ?? null, destination: match[5] ?? null };
}

export function matchesFlightKeyId(referenceId: string, flightId: string | null): boolean {
  if (flightId === null) return false;
  if (flightId === referenceId) return true;
  const ref = parseFlightKeyId(referenceId);
  const actual = parseFlightKeyId(flightId);
  if (ref === null || actual === null) return false;
  return (
    ref.airline === actual.airline &&
    ref.number === actual.number &&
    ref.date === actual.date &&
    (ref.origin === null || ref.origin === actual.origin) &&
    (ref.destination === null || ref.destination === actual.destination)
  );
}

export interface RouteQuery extends AirlineQuery {
  route: { origin: string; destination: string };
}

export function scheduleQuery(key: FlightKey): RouteQuery | null {
  if (!Object.hasOwn(SCHEDULE_PARSERS, key.airline) || key.origin === null || key.destination === null) return null;
  return { airline: key.airline, number: key.number, date: key.date, route: { origin: key.origin, destination: key.destination } };
}

export function queryKey(query: AirlineQuery | RouteQuery): string {
  const route = "route" in query ? `:${query.route.origin}:${query.route.destination}` : "";
  return `${query.airline}${query.number}:${query.date}${route}`;
}

function localToUtc(local: string | null, offsetHours: number | null): IsoTimestamp | null {
  const match = /^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2})$/.exec(local ?? "");
  if (match === null || offsetHours === null) return null;
  const parsed = Date.parse(`${match[1]}T${match[2]}:00Z`);
  return Number.isNaN(parsed) ? null : toIso(Math.floor(parsed / 1000) - offsetHours * 3600);
}

function utc(value: string | null): IsoTimestamp | null {
  if (value === null) return null;
  const hasZone = /(Z|[+-]\d{2}:?\d{2})$/.test(value);
  const parsed = Date.parse(hasZone ? value : `${value}Z`);
  return Number.isNaN(parsed) ? null : toIso(Math.floor(parsed / 1000));
}

function shifted(value: IsoTimestamp, minutes: number): IsoTimestamp {
  return toIso(toSeconds(value) + minutes * MINUTE);
}

function isoMinutes(duration: string | null, fallback: number): number {
  const match = /^PT(?:(\d+)H)?(?:(\d+)M)?$/.exec(duration ?? "");
  return match === null ? fallback : Number(match[1] ?? 0) * 60 + Number(match[2] ?? 0);
}

function event(scheduled: IsoTimestamp, estimated: IsoTimestamp | null, actual: IsoTimestamp | null): EventTimes {
  return { scheduled, estimated, actual };
}

interface EndpointDetails {
  name?: string | null;
  city?: string | null;
  terminal?: string | null;
  gate?: string | null;
  baggage_claim?: string | null;
}

/** "Terminal 1, Concourse B" → "1"; the gate already names the concourse. */
export function terminalName(terminal: string): string {
  return terminal.split(",")[0]!.replace(/^terminal\s+/i, "").trim().toUpperCase();
}

function endpoint(iata: string, details: EndpointDetails): Endpoint {
  const airport = airportByIata(iata);
  return {
    code: iata,
    icao: airport?.icao ?? null,
    name: airport?.name ?? details.name ?? null,
    city: airport?.city ?? details.city ?? null,
    timezone: airport?.timezone ?? null,
    latitude: airport?.latitude ?? null,
    longitude: airport?.longitude ?? null,
    terminal: details.terminal ? terminalName(details.terminal) : null,
    gate: details.gate ?? null,
    baggage_claim: details.baggage_claim ?? null,
  };
}

/**
 * When the airline estimates only the gate arrival, the landing moves with it: United publishes no
 * runway estimate, so a flight 24 minutes early would otherwise look 24 minutes behind.
 */
function expectedLanding(on: EventTimes, gateIn: EventTimes): UnixSeconds {
  const landing = on.actual ?? on.estimated;
  if (landing !== null) return toSeconds(landing);
  const gateShift = gateIn.estimated === null ? 0 : toSeconds(gateIn.estimated) - toSeconds(gateIn.scheduled);
  return toSeconds(on.scheduled) + gateShift;
}

function progress(off: IsoTimestamp | null, times: FlightStatus["times"], arrived: boolean, now: number): number | null {
  if (arrived) return 100;
  if (off === null) return 0;
  const start = toSeconds(off);
  const end = expectedLanding(times.on, times.in);
  if (end <= start) return null;
  return Math.max(0, Math.min(99, Math.round(((now - start) / (end - start)) * 100)));
}

interface Leg {
  query: AirlineQuery;
  origin: Endpoint;
  destination: Endpoint;
  times: FlightStatus["times"];
  boarding: IsoTimestamp | null;
  aircraftType: string | null;
  registration: string | null;
  statusText: string | null;
  cancelled: boolean;
  diverted: boolean;
  inbound: FlightKey | null;
}

function toStatus(leg: Leg, now: number, scheduleOnly = false): FlightStatus {
  const { query, times } = leg;
  const arrived = times.in.actual !== null || times.on.actual !== null;
  return {
    fa_flight_id: flightKeyId({ ...query, origin: leg.origin.code, destination: leg.destination.code }),
    ident: `${query.airline}${query.number}`,
    ident_icao: `${AIRLINES[query.airline].icao}${query.number}`,
    airline_iata: query.airline,
    flight_number: query.number,
    aircraft_type: leg.aircraftType,
    registration: leg.registration,
    status_text: leg.statusText,
    cancelled: leg.cancelled,
    diverted: leg.diverted,
    progress_percent: leg.cancelled ? null : progress(times.off.actual, times, arrived, now),
    inbound_fa_flight_id: leg.inbound === null ? null : flightKeyId(leg.inbound),
    schedule_only: scheduleOnly,
    origin: leg.origin,
    destination: leg.destination,
    times,
    boarding_time: leg.boarding,
    position: null,
  };
}

function unitedLeg(query: AirlineQuery, raw: JsonObject): Leg | null {
  const segment = asObject(asArray(raw["OperationalFlightSegments"])[0]);
  const from = asObject(segment?.["DepartureAirport"]);
  const to = asObject(segment?.["ArrivalAirport"]);
  const originCode = stringField(from, "IATACode");
  const destinationCode = stringField(to, "IATACode");
  const scheduledOut = utc(stringField(segment, "DepartureUTCDateTime"));
  const scheduledIn = utc(stringField(segment, "ArrivalUTCDateTime"));
  if (segment === null || originCode === null || destinationCode === null || scheduledOut === null || scheduledIn === null) {
    return null;
  }
  const statuses = asArray(segment["FlightStatuses"]).map(asObject);
  const describe = (type: string) =>
    stringField(statuses.find((status) => stringField(status, "StatusType") === type) ?? null, "Description");
  const descriptions = statuses.map((status) => `${stringField(status, "Code") ?? ""} ${stringField(status, "Description") ?? ""}`);
  const characteristics = asArray(segment["Characteristic"]).map(asObject);
  const characteristic = (code: string) =>
    stringField(characteristics.find((item) => stringField(item, "Code") === code) ?? null, "Value");
  const equipment = asObject(segment["Equipment"]);
  const inbound = asObject(segment["InboundFlightSegment"]);
  const inboundNumber = stringField(inbound, "FlightNumber");
  const inboundDate = stringField(inbound, "FlightOriginationDate");
  const inboundAirline = supportedAirline(stringField(inbound, "CarrierCode") ?? "");
  return {
    query,
    origin: endpoint(originCode, {
      city: stringField(asObject(from?.["Address"]), "City"),
      terminal: stringField(segment, "DepartureTerminal"),
      gate: unitedGate(stringField(segment, "DepartureGate")),
    }),
    destination: endpoint(destinationCode, {
      city: stringField(asObject(to?.["Address"]), "City"),
      terminal: stringField(segment, "ArrivalTermimal") ?? stringField(segment, "ArrivalTerminal"),
      gate: unitedGate(stringField(segment, "ArrivalGate")),
      baggage_claim: stringField(segment, "ArrivalBagClaimUnit"),
    }),
    times: {
      out: event(scheduledOut, utc(stringField(segment, "EstimatedDepartureUTCTime")), utc(stringField(segment, "OutUTCTime"))),
      off: event(shifted(scheduledOut, isoMinutes(stringField(segment, "PlannedTaxiOut"), 15)), null, utc(stringField(segment, "OffUTCTime"))),
      on: event(shifted(scheduledIn, -isoMinutes(stringField(segment, "PlannedTaxiIn"), 10)), null, utc(stringField(segment, "OnUTCTime"))),
      in: event(scheduledIn, utc(stringField(segment, "EstimatedArrivalUTCTime")), utc(stringField(segment, "InUTCTime"))),
    },
    boarding: utc(characteristic("GmtEstimatedBoardStartDateTime")),
    aircraftType: stringField(asObject(equipment?.["Model"]), "Description"),
    registration: stringField(equipment, "TailNumber"),
    statusText: describe("FlightStatus") ?? describe("LegStatus"),
    cancelled: descriptions.some((text) => /cancel/i.test(text)),
    diverted: descriptions.some((text) => /divert/i.test(text)),
    inbound:
      inboundAirline === null || inboundNumber === null || inboundDate === null
        ? null
        : {
            airline: inboundAirline,
            number: String(Number(inboundNumber)),
            date: inboundDate,
            origin: stringField(inbound, "DepartureAirport"),
            destination: stringField(inbound, "ArrivalAirport"),
          },
  };
}

function americanLeg(query: AirlineQuery, raw: JsonObject): Leg | null {
  const departure = asObject(raw["departureInfo"]);
  const arrival = asObject(raw["arrivalInfo"]);
  const originCode = stringField(departure, "airportCode");
  const destinationCode = stringField(arrival, "airportCode");
  const scheduledOut = utc(stringField(departure, "scheduledDepartureTime"));
  const scheduledIn = utc(stringField(arrival, "scheduledArrivalTime"));
  if (originCode === null || destinationCode === null || scheduledOut === null || scheduledIn === null) return null;
  const info = asObject(raw["flightStatusInfo"]);
  const previous = asObject(raw["previousFlightInfo"]);
  const priorNumber = stringField(previous, "priorLegFlightNumber");
  const priorDate = stringField(previous, "priorLegOriginDate");
  const equipment = asObject(raw["equipment"]);
  return {
    query,
    origin: endpoint(originCode, {
      city: stringField(departure, "cityName"),
      terminal: stringField(departure, "terminal"),
      gate: stringField(departure, "gate"),
    }),
    destination: endpoint(destinationCode, {
      city: stringField(arrival, "cityName"),
      terminal: stringField(arrival, "terminal"),
      gate: stringField(arrival, "gate"),
      baggage_claim: stringField(arrival, "baggageClaim"),
    }),
    times: {
      out: event(scheduledOut, utc(stringField(departure, "estimatedDepartureTime")), utc(stringField(departure, "actualOutTime"))),
      off: event(shifted(scheduledOut, 15), null, utc(stringField(departure, "actualOffTime"))),
      on: event(shifted(scheduledIn, -10), null, utc(stringField(arrival, "actualOnTime"))),
      in: event(scheduledIn, utc(stringField(arrival, "estimatedArrivalTime")), utc(stringField(arrival, "actualInTime"))),
    },
    boarding: utc(stringField(departure, "estimatedBoardingTime") ?? stringField(departure, "scheduledBoardingTime")),
    aircraftType: stringField(equipment, "displayName"),
    registration: null,
    statusText: stringField(raw, "flightStatus"),
    cancelled: booleanField(info, "canceled"),
    diverted: booleanField(info, "diverted"),
    inbound:
      priorNumber === null || priorDate === null || Number(priorNumber) === 0
        ? null
        : { airline: "AA", number: String(Number(priorNumber)), date: priorDate, origin: null, destination: originCode },
  };
}

function deltaLeg(query: AirlineQuery, raw: JsonObject): Leg | null {
  const departure = asObject(raw["departureAirport"]);
  const arrival = asObject(raw["arrivalAirport"]);
  const originCode = stringField(asObject(departure?.["station"]), "code");
  const destinationCode = stringField(asObject(arrival?.["station"]), "code");
  const scheduledOut = utc(stringField(departure, "scheduledGMTDateTime"));
  const scheduledIn = utc(stringField(arrival, "scheduledGMTDateTime"));
  if (originCode === null || destinationCode === null || scheduledOut === null || scheduledIn === null) return null;
  const details = (airport: JsonObject | null): EndpointDetails => ({
    name: stringField(asObject(airport?.["station"]), "name"),
    city: stringField(asObject(asObject(airport?.["station"])?.["city"]), "name"),
    terminal: stringField(asObject(airport?.["terminal"]), "code"),
    gate: stringField(asObject(airport?.["gate"]), "identifier"),
    baggage_claim: stringField(asObject(airport?.["baggageClaim"]), "identifier"),
  });
  const status = stringField(raw, "status");
  return {
    query,
    origin: endpoint(originCode, details(departure)),
    destination: endpoint(destinationCode, details(arrival)),
    times: {
      out: event(
        scheduledOut,
        utc(stringField(departure, "estimatedGMTDateTime")),
        utc(stringField(raw, "actualOutGMTTimestamp") ?? stringField(departure, "actualGMTDateTime")),
      ),
      off: event(shifted(scheduledOut, 15), utc(stringField(raw, "estimatedOffGMTTimestamp")), utc(stringField(raw, "actualOffGMTTimestamp"))),
      on: event(shifted(scheduledIn, -10), null, utc(stringField(raw, "actualOnGMTTimestamp"))),
      in: event(scheduledIn, utc(stringField(arrival, "estimatedGMTDateTime")), utc(stringField(arrival, "actualGMTDateTime"))),
    },
    boarding: null,
    aircraftType: stringField(asObject(raw["aircraft"]), "name"),
    registration: null,
    statusText: status,
    cancelled: /cancel/i.test(status ?? "") || stringField(raw, "flightCancellationReasonCode") !== null,
    diverted: /divert/i.test(status ?? ""),
    inbound: null,
  };
}

function unitedLegs(query: AirlineQuery, body: unknown): Leg[] {
  const data = asObject(asObject(asObject(body)?.["response"] ?? body)?.["data"]);
  return asArray(data?.["flightLegs"]).flatMap((raw) => {
    const leg = unitedLeg(query, asObject(raw) ?? {});
    return leg === null ? [] : [leg];
  });
}

function americanLegs(query: AirlineQuery, body: unknown): Leg[] {
  return asArray(asObject(body)?.["flights"]).flatMap((raw) => {
    const leg = americanLeg(query, asObject(raw) ?? {});
    return leg === null ? [] : [leg];
  });
}

function flightStatsLeg(query: AirlineQuery, raw: JsonObject): Leg | null {
  const departure = asObject(raw["departureAirport"]);
  const arrival = asObject(raw["arrivalAirport"]);
  const schedule = asObject(raw["schedule"]);
  const note = asObject(raw["flightNote"]);
  const status = asObject(raw["status"]);
  const originCode = stringField(departure, "iata") ?? stringField(departure, "fs");
  const destinationCode = stringField(arrival, "iata") ?? stringField(arrival, "fs");
  const scheduledOut = utc(stringField(schedule, "scheduledDepartureUTC"));
  const scheduledIn = utc(stringField(schedule, "scheduledArrivalUTC"));
  if (originCode === null || destinationCode === null || scheduledOut === null || scheduledIn === null) return null;

  const depActual = stringField(schedule, "estimatedActualDepartureTitle") === "Actual";
  const depRunway = booleanField(schedule, "estimatedActualDepartureRunway");
  const depEstAct = utc(stringField(schedule, "estimatedActualDepartureUTC"));
  const arrActual = stringField(schedule, "estimatedActualArrivalTitle") === "Actual";
  const arrRunway = booleanField(schedule, "estimatedActualArrivalRunway");
  const arrEstAct = utc(stringField(schedule, "estimatedActualArrivalUTC"));

  const flexTrack = asObject(asObject(raw["positional"])?.["flexTrack"]);
  const positions = asArray(flexTrack?.["positions"]).map(asObject);
  const oldestPosition = utc(stringField(positions.at(-1) ?? null, "date"));
  const newestPosition = utc(stringField(positions[0] ?? null, "date"));

  const actualOut = depActual && !depRunway ? depEstAct : null;
  const estimatedOut =
    !depActual && !depRunway ? depEstAct : depRunway && depEstAct !== null ? shifted(depEstAct, -15) : null;
  const scheduledOff = shifted(scheduledOut, 15);
  const actualOff =
    depActual && depRunway
      ? depEstAct
      : booleanField(note, "hasDepartedRunway")
        ? (oldestPosition ?? actualOut ?? (estimatedOut !== null ? shifted(estimatedOut, 15) : null) ?? scheduledOff)
        : null;
  const estimatedOff = !depActual && depRunway ? depEstAct : null;

  const actualIn = arrActual && !arrRunway ? arrEstAct : null;
  const estimatedIn =
    !arrActual && !arrRunway ? arrEstAct : arrRunway && arrEstAct !== null ? shifted(arrEstAct, 10) : null;
  const scheduledOn = shifted(scheduledIn, -10);
  const actualOn =
    arrActual && arrRunway
      ? arrEstAct
      : booleanField(note, "landed")
        ? (newestPosition ?? actualIn ?? (estimatedIn !== null ? shifted(estimatedIn, -10) : null) ?? scheduledOn)
        : null;
  const estimatedOn = !arrActual && arrRunway ? arrEstAct : null;

  const statusCode = stringField(status, "statusCode");
  const statusText = stringField(status, "statusDescription") ?? stringField(status, "status");
  return {
    query,
    origin: endpoint(originCode, {
      name: stringField(departure, "name"),
      city: stringField(departure, "city"),
      terminal: stringField(departure, "terminal"),
      gate: stringField(departure, "gate"),
    }),
    destination: endpoint(destinationCode, {
      name: stringField(arrival, "name"),
      city: stringField(arrival, "city"),
      terminal: stringField(arrival, "terminal"),
      gate: stringField(arrival, "gate"),
      baggage_claim: stringField(arrival, "baggage"),
    }),
    times: {
      out: event(scheduledOut, estimatedOut, actualOut),
      off: event(scheduledOff, estimatedOff, actualOff),
      on: event(scheduledOn, estimatedOn, actualOn),
      in: event(scheduledIn, estimatedIn, actualIn),
    },
    boarding: null,
    aircraftType: stringField(asObject(asObject(raw["additionalFlightInfo"])?.["equipment"]), "name"),
    registration: stringField(flexTrack, "tailNumber"),
    statusText,
    cancelled: booleanField(note, "canceled") || statusCode === "C" || /cancel/i.test(statusText ?? ""),
    diverted: booleanField(status, "diverted") || statusCode === "D" || /divert/i.test(statusText ?? ""),
    inbound: null,
  };
}

function deltaLegs(query: AirlineQuery, body: unknown): Leg[] {
  const root = asObject(body);
  const flightStatsLegs = root?.["flightstats_legs"];
  if (Array.isArray(flightStatsLegs)) {
    return flightStatsLegs.flatMap((raw) => {
      const leg = flightStatsLeg(query, asObject(raw) ?? {});
      return leg === null ? [] : [leg];
    });
  }
  const singleFlightStats = asObject(root?.["data"]);
  if (singleFlightStats !== null && numberField(singleFlightStats, "flightId") !== null) {
    const leg = flightStatsLeg(query, singleFlightStats);
    return leg === null ? [] : [leg];
  }
  const segment = asObject(root?.["datedOperatingSegment"]);
  return asArray(segment?.["datedOperatingLegs"]).flatMap((raw) => {
    const leg = deltaLeg(query, asObject(raw) ?? {});
    return leg === null ? [] : [leg];
  });
}

export interface FlightRadarLeg {
  airline: FlightKey["airline"];
  number: string;
  origin: string;
  destination: string;
  originTzOffset: number | null;
  scheduledDeparture: UnixSeconds;
  cancelled: boolean;
}

export function flightRadarLocalDate(scheduledDeparture: UnixSeconds, origin: string, originTzOffset: number | null): string {
  if (originTzOffset !== null) {
    return new Date((scheduledDeparture + originTzOffset) * 1000).toISOString().slice(0, 10);
  }
  const timeZone = airportByIata(origin)?.timezone ?? null;
  if (timeZone !== null) {
    return new Intl.DateTimeFormat("en-CA", {
      timeZone,
      year: "numeric",
      month: "2-digit",
      day: "2-digit",
    }).format(new Date(scheduledDeparture * 1000));
  }
  return new Date(scheduledDeparture * 1000).toISOString().slice(0, 10);
}

export function parseFlightRadarLeg(raw: unknown): FlightRadarLeg | null {
  const entry = asObject(raw);
  const identText = stringField(asObject(asObject(entry?.["identification"])?.["number"]), "default");
  if (identText === null) return null;
  const ident = parseIdent(identText);
  if (ident === null) return null;
  const airline = supportedAirline(ident.airline);
  if (airline === null) return null;

  const airport = asObject(entry?.["airport"]);
  const originObj = asObject(airport?.["origin"]);
  const destObj = asObject(airport?.["destination"]);
  const origin = stringField(asObject(originObj?.["code"]), "iata")?.toUpperCase() ?? null;
  const destination = stringField(asObject(destObj?.["code"]), "iata")?.toUpperCase() ?? null;
  const scheduledDeparture = numberField(asObject(asObject(entry?.["time"])?.["scheduled"]), "departure");
  if (origin === null || destination === null || scheduledDeparture === null) return null;

  const originTzOffset = numberField(asObject(originObj?.["timezone"]), "offset");
  const entryStatus = asObject(entry?.["status"]);
  const genericStatusText = stringField(asObject(asObject(entryStatus?.["generic"])?.["status"]), "text");
  const statusText = stringField(entryStatus, "text");
  const cancelled =
    genericStatusText?.toLowerCase() === "canceled" ||
    genericStatusText?.toLowerCase() === "cancelled" ||
    /cancel/i.test(statusText ?? "");

  return {
    airline,
    number: ident.number,
    origin,
    destination,
    originTzOffset,
    scheduledDeparture,
    cancelled,
  };
}

function southwestLegs(query: AirlineQuery, body: unknown): Leg[] {
  const response = asObject(asObject(asObject(body)?.["result"])?.["response"]);
  const legs: Leg[] = [];
  for (const raw of asArray(response?.["data"])) {
    const flight = parseFlightRadarLeg(raw);
    if (!flight || flight.airline !== query.airline || flight.number !== query.number) continue;
    if (flightRadarLocalDate(flight.scheduledDeparture, flight.origin, flight.originTzOffset) !== query.date) continue;
    const entry = asObject(raw);
    const time = asObject(entry?.["time"]);
    const arrival = numberField(asObject(time?.["scheduled"]), "arrival");
    if (!arrival) continue;
    const instant = (kind: string, field: string) => {
      const seconds = numberField(asObject(time?.[kind]), field);
      return seconds ? toIso(seconds) : null;
    };
    const aircraft = asObject(entry?.["aircraft"]);
    const statusText = stringField(asObject(entry?.["status"]), "text");
    const out = toIso(flight.scheduledDeparture);
    const gateIn = toIso(arrival);
    // Flightradar24 times the runway, not the gate, and drops its arrival estimate at touchdown.
    const runwayIn = instant("real", "arrival") ?? instant("estimated", "arrival");
    legs.push({
      query,
      origin: endpoint(flight.origin, {}),
      destination: endpoint(flight.destination, {}),
      times: {
        out: event(out, instant("estimated", "departure"), null),
        off: event(shifted(out, 15), null, instant("real", "departure")),
        on: event(shifted(gateIn, -10), instant("other", "eta"), instant("real", "arrival")),
        in: event(gateIn, runwayIn === null ? null : shifted(runwayIn, 10), null),
      },
      boarding: null,
      aircraftType: stringField(asObject(aircraft?.["model"]), "text"),
      registration: stringField(aircraft, "registration"),
      statusText,
      cancelled: flight.cancelled,
      diverted: /divert/i.test(statusText ?? ""),
      inbound: null,
    });
  }
  return legs;
}

const PARSERS: Record<AirlineCode, (query: AirlineQuery, body: unknown) => Leg[]> = {
  UA: unitedLegs,
  AA: americanLegs,
  DL: deltaLegs,
  WN: southwestLegs,
};

export function parseAirlineStatus(query: AirlineQuery, body: unknown, now: number): FlightStatus[] {
  return PARSERS[query.airline](query, body)
    .map((leg) => toStatus(leg, now))
    .sort((a, b) => a.times.out.scheduled.localeCompare(b.times.out.scheduled));
}

function unitedSchedule(query: RouteQuery, body: unknown): Leg | null {
  const raw = asObject(body);
  const flight = asObject(raw?.["flight"]);
  const scheduledOut = localToUtc(stringField(flight, "departDateTime"), numberField(flight, "orgTimezoneOffset"));
  const scheduledIn = localToUtc(stringField(flight, "destinationDateTime"), numberField(flight, "destTimezoneOffset"));
  if (scheduledOut === null || scheduledIn === null) return null;
  return {
    query,
    origin: endpoint(query.route.origin, { terminal: stringField(flight, "originTerminal") }),
    destination: endpoint(query.route.destination, { terminal: stringField(flight, "destinationTerminal") }),
    times: {
      out: event(scheduledOut, null, null),
      off: event(shifted(scheduledOut, 15), null, null),
      on: event(shifted(scheduledIn, -10), null, null),
      in: event(scheduledIn, null, null),
    },
    boarding: null,
    aircraftType: stringField(raw, "aircraft"),
    registration: null,
    statusText: "Scheduled",
    cancelled: false,
    diverted: false,
    inbound: null,
  };
}

const SOUTHWEST_AIRCRAFT: Record<string, string> = {
  "73W": "Boeing 737-700",
  "73H": "Boeing 737-800",
  "7M7": "Boeing 737 MAX 7",
  "7M8": "Boeing 737 MAX 8",
};

/** One nonstop leg from southwest.com's route schedule, in each airport's local time. */
function southwestSchedule(query: RouteQuery, body: unknown): Leg | null {
  const flight = asObject(asObject(body)?.["flight"]);
  const stop = asObject(flight?.["flightStatusStopDetail"]);
  const origin = endpoint(query.route.origin, {});
  const destination = endpoint(query.route.destination, {});
  const departure = stringField(flight, "departureScheduledTime");
  const arrival = stringField(flight, "arrivalScheduledTime");
  if (stringField(stop, "departureDate") !== query.date || departure === null || arrival === null) return null;
  const scheduledOut = zonedInstant(query.date, departure, origin.timezone);
  const sameDayIn = zonedInstant(query.date, arrival, destination.timezone);
  if (scheduledOut === null || sameDayIn === null) return null;
  // Nonstops are under a day, and Southwest's `overnight` flag is false on red-eyes.
  const scheduledIn = sameDayIn > scheduledOut ? sameDayIn : zonedInstant(shiftDate(query.date, 1), arrival, destination.timezone);
  if (scheduledIn === null) return null;
  const equipment = stringField(stop, "aircraftEquipmentType");
  return {
    query,
    origin,
    destination,
    times: {
      out: event(scheduledOut, null, null),
      off: event(shifted(scheduledOut, 15), null, null),
      on: event(shifted(scheduledIn, -10), null, null),
      in: event(scheduledIn, null, null),
    },
    boarding: null,
    aircraftType: equipment === null ? null : (SOUTHWEST_AIRCRAFT[equipment] ?? null),
    registration: null,
    statusText: "Scheduled",
    cancelled: false,
    diverted: false,
    inbound: null,
  };
}

const SCHEDULE_PARSERS: Partial<Record<AirlineCode, (query: RouteQuery, body: unknown) => Leg | null>> = {
  UA: unitedSchedule,
  WN: southwestSchedule,
};

/** The published schedule for one route, for a flight too far out for the airline's status feed. */
export function parseSchedule(query: RouteQuery, body: unknown, now: number): FlightStatus | null {
  const leg = SCHEDULE_PARSERS[query.airline]?.(query, body) ?? null;
  return leg === null ? null : toStatus(leg, now, true);
}

/**
 * The routes a flight number flies on the days its status feed lists, to look up a later date's schedule.
 * Only Southwest's feed (Flightradar24's list) covers other days.
 */
export function listedRoutes(query: AirlineQuery, body: unknown): RouteQuery[] {
  if (query.airline !== "WN") return [];
  const response = asObject(asObject(asObject(body)?.["result"])?.["response"]);
  const routes = new Map<string, RouteQuery>();
  for (const raw of asArray(response?.["data"])) {
    const flight = parseFlightRadarLeg(raw);
    if (flight === null || flight.airline !== query.airline || flight.number !== query.number) continue;
    const route = { origin: flight.origin, destination: flight.destination };
    routes.set(`${route.origin}:${route.destination}`, { ...query, route });
  }
  return [...routes.values()];
}
