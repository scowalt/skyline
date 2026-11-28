export interface Env {
  DB: D1Database;
  SKYLINE_API_TOKEN: string;
  FLIGHTAWARE_API_KEY: string;
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  APNS_PRIVATE_KEY?: string;
}

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}

function isAuthorized(request: Request, env: Env): boolean {
  const header = request.headers.get("authorization") ?? "";
  return header === `Bearer ${env.SKYLINE_API_TOKEN}`;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === "GET" && url.pathname === "/health") {
      return json({ ok: true, service: "skyline-worker" });
    }

    if (!url.pathname.startsWith("/v1/")) {
      return json({ error: "not_found" }, 404);
    }

    if (!isAuthorized(request, env)) {
      return json({ error: "unauthorized" }, 401);
    }

    if (request.method === "GET" && url.pathname === "/v1/flights") {
      const { results } = await env.DB.prepare(
        "SELECT id, fa_flight_id, ident, flight_date, source, confirmation_code, seat, notes, status_json, inbound_json, updated_at FROM flights WHERE archived = 0 ORDER BY flight_date ASC"
      ).all();
      return json({ flights: results });
    }

    return json({ error: "not_implemented" }, 501);
  },

  async scheduled(_controller: ScheduledController, _env: Env, _ctx: ExecutionContext): Promise<void> {
    // Adaptive FlightAware AeroAPI polling + APNs alert dispatch will run here.
  },
} satisfies ExportedHandler<Env>;
