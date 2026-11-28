import { describe, expect, test } from "bun:test";
import { apnsConfig, createApnsClient, providerToken, signProviderToken, type ApnsConfig, type PushOutcome } from "../src/apns";
import type { Env } from "../src/context";
import { D1Shim } from "./support/d1";
import { generateSigningKey } from "./support/keys";
import { FakeNetwork } from "./support/network";

function decodeSegment(segment: string): unknown {
  return JSON.parse(Buffer.from(segment, "base64url").toString("utf8"));
}

async function config(keyId = "KEY1234567"): Promise<{ config: ApnsConfig; publicKey: CryptoKey }> {
  const { pem, publicKey } = await generateSigningKey();
  return { config: { keyId, teamId: "TEAM123456", privateKeyPem: pem, bundleId: "com.scowalt.skyline" }, publicKey };
}

describe("APNs provider token", () => {
  test("is an ES256 JWT that verifies against the public key", async () => {
    const { config: apns, publicKey } = await config();
    const token = await signProviderToken(apns, 1796152200);
    const [header, claims, signature] = token.split(".");
    if (header === undefined || claims === undefined || signature === undefined) throw new Error("malformed JWT");
    expect(decodeSegment(header)).toEqual({ alg: "ES256", kid: "KEY1234567" });
    expect(decodeSegment(claims)).toEqual({ iss: "TEAM123456", iat: 1796152200 });
    const valid = await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      Buffer.from(signature, "base64url"),
      new TextEncoder().encode(`${header}.${claims}`),
    );
    expect(valid).toBe(true);
  });

  test("accepts a PEM pasted with escaped newlines", async () => {
    const { config: apns } = await config();
    const escaped = { ...apns, privateKeyPem: apns.privateKeyPem.replace(/\n/g, "\\n") };
    expect((await signProviderToken(escaped, 1)).split(".")).toHaveLength(3);
  });

  test("is reused for 50 minutes then reissued", async () => {
    const { config: apns } = await config("CACHEKEY01");
    const first = await providerToken(apns, 1000);
    expect(await providerToken(apns, 1000 + 49 * 60)).toBe(first);
    expect(await providerToken(apns, 1000 + 50 * 60)).not.toBe(first);
  });
});

describe("APNs client", () => {
  test("posts to the environment's host with push headers", async () => {
    const { config: apns } = await config();
    const network = new FakeNetwork().on("POST", /api\.sandbox\.push\.apple\.com\/3\/device\//, () => new Response(null, { status: 200 }));
    const outcome = await createApnsClient(apns, network.fetch, 1000).send({
      token: "abc123",
      environment: "sandbox",
      pushType: "liveactivity",
      payload: { aps: { event: "update" } },
    });
    expect(outcome).toEqual({ kind: "delivered" });
    const [request] = network.requests;
    expect(request?.url.href).toBe("https://api.sandbox.push.apple.com/3/device/abc123");
    expect(request?.headers.get("apns-push-type")).toBe("liveactivity");
    expect(request?.headers.get("apns-topic")).toBe("com.scowalt.skyline.push-type.liveactivity");
    expect(request?.headers.get("authorization")).toStartWith("bearer ");
    expect(JSON.parse(request?.body ?? "")).toEqual({ aps: { event: "update" } });
  });

  test.each<[number, { reason: string }, PushOutcome["kind"]]>([
    [410, { reason: "Unregistered" }, "token_invalid"],
    [400, { reason: "BadDeviceToken" }, "token_invalid"],
    [400, { reason: "ExpiredToken" }, "token_invalid"],
    [400, { reason: "BadTopic" }, "failed"],
    [500, { reason: "InternalServerError" }, "failed"],
  ])("status %p %p is %p", async (status, body, kind) => {
    const { config: apns } = await config();
    const network = new FakeNetwork().onJson("POST", /push\.apple\.com/, body, status);
    const outcome = await createApnsClient(apns, network.fetch, 1000).send({
      token: "abc",
      environment: "production",
      pushType: "alert",
      payload: {},
    });
    expect(outcome.kind).toBe(kind);
    expect(network.requests[0]?.url.host).toBe("api.push.apple.com");
  });

  test("config is null until every secret is set and defaults the bundle id", () => {
    const env: Env = { DB: new D1Shim().asD1(), SKYLINE_API_TOKEN: "t", FLIGHTAWARE_API_KEY: "k" };
    expect(apnsConfig(env)).toBeNull();
    expect(apnsConfig({ ...env, APNS_KEY_ID: "K", APNS_TEAM_ID: "T" })).toBeNull();
    expect(apnsConfig({ ...env, APNS_KEY_ID: "K", APNS_TEAM_ID: "T", APNS_PRIVATE_KEY: "P" })?.bundleId).toBe("com.scowalt.skyline");
  });
});
