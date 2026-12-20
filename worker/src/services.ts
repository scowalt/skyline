import { createAdsbSources } from "./adsb";
import type { Context } from "./context";
import { createTailInboundSource } from "./inbound";
import { createFlightLookup, type FlightLookup } from "./lookup";
import { createAirlineFeed, createRelayedFetch } from "./relay";

/** adsb.lol refuses Cloudflare's network, so positions come through the relay like airline pages. */
const POSITIONS = { maxAge: 30, waitMs: 10_000 };
const TAIL_INBOUND = { maxAge: 5 * 60, waitMs: 10_000 };

export function flightLookupFor(context: Context): FlightLookup {
  return createFlightLookup(
    createAirlineFeed(context.env.DB, context.now, context.sleep, context.fetch),
    createAdsbSources(createRelayedFetch(context.env.DB, context.now, context.sleep, POSITIONS), context.now),
    context.now,
    createTailInboundSource(createRelayedFetch(context.env.DB, context.now, context.sleep, TAIL_INBOUND)),
  );
}
