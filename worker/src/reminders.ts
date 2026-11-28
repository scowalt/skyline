import type { Alert } from "./alerts";
import { BOARDING_LEAD } from "./phase";
import { cityOf, projectedTime } from "./status";
import { DAY, clockTime } from "./time";
import type { FlightStatus, UnixSeconds } from "./types";

export function dueReminders(status: FlightStatus, now: UnixSeconds): Alert[] {
  if (status.cancelled || status.times.out.actual !== null) return [];
  const departure = projectedTime(status.times.out);
  if (departure <= now) return [];
  const boardingAt = departure - BOARDING_LEAD;
  const timeZone = status.origin.timezone;
  if (now >= boardingAt) {
    const gate = status.origin.gate === null ? "" : ` at gate ${status.origin.gate}`;
    return [
      {
        kind: "boarding",
        key: "boarding",
        title: `${status.ident} boarding soon`,
        body: `Boarding starts around ${clockTime(boardingAt, timeZone)}${gate}.`,
      },
    ];
  }
  if (now >= departure - DAY) {
    return [
      {
        kind: "check_in",
        key: "check_in",
        title: `${status.ident} check-in open`,
        body: `Check in for your ${clockTime(departure, timeZone)} flight to ${cityOf(status.destination)}.`,
      },
    ];
  }
  return [];
}
