export type IsoTimestamp = string;
export type UnixSeconds = number;

export interface EventTimes {
  scheduled: IsoTimestamp;
  estimated: IsoTimestamp | null;
  actual: IsoTimestamp | null;
}

export interface FlightTimes {
  out: EventTimes;
  off: EventTimes;
  on: EventTimes;
  in: EventTimes;
}

export interface Endpoint {
  code: string;
  icao: string | null;
  name: string | null;
  city: string | null;
  timezone: string | null;
  latitude: number | null;
  longitude: number | null;
  terminal: string | null;
  gate: string | null;
  baggage_claim: string | null;
}

export interface AircraftPosition {
  latitude: number;
  longitude: number;
  altitude_ft: number | null;
  groundspeed_kts: number | null;
  heading: number | null;
  timestamp: IsoTimestamp;
}

export interface FlightStatus {
  fa_flight_id: string | null;
  ident: string;
  ident_icao: string | null;
  airline_iata: string | null;
  flight_number: string | null;
  aircraft_type: string | null;
  registration: string | null;
  status_text: string | null;
  cancelled: boolean;
  diverted: boolean;
  progress_percent: number | null;
  inbound_fa_flight_id: string | null;
  schedule_only: boolean;
  origin: Endpoint;
  destination: Endpoint;
  times: FlightTimes;
  boarding_time: IsoTimestamp | null;
  position: AircraftPosition | null;
}

export interface TrackedFlight {
  id: string;
  ident: string;
  flight_date: string;
  source: string;
  confirmation_code: string | null;
  seat: string | null;
  notes: string | null;
  archived: boolean;
  status: FlightStatus | null;
  inbound: FlightStatus | null;
  last_polled_at: IsoTimestamp | null;
  moved_from: PreviousFlight[];
  created_at: IsoTimestamp;
  updated_at: IsoTimestamp;
}

export interface DelayBaselines {
  departure: UnixSeconds | null;
  arrival: UnixSeconds | null;
  inboundProjection: UnixSeconds | null;
}

/** A flight a tracked row pointed at before the user moved it, oldest first. */
export interface PreviousFlight {
  ident: string;
  flight_date: string;
}
