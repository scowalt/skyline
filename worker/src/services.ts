import { createAdsbSources } from "./adsb";
import type { Context } from "./context";
import { createFlightLookup, type FlightLookup } from "./lookup";
import { createAirlineFeed } from "./relay";

export function flightLookupFor(context: Context): FlightLookup {
  return createFlightLookup(
    createAirlineFeed(context.env.DB, context.now, context.sleep),
    createAdsbSources(context.fetch, context.now),
    context.now,
  );
}
