import type { StoredFlight } from "./db";
import { departureAt } from "./status";
import { DAY, startOfDate, toIso } from "./time";
import type { TrackedFlight, UnixSeconds } from "./types";

export function toTrackedFlight(flight: StoredFlight): TrackedFlight {
  return {
    id: flight.id,
    ident: flight.ident,
    flight_date: flight.flightDate,
    source: flight.source,
    confirmation_code: flight.confirmationCode,
    seat: flight.seat,
    notes: flight.notes,
    archived: flight.archived,
    status: flight.status,
    inbound: flight.inbound,
    last_polled_at: flight.lastPolledAt === null ? null : toIso(flight.lastPolledAt),
    moved_from: flight.movedFrom,
    created_at: toIso(flight.createdAt),
    updated_at: toIso(flight.updatedAt),
  };
}

export function trackedDeparture(flight: StoredFlight): UnixSeconds {
  return flight.status === null ? startOfDate(flight.flightDate) : departureAt(flight.status);
}

export const RECENT_PAST = 2 * DAY;

export function visibleFlights(flights: StoredFlight[], now: UnixSeconds): StoredFlight[] {
  return flights
    .filter((flight) => !flight.archived || trackedDeparture(flight) >= now - RECENT_PAST)
    .sort((a, b) => trackedDeparture(a) - trackedDeparture(b) || a.createdAt - b.createdAt);
}

export function newFlightId(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(10));
  return `flt_${Array.from(bytes, (byte) => (byte % 36).toString(36)).join("")}`;
}
