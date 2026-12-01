import type { Alert } from "./alerts";
import { apnsConfig, createApnsClient, type ApnsClient, type PushOutcome } from "./apns";
import type { Context } from "./context";
import {
  claimAlert,
  clearLiveActivityStartToken,
  deleteDevice,
  deleteLiveActivityToken,
  listDevices,
  liveActivityTokens,
} from "./db";

export interface Notifier {
  claim(flightId: string, key: string): Promise<boolean>;
  alert(flightId: string, alert: Alert): Promise<void>;
  updateActivity(flightId: string, payload: unknown): Promise<void>;
  endActivity(flightId: string, payload: unknown): Promise<void>;
  startActivity(payload: unknown): Promise<void>;
}

/** Notification category whose action opens the move sheet in the app. */
export const CANCELLED_CATEGORY = "FLIGHT_CANCELLED";

export function alertPayload(flightId: string, alert: Alert) {
  const aps = { alert: { title: alert.title, body: alert.body }, sound: "default", "thread-id": flightId };
  return {
    aps: alert.kind === "cancelled" ? { ...aps, category: CANCELLED_CATEGORY } : aps,
    flight_id: flightId,
    kind: alert.kind,
  };
}

function logFailure(outcome: PushOutcome, target: string): void {
  if (outcome.kind === "failed") console.warn(`APNs push to ${target} failed`, outcome.status, outcome.reason);
}

export function createNotifier(context: Context): Notifier {
  const db = context.env.DB;
  const config = apnsConfig(context.env);
  const client: ApnsClient | null = config === null ? null : createApnsClient(config, context.fetch, context.now);

  return {
    claim(flightId, key) {
      return claimAlert(db, flightId, key, context.now);
    },
    async alert(flightId, alert) {
      if (client === null) return;
      for (const device of await listDevices(db)) {
        const outcome = await client.send({
          token: device.apnsToken,
          environment: device.environment,
          pushType: "alert",
          payload: alertPayload(flightId, alert),
        });
        if (outcome.kind === "token_invalid") await deleteDevice(db, device.id);
        logFailure(outcome, `device ${device.id}`);
      }
    },
    async updateActivity(flightId, payload) {
      if (client === null) return;
      for (const token of await liveActivityTokens(db, flightId)) {
        const outcome = await client.send({
          token: token.pushToken,
          environment: token.environment,
          pushType: "liveactivity",
          payload,
        });
        if (outcome.kind === "token_invalid") await deleteLiveActivityToken(db, flightId, token.deviceId);
        logFailure(outcome, `activity ${flightId}/${token.deviceId}`);
      }
    },
    async endActivity(flightId, payload) {
      const tokens = await liveActivityTokens(db, flightId);
      for (const token of tokens) {
        if (client !== null) {
          const outcome = await client.send({
            token: token.pushToken,
            environment: token.environment,
            pushType: "liveactivity",
            payload,
          });
          logFailure(outcome, `activity ${flightId}/${token.deviceId}`);
        }
        await deleteLiveActivityToken(db, flightId, token.deviceId);
      }
    },
    async startActivity(payload) {
      if (client === null) return;
      for (const device of await listDevices(db)) {
        if (device.liveActivityStartToken === null) continue;
        const outcome = await client.send({
          token: device.liveActivityStartToken,
          environment: device.environment,
          pushType: "liveactivity",
          payload,
        });
        if (outcome.kind === "token_invalid") await clearLiveActivityStartToken(db, device.id);
        logFailure(outcome, `start token on ${device.id}`);
      }
    },
  };
}
