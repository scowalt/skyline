import type { UnixSeconds } from "./types";

export interface Env {
  DB: D1Database;
  SKYLINE_API_TOKEN: string;
  FLIGHTAWARE_API_KEY: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_PRIVATE_KEY?: string;
  APNS_BUNDLE_ID?: string;
}

export type FetchFn = (url: string, init: RequestInit) => Promise<Response>;

export interface Context {
  env: Env;
  fetch: FetchFn;
  now: UnixSeconds;
}
