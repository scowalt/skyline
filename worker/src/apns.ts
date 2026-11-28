import type { Env, FetchFn } from "./context";
import type { ApnsEnvironment } from "./db";
import { MINUTE } from "./time";
import type { UnixSeconds } from "./types";

export interface ApnsConfig {
  keyId: string;
  teamId: string;
  privateKeyPem: string;
  bundleId: string;
}

export type PushType = "alert" | "liveactivity";

export interface PushRequest {
  token: string;
  environment: ApnsEnvironment;
  pushType: PushType;
  payload: unknown;
}

export type PushOutcome =
  | { kind: "delivered" }
  | { kind: "token_invalid" }
  | { kind: "failed"; status: number; reason: string | null };

export interface ApnsClient {
  send(request: PushRequest): Promise<PushOutcome>;
}

export const DEFAULT_BUNDLE_ID = "com.scowalt.skyline";
const TOKEN_LIFETIME = 50 * MINUTE;
const INVALID_TOKEN_REASONS = new Set(["BadDeviceToken", "ExpiredToken", "Unregistered"]);

const hosts: Record<ApnsEnvironment, string> = {
  production: "https://api.push.apple.com",
  sandbox: "https://api.sandbox.push.apple.com",
};

export function apnsConfig(env: Env): ApnsConfig | null {
  if (!env.APNS_KEY_ID || !env.APNS_TEAM_ID || !env.APNS_PRIVATE_KEY) return null;
  return {
    keyId: env.APNS_KEY_ID,
    teamId: env.APNS_TEAM_ID,
    privateKeyPem: env.APNS_PRIVATE_KEY,
    bundleId: env.APNS_BUNDLE_ID || DEFAULT_BUNDLE_ID,
  };
}

export function topicFor(bundleId: string, pushType: PushType): string {
  return pushType === "liveactivity" ? `${bundleId}.push-type.liveactivity` : bundleId;
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlJson(value: unknown): string {
  return base64UrlEncode(new TextEncoder().encode(JSON.stringify(value)));
}

export function pemToDer(pem: string): ArrayBuffer {
  const body = pem
    .replace(/\\n/g, "\n")
    .replace(/-----(BEGIN|END) [A-Z ]+-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(body);
  const bytes = new Uint8Array(binary.length);
  for (let index = 0; index < binary.length; index += 1) bytes[index] = binary.charCodeAt(index);
  return bytes.buffer;
}

export async function signProviderToken(config: ApnsConfig, issuedAt: UnixSeconds): Promise<string> {
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToDer(config.privateKeyPem),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signingInput = `${base64UrlJson({ alg: "ES256", kid: config.keyId })}.${base64UrlJson({
    iss: config.teamId,
    iat: issuedAt,
  })}`;
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${base64UrlEncode(new Uint8Array(signature))}`;
}

interface CachedToken {
  token: string;
  issuedAt: UnixSeconds;
}

const tokenCache = new Map<string, CachedToken>();

export async function providerToken(config: ApnsConfig, now: UnixSeconds): Promise<string> {
  const cacheKey = `${config.teamId}:${config.keyId}:${config.privateKeyPem}`;
  const cached = tokenCache.get(cacheKey);
  if (cached !== undefined && now - cached.issuedAt < TOKEN_LIFETIME && now >= cached.issuedAt) return cached.token;
  const token = await signProviderToken(config, now);
  tokenCache.set(cacheKey, { token, issuedAt: now });
  return token;
}

async function failureReason(response: Response): Promise<string | null> {
  try {
    const body: unknown = await response.json();
    if (typeof body === "object" && body !== null && "reason" in body && typeof body.reason === "string") {
      return body.reason;
    }
    return null;
  } catch {
    return null;
  }
}

export function createApnsClient(config: ApnsConfig, fetch: FetchFn, now: UnixSeconds): ApnsClient {
  return {
    async send({ token, environment, pushType, payload }) {
      let response: Response;
      try {
        response = await fetch(`${hosts[environment]}/3/device/${token}`, {
          method: "POST",
          headers: {
            authorization: `bearer ${await providerToken(config, now)}`,
            "apns-push-type": pushType,
            "apns-topic": topicFor(config.bundleId, pushType),
            "apns-priority": "10",
            "content-type": "application/json",
          },
          body: JSON.stringify(payload),
          signal: AbortSignal.timeout(10_000),
        });
      } catch {
        return { kind: "failed", status: 0, reason: null };
      }
      if (response.ok) return { kind: "delivered" };
      const reason = await failureReason(response);
      if (response.status === 410 || (response.status === 400 && reason !== null && INVALID_TOKEN_REASONS.has(reason))) {
        return { kind: "token_invalid" };
      }
      return { kind: "failed", status: response.status, reason };
    },
  };
}
