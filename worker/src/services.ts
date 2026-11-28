import { createAeroApi } from "./aeroapi";
import { createAirportDirectory } from "./airports";
import type { Context } from "./context";
import { createFlightLookup, type FlightLookup } from "./lookup";

export function flightLookupFor(context: Context): FlightLookup {
  const api = createAeroApi(context.env.FLIGHTAWARE_API_KEY, context.fetch);
  return createFlightLookup(api, createAirportDirectory(context.env.DB, api, context.now), context.now);
}
