import { describe, expect, test } from "bun:test";
import {
  activityAttributes,
  activityContent,
  endPayload,
  sameActivityContent,
  startPayload,
  updatePayload,
  type FlightActivityContent,
} from "../src/liveActivity";
import type { FlightStatus } from "../src/types";
import { at, scheduledStatus, sharedFixture } from "./support/fixtures";

interface LiveActivityVector {
  now: string;
  status: FlightStatus;
  seat: string;
  content: FlightActivityContent;
}

const vector = sharedFixture<LiveActivityVector>("live-activity-content.json");
const now = at(vector.now);

describe("fixtures/live-activity-content.json", () => {
  test("builds the FlightActivityContent vector", () => {
    expect(activityContent(vector.status, null, vector.seat, now)).toEqual(vector.content);
  });

  test("encodes keys in camelCase with Unix-second times", () => {
    expect(JSON.parse(JSON.stringify(activityContent(vector.status, null, vector.seat, now)))).toEqual(vector.content);
  });
});

interface LiveActivityInboundVector extends LiveActivityVector {
  inbound: FlightStatus;
}

const inboundVector = sharedFixture<LiveActivityInboundVector>("live-activity-inbound.json");

describe("fixtures/live-activity-inbound.json", () => {
  test("carries the inbound plane before departure", () => {
    expect(activityContent(inboundVector.status, inboundVector.inbound, inboundVector.seat, at(inboundVector.now))).toEqual(inboundVector.content);
  });

  test("drops the inbound plane once the flight leaves the gate", () => {
    expect(activityContent(vector.status, inboundVector.inbound, null, now).inbound).toBeNull();
  });

  test("a change to the inbound plane counts as new content", () => {
    const status = inboundVector.status;
    const inbound = inboundVector.inbound;
    const landed = { ...inbound, times: { ...inbound.times, on: { ...inbound.times.on, actual: "2026-12-01T16:55:00Z" } } };
    const nowAt = at(inboundVector.now);
    expect(sameActivityContent(activityContent(status, inbound, null, nowAt), activityContent(status, landed, null, nowAt))).toBe(false);
  });
});

describe("live activity payloads", () => {
  test("update carries the API.md timestamp and stale date", () => {
    expect(updatePayload(vector.content, now)).toEqual({
      aps: { timestamp: 1796152200, event: "update", "content-state": vector.content, "stale-date": 1796155800 },
    });
  });

  test("push-to-start names the attributes type and includes an alert", () => {
    const alert = { title: "UA123 to EWR", body: "Departs 10:00 AM from SFO, gate F12." };
    const payload = startPayload(activityAttributes("flt_3k9x2m", vector.status), vector.content, alert, now);
    expect(payload.aps).toMatchObject({
      event: "start",
      "attributes-type": "FlightActivityAttributes",
      attributes: {
        flightID: "flt_3k9x2m",
        ident: "UA123",
        originCode: "SFO",
        destinationCode: "EWR",
        originTimezone: "America/Los_Angeles",
        destinationTimezone: "America/New_York",
      },
      alert,
      "content-state": vector.content,
    });
  });

  test("end carries a dismissal date", () => {
    const payload = endPayload(vector.content, now);
    expect(payload.aps.event).toBe("end");
    expect(payload.aps["dismissal-date"]).toBeGreaterThan(now);
  });

  test("progress is clamped to 0...1 and missing progress is zero", () => {
    expect(activityContent({ ...vector.status, progress_percent: 140 }, null, null, now).progress).toBe(1);
    expect(activityContent({ ...vector.status, progress_percent: null }, null, null, now).progress).toBe(0);
  });

  test("content comparison ignores updatedAt but sees phase changes", () => {
    const status = scheduledStatus();
    const early = activityContent(status, null, null, at("2026-12-01T16:00:00Z"));
    const later = activityContent(status, null, null, at("2026-12-01T16:30:00Z"));
    const boarding = activityContent(status, null, null, at("2026-12-01T17:30:00Z"));
    expect(sameActivityContent(early, later)).toBe(true);
    expect(sameActivityContent(early, boarding)).toBe(false);
  });
});
