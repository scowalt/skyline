import type { Context } from "./context";
import { reportError, reportIncident } from "./errorTracking";
import { runPollerTick } from "./poller";
import { relayIsAlive } from "./relay";

export const HEARTBEAT_SOURCE = "skyline";
const SEND_TIMEOUT_MS = 5_000;

export const HEARTBEATS = {
  poller: "15m",
  relay: "30m",
} as const;

type HeartbeatJob = keyof typeof HEARTBEATS;

export function heartbeatUrl(alertsUrl: string, job: HeartbeatJob): string {
  return `${alertsUrl.replace(/\/+$/, "")}/heartbeat/${HEARTBEAT_SOURCE}/${job}?every=${HEARTBEATS[job]}`;
}

async function beat(context: Context, alertsUrl: string, token: string, job: HeartbeatJob): Promise<void> {
  try {
    const response = await context.fetch(heartbeatUrl(alertsUrl, job), {
      method: "POST",
      headers: { authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(SEND_TIMEOUT_MS),
    });
    if (!response.ok) console.error(`The alerts router refused the ${job} heartbeat with ${response.status}`);
  } catch (failure) {
    console.error(`The ${job} heartbeat did not reach the alerts router`, failure instanceof Error ? failure.name : "unknown");
  }
}

export async function sendHeartbeats(context: Context): Promise<void> {
  const { ALERTS_URL: alertsUrl, ALERTS_HEARTBEAT_TOKEN: token } = context.env;
  if (alertsUrl === undefined || alertsUrl === "" || token === undefined || token === "") return;
  await beat(context, alertsUrl, token, "poller");
  const alive = await relayIsAlive(context.env.DB, context.now).catch(async (error: unknown) => {
    await reportIncident(context, "RelayHeartbeatCheckFailed", "database");
    throw error;
  });
  if (alive) await beat(context, alertsUrl, token, "relay");
}

export async function runCronTick(context: Context, cron: string): Promise<void> {
  try {
    await runPollerTick(context);
  } catch (error) {
    console.error("The poller tick failed", error);
    await reportError(context, { kind: "scheduled", cron }, error);
    throw error;
  }
  await sendHeartbeats(context);
}
