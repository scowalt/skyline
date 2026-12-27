import { expect, test } from "bun:test";
import { handleRequest } from "../src/router";
import { sharedFixture } from "./support/fixtures";
import { API_TOKEN, Harness } from "./support/harness";

const path = "/v1/native-errors";
const report = sharedFixture<{ code: string; platform: string; build: string }>("native-error.json");
const tracking = { ERROR_TRACKING_HOST: "https://posthog.test", ERROR_TRACKING_KEY: "test-key" };

async function setup() {
  const harness = await Harness.create({ now: "2026-12-27T12:00:00Z", apns: false, env: tracking });
  harness.relayDown = true;
  harness.network.onJson("POST", /^https:\/\/posthog\.test\/i\/v0\/e\/$/, {});
  return harness;
}

test("an authenticated iPhone report sends only the fixed exception and two build fields", async () => {
  const harness = await setup();
  const request = new Request(`https://skyline.test${path}?flight=private`, {
    method: "POST",
    headers: { authorization: `Bearer ${API_TOKEN}`, "content-type": "application/json", "cf-connecting-ip": "192.0.2.1" },
    body: JSON.stringify(report),
  });
  const pending: Promise<unknown>[] = [];
  const outbound: RequestInit[] = [];
  const response = await handleRequest(request, {
    ...harness.context(),
    fetch: (url, init) => {
      outbound.push(init);
      return harness.network.fetch(url, init);
    },
    waitUntil: (work) => pending.push(work),
  });
  expect(response.status).toBe(204);
  expect(pending).toHaveLength(1);
  await Promise.all(pending);
  expect(outbound[0]?.redirect).toBe("manual");
  expect(outbound[0]?.signal).toBeDefined();
  expect(harness.network.requests).toHaveLength(1);
  const [event] = harness.network.requests;
  expect(event?.url.href).toBe("https://posthog.test/i/v0/e/");
  expect(event?.method).toBe("POST");
  expect(Object.fromEntries(event?.headers ?? [])).toEqual({ "content-type": "application/json" });
  expect(JSON.parse(event?.body ?? "null")).toEqual({
    api_key: "test-key",
    event: "$exception",
    distinct_id: "skyline-native",
    timestamp: "2026-12-27T12:00:00.000Z",
    properties: {
      $lib: "skyline-worker",
      $exception_level: "error",
      $process_person_profile: false,
      $geoip_disable: true,
      handler: "native",
      platform: "ios",
      build: "202611300400.38.1",
      $exception_list: [{
        type: "SkylineNative_outbox_decode",
        value: "Skyline could not decode pending edits.",
        mechanism: { type: "native", handled: true, synthetic: true },
      }],
    },
  });
  expect((await harness.request("POST", path, { ...report, build: "42" })).status).toBe(204);
  expect(harness.network.requests).toHaveLength(1);
  harness.advanceTo("2026-12-27T12:15:00Z");
  expect((await harness.request("POST", path, report)).status).toBe(204);
  expect(harness.network.requests).toHaveLength(2);
});

test("the existing bearer gate rejects missing and wrong credentials, and only exact small reports are accepted", async () => {
  const harness = await setup();
  for (const token of [null, "wrong"]) expect((await harness.request("POST", path, report, token)).status).toBe(401);
  expect((await harness.request("GET", path)).status).toBe(405);
  for (const body of [
    "{", "null", [], {}, { ...report, private: "notes" }, { ...report, code: "toString" }, { ...report, code: "unknown" },
    { ...report, code: [report.code] }, { ...report, platform: "macos" }, { ...report, platform: true },
    ...[undefined, null, 1, [], "", "1.", ".1", "1..2", "1.2.3.4", "abc", "1\n", "9".repeat(64)].map((build) => ({ ...report, build })),
    JSON.stringify(report) + " ".repeat(300),
  ]) expect((await harness.request("POST", path, body)).status).toBe(400);
  const broken = new Request(`https://skyline.test${path}`, {
    method: "POST",
    headers: { authorization: `Bearer ${API_TOKEN}`, "content-type": "application/json" },
    body: new ReadableStream({ start(controller) { controller.error(new Error("private")); } }),
  });
  expect((await handleRequest(broken, harness.context())).status).toBe(400);
  expect(harness.network.requests).toHaveLength(0);
});

test("each native failure has its own grouping and rate limit, even if the sink fails", async () => {
  const harness = await setup();
  const codes = ["outbox_read", "outbox_write", "snapshot_decode", "response_decode", "push_registration", "device_registration", "activity_start", "activity_registration"];
  const send = (code: string) => harness.request("POST", path, { ...report, code });
  for (const missing of ["ERROR_TRACKING_HOST", "ERROR_TRACKING_KEY"] as const) {
    harness.env[missing] = "";
    expect((await send("outbox_read")).status).toBe(204);
    Object.assign(harness.env, tracking);
  }
  expect(harness.network.requests).toHaveLength(0);
  harness.network.on("POST", /^https:\/\/posthog\.test\//, () => { throw new Error("sink offline"); });
  for (const code of codes) {
    expect((await send(code)).status).toBe(204);
    expect((await send(code)).status).toBe(204);
  }
  expect(harness.network.requests.map((request) => JSON.parse(request.body ?? "").properties.$exception_list[0].type))
    .toEqual(codes.map((code) => `SkylineNative_${code}`));
});
