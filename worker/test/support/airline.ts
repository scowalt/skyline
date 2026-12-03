export interface LegSpec {
  number?: string;
  date?: string;
  origin?: string;
  destination?: string;
  out?: string;
  in?: string;
  estimatedOut?: string | null;
  estimatedIn?: string | null;
  actualOut?: string | null;
  actualOff?: string | null;
  actualOn?: string | null;
  actualIn?: string | null;
  gateOrigin?: string | null;
  gateDestination?: string | null;
  terminalOrigin?: string | null;
  terminalDestination?: string | null;
  baggage?: string | null;
  tail?: string | null;
  boarding?: string | null;
  statuses?: [string, string, string][];
  inbound?: { number: string; date: string; origin: string; destination: string } | null;
}

const naive = (iso: string | null | undefined) => (iso == null ? undefined : iso.replace(/Z$/, ""));

export function ua123(spec: LegSpec = {}): LegSpec {
  return {
    number: "123",
    date: "2026-12-01",
    origin: "SFO",
    destination: "EWR",
    out: "2026-12-01T18:00:00Z",
    in: "2026-12-01T21:00:00Z",
    gateOrigin: "F12",
    gateDestination: "C71",
    terminalOrigin: "3",
    terminalDestination: "C",
    baggage: "4",
    tail: "N37522",
    inbound: { number: "456", date: "2026-12-01", origin: "DEN", destination: "SFO" },
    ...spec,
  };
}

export function ua456(spec: LegSpec = {}): LegSpec {
  return {
    number: "456",
    date: "2026-12-01",
    origin: "DEN",
    destination: "SFO",
    out: "2026-12-01T14:30:00Z",
    in: "2026-12-01T17:00:00Z",
    gateOrigin: "B20",
    gateDestination: "F12",
    terminalDestination: "3",
    tail: "N37522",
    inbound: null,
    ...spec,
  };
}

export function unitedSegment(spec: LegSpec): Record<string, unknown> {
  const segment: Record<string, unknown> = {
    FlightNumber: spec.number,
    DepartureAirport: { IATACode: spec.origin },
    ArrivalAirport: { IATACode: spec.destination },
    DepartureUTCDateTime: naive(spec.out),
    ArrivalUTCDateTime: naive(spec.in),
    EstimatedDepartureUTCTime: naive(spec.estimatedOut),
    EstimatedArrivalUTCTime: naive(spec.estimatedIn),
    OutUTCTime: naive(spec.actualOut),
    OffUTCTime: naive(spec.actualOff),
    OnUTCTime: naive(spec.actualOn),
    InUTCTime: naive(spec.actualIn),
    PlannedTaxiOut: "PT15M",
    PlannedTaxiIn: "PT15M",
    DepartureGate: spec.gateOrigin ?? undefined,
    ArrivalGate: spec.gateDestination ?? undefined,
    DepartureTerminal: spec.terminalOrigin ?? undefined,
    ArrivalTermimal: spec.terminalDestination ?? undefined,
    ArrivalBagClaimUnit: spec.baggage ?? undefined,
    Equipment: { TailNumber: spec.tail ?? undefined, Model: { Description: "Boeing 737 MAX 9" } },
    FlightStatuses: (spec.statuses ?? [["LegStatus", "SCH", "Scheduled"]]).map(([StatusType, Code, Description]) => ({
      StatusType,
      Code,
      Description,
    })),
  };
  if (spec.boarding != null) {
    segment["Characteristic"] = [{ Code: "GmtEstimatedBoardStartDateTime", Value: naive(spec.boarding) }];
  }
  if (spec.inbound != null) {
    segment["InboundFlightSegment"] = {
      CarrierCode: "UA",
      FlightNumber: spec.inbound.number,
      FlightOriginationDate: spec.inbound.date,
      DepartureAirport: spec.inbound.origin,
      ArrivalAirport: spec.inbound.destination,
    };
  }
  return segment;
}

export function unitedBody(legs: LegSpec[]): unknown {
  return { data: { flightLegs: legs.map((leg) => ({ OperationalFlightSegments: [unitedSegment(leg)] })) } };
}
