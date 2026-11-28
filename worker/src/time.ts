import type { IsoTimestamp, UnixSeconds } from "./types";

export const MINUTE = 60;
export const HOUR = 60 * MINUTE;
export const DAY = 24 * HOUR;

export function toSeconds(iso: IsoTimestamp): UnixSeconds {
  return Math.floor(Date.parse(iso) / 1000);
}

export function toIso(seconds: UnixSeconds): IsoTimestamp {
  return new Date(seconds * 1000).toISOString().replace(/\.\d{3}Z$/, "Z");
}

export function parseInstant(value: string): IsoTimestamp | null {
  const millis = Date.parse(value);
  return Number.isNaN(millis) ? null : toIso(Math.floor(millis / 1000));
}

const CALENDAR_DATE = /^(\d{4})-(\d{2})-(\d{2})$/;

export function isCalendarDate(value: string): boolean {
  const match = CALENDAR_DATE.exec(value);
  if (!match) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(value);
}

export function startOfDate(date: string): UnixSeconds {
  return toSeconds(`${date}T00:00:00Z`);
}

export function shiftDate(date: string, days: number): string {
  return toIso(startOfDate(date) + days * DAY).slice(0, 10);
}

function isKnownTimeZone(timeZone: string): boolean {
  try {
    new Intl.DateTimeFormat("en-US", { timeZone });
    return true;
  } catch {
    return false;
  }
}

function resolvedTimeZone(timeZone: string | null): string {
  return timeZone !== null && isKnownTimeZone(timeZone) ? timeZone : "UTC";
}

export function localDate(iso: IsoTimestamp, timeZone: string | null): string {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone: resolvedTimeZone(timeZone),
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(new Date(iso));
  const part = (type: Intl.DateTimeFormatPartTypes): string => parts.find((p) => p.type === type)?.value ?? "";
  return `${part("year")}-${part("month")}-${part("day")}`;
}

export function clockTime(seconds: UnixSeconds, timeZone: string | null): string {
  return new Intl.DateTimeFormat("en-US", {
    timeZone: resolvedTimeZone(timeZone),
    hour: "numeric",
    minute: "2-digit",
  })
    .format(new Date(seconds * 1000))
    .replace(/ /g, " ");
}

export function describeDuration(seconds: number): string {
  const totalMinutes = Math.round(Math.abs(seconds) / MINUTE);
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  if (hours === 0) return `${minutes} min`;
  return minutes === 0 ? `${hours} h` : `${hours} h ${minutes} min`;
}
