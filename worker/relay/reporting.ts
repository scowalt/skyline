// Shared with the Worker. The standalone relay copies this file next to relay.ts.
interface ReportingContext {
  env: { ERROR_TRACKING_HOST?: string; ERROR_TRACKING_KEY?: string };
  fetch: (url: string, init: RequestInit) => Promise<Response>;
  now: number;
}

const ERROR_TRACKING_LIB = "skyline-worker";
const SEND_TIMEOUT_MS = 5_000;
const REPORT_INTERVAL_SECONDS = 15 * 60;

const incidents = {
  FlightPollFailed: { handler: "scheduled", transaction: "poll flight", value: "Could not poll a flight; deferred for 30 minutes" },
  FlightLookupUnavailable: { handler: "fetch", transaction: "look up flight", value: "The airline or relay did not answer" },
  RelayHeartbeatCheckFailed: { handler: "scheduled", transaction: "check relay heartbeat", value: "Could not check the relay heartbeat" },
  RelayPollFailed: { handler: "relay", transaction: "poll for work", value: "Could not retrieve pending work from the Worker" },
  RelayDeliveryFailed: { handler: "relay", transaction: "deliver results", value: "Could not deliver results to the Worker" },
};

type Incident = keyof typeof incidents;
type FailureKind = "database" | "unexpected" | "unavailable" | "upstream_response" | "invalid_response";
const nextReport = new Map<Incident, number>();

export function reportIncident(context: ReportingContext, type: Incident, failure: FailureKind): Promise<void> {
  if (context.now < (nextReport.get(type) ?? 0)) return Promise.resolve();
  return sendException(context, () => {
    nextReport.set(type, context.now + REPORT_INTERVAL_SECONDS);
    const { handler, transaction, value } = incidents[type];
    const mechanism = { type: handler, handled: type !== "RelayHeartbeatCheckFailed", synthetic: true };
    return { handler, transaction, failure, $exception_list: [{ type, value, mechanism }] };
  });
}

function endpoint(host: string | undefined): string | null {
  if (host === undefined) return null;
  try {
    const url = new URL(host.trim());
    if (url.protocol !== "https:" && url.protocol !== "http:") return null;
    return new URL("/i/v0/e/", url.origin).href;
  } catch {
    return null;
  }
}

export async function sendException(
  context: ReportingContext,
  properties: (key: string) => Record<string, unknown>,
  distinctId: typeof ERROR_TRACKING_LIB | "skyline-native" = ERROR_TRACKING_LIB,
): Promise<void> {
  try {
    const target = endpoint(context.env.ERROR_TRACKING_HOST);
    const key = context.env.ERROR_TRACKING_KEY?.trim();
    if (target === null || key === undefined || key === "") return;
    const response = await context.fetch(target, {
      method: "POST",
      ...(distinctId === "skyline-native" ? { redirect: "manual" } : {}),
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        api_key: key,
        event: "$exception",
        distinct_id: distinctId,
        timestamp: new Date(context.now * 1000).toISOString(),
        properties: { $exception_level: "error", $process_person_profile: false, $lib: ERROR_TRACKING_LIB, ...properties(key) },
      }),
      signal: AbortSignal.timeout(SEND_TIMEOUT_MS),
    });
    if (!response.ok) console.error(`Error tracking refused the report with ${response.status}`);
  } catch {
    console.error("Error tracking is unreachable");
  }
}
