import { spyOn } from "bun:test";

// Run the actual relay loop in a child process; no airline or Worker calls leave it.
const reports: unknown[] = [];
const delays: number[] = [];
let polls = 0;
let deliveries = 0;
spyOn(console, "log").mockImplementation(() => {});
spyOn(Bun, "sleep").mockImplementation(async (ms) => {
  delays.push(Number(ms));
});

async function offlineFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const url = String(input);
  if (url === "https://capture.test/i/v0/e/") {
    if (new Headers(init?.headers).has("authorization")) throw new Error("Unexpected credentials");
    reports.push(JSON.parse(String(init?.body)));
    return new Response(null, { status: 503 });
  }
  if (url === "https://worker.test/v1/relay/results") {
    deliveries++;
    throw new Error("private delivery details");
  }
  if (url !== "https://worker.test/v1/relay/requests?wait=20") process.exit(2);
  switch (++polls) {
    case 1: return Response.json({ requests: [] });
    case 2: return Response.json({ error: "internal_error" }, { status: 500 });
    case 3: throw new DOMException("cancelled", "AbortError");
    case 4:
      if (reports.length > 0) process.exit(3);
      return new Response("private upstream body", { status: 503 });
    case 5: return new Response("private invalid JSON");
    case 6: return Response.json({
      requests: [{ key: "WN123:2026-12-01", airline: "WN", origin: null, destination: null }],
      fetches: [{ url: "https://private.test/flight?query=private" }],
    });
    default:
      await new Promise((resolve) => setTimeout(resolve, 0));
      process.stdout.write(JSON.stringify({ reports, delays, deliveries }));
      return process.exit(0);
  }
}

Object.assign(globalThis, { fetch: offlineFetch });
