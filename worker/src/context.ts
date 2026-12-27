import type { Sleep } from "./relay";
import type { UnixSeconds } from "./types";

export interface Env {
  DB: D1Database;
  SKYLINE_API_TOKEN: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_PRIVATE_KEY?: string;
  APNS_BUNDLE_ID?: string;
  ERROR_TRACKING_HOST?: string;
  ERROR_TRACKING_KEY?: string;
  ALERTS_URL?: string;
  ALERTS_HEARTBEAT_TOKEN?: string;
}

export type FetchFn = (url: string, init: RequestInit) => Promise<Response>;

export interface Context {
  env: Env;
  fetch: FetchFn;
  now: UnixSeconds;
  sleep: Sleep;
  waitUntil?: ExecutionContext["waitUntil"];
}
