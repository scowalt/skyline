# Skyline v1 Specification

Skyline (`com.scowalt.skyline`) is a personal native iOS flight tracker inspired by Flighty, built with Swift 6, SwiftUI, WidgetKit, ActivityKit, and `xtool` (mirroring Dayline), backed by a thin Cloudflare Workers + D1 service. Flight status comes from airline websites (United, American and Delta), fetched by a relay on a residential IP, and live positions come from adsb.lol and adsbdb.

## 1. Goals & v1 Scope

### In scope (v1)
- **Live Flight Card & Map**: Upcoming and active flights showing airline, flight number, aircraft type/tail, departure/arrival airports, terminal, gate, baggage claim, scheduled vs. estimated/actual times, delay delta, countdowns, and a MapKit route view with live aircraft position.
- **Where's My Plane (Inbound Aircraft)**: Tracks the incoming aircraft's previous leg via the airline's inbound-flight field (`inbound_fa_flight_id`) / registration so cascading delays surface before the airline announces them.
- **Live Activities & Widgets**:
  - Lock Screen and Dynamic Island Live Activity for active flights (boarding countdown, in-flight progress, gate/ETA) updated via APNs ActivityKit push tokens.
  - Home Screen (small, medium) and Lock Screen (inline, rectangular) Up Next flight widgets sharing an App Group snapshot store (`group.com.scowalt.skyline`).
- **Push Notifications (APNs)**:
  - Departure/arrival terminal changes (gate changes show in the app and Live Activity without a push)
  - Estimated departure/arrival delay shifts (≥10 min) or inbound aircraft delays
  - 24-hour check-in open and boarding start reminders
  - Touchdown with arrival gate and baggage carousel
- **Flight Ingestion**:
  - **ScoBot API (primary)**: Authenticated REST API on the Worker so ScoBot can add/update flights from confirmation emails or user requests.
  - **In-app Flight # Search**: Enter airline + flight number + date (e.g. `UA 123`) to look up from the airline and add.
- **Demo Mode (`-demo`)**: Built-in realistic mock flights (on-time, delayed inbound, in-flight) for simulator testing and UI iteration without hitting airline sites.

### Deferred (v2+)
- Flight Passport & lifetime stats / historical route map
- Multi-user accounts
- Google Calendar auto-sync
- Manual offline flight entry form

## 2. Architecture

```text
ScoBot (email / chat) ──┐
                        ▼  Bearer token (HTTPS)
iOS App (Skyline) ◄────► Cloudflare Worker ◄──── relay on beegent ────► united.com, aa.com, delta.com,
                                                                          adsb.lol (positions)
  ├─ SwiftUI App            ├─ D1 (SQLite)
  ├─ SkylineKit             ├─ Cron Trigger (adaptive polling)
  ├─ SkylineCore            └─ APNs HTTP/2 (ES256 JWT via Web Crypto)
  └─ SkylineWidget (Widgets + Live Activities)
```

### Adaptive Polling Cadence
To keep airline traffic low, the Worker cron runs every 5 minutes and only polls flights whose `next_poll_at <= now`:
- `> 24h` before scheduled departure: every **6 hours**
- `3h – 24h` before scheduled departure: every **30 minutes**
- `< 3h` before departure through gate arrival: every **5 minutes**
- `> 30m` after gate arrival, an hour after a landed flight was due at the gate, or cancelled: stop polling (`archived`)

From 24h before departure, each poll also refreshes the inbound leg when `inbound_fa_flight_id` is present, until the leg has an actual gate arrival. Southwest's source never reports one, so its inbound legs refresh until the flight itself takes off or is archived.

## 3. Worker REST API (ScoBot & iOS)

All `/v1/*` endpoints require `Authorization: Bearer <SKYLINE_API_TOKEN>`.

| Method | Path | Purpose |
| --- | --- | --- |
| `GET` | `/health` | Public liveness check |
| `GET` | `/v1/flights` | List tracked flights (upcoming, active, recent past) with latest snapshot + inbound leg |
| `POST` | `/v1/flights` | Add a flight by `{ ident, date, source, confirmation_code?, seat?, notes? }` (used by ScoBot and in-app search) |
| `GET` | `/v1/flights/search?ident=UA123&date=2026-12-01` | Preview airline matches before adding |
| `DELETE` | `/v1/flights/:id` | Remove a tracked flight |
| `POST` | `/v1/devices` | Register/update iOS APNs device token and optional Live Activity push-to-start token |
| `POST` | `/v1/flights/:id/live-activity` | Register per-flight ActivityKit update push token |

## 4. Verification Plan
- `swift test --package-path Core` passes on Linux and macOS.
- `xtool dev build --triple arm64-apple-ios-simulator` builds the app + widget extension cleanly.
- Worker TypeScript typecheck (`npm run typecheck`) and D1 migration apply cleanly locally via `wrangler`.
- Simulator `-demo` run renders upcoming list, live flight detail + map, inbound plane card, and widgets.
