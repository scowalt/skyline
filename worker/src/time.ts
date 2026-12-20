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

function zoneOffsetSeconds(utcSeconds: UnixSeconds, timeZone: string): number {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).formatToParts(new Date(utcSeconds * 1000));
  const part = (type: Intl.DateTimeFormatPartTypes): number => Number(parts.find((p) => p.type === type)?.value ?? 0);
  const wall = Date.UTC(part("year"), part("month") - 1, part("day"), part("hour"), part("minute"), part("second")) / 1000;
  return wall - utcSeconds;
}

/** The instant a wall clock in `timeZone` shows `time` ("HH:MM") on `date`, or null for a malformed time. */
export function zonedInstant(date: string, time: string, timeZone: string | null): IsoTimestamp | null {
  if (!isCalendarDate(date) || !/^\d{2}:\d{2}$/.test(time)) return null;
  const wall = toSeconds(`${date}T${time}:00Z`);
  if (Number.isNaN(wall)) return null;
  const zone = resolvedTimeZone(timeZone);
  const guess = wall - zoneOffsetSeconds(wall, zone);
  return toIso(wall - zoneOffsetSeconds(guess, zone));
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
