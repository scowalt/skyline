import { AIRPORT_ROWS } from "./airportData";

export interface AirportInfo {
  iata: string;
  icao: string;
  name: string;
  city: string;
  timezone: string;
  latitude: number;
  longitude: number;
}

let index: Map<string, AirportInfo> | null = null;

function airportIndex(): Map<string, AirportInfo> {
  index ??= new Map(
    AIRPORT_ROWS.map(([iata, icao, name, city, timezone, latitude, longitude]) => [
      iata,
      { iata, icao, name, city, timezone, latitude, longitude },
    ]),
  );
  return index;
}

export function airportByIata(iata: string): AirportInfo | null {
  return airportIndex().get(iata.toUpperCase()) ?? null;
}
