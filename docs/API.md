# Skyline Worker API contract

The Worker (`worker/`) and the app (`SkylineCore`) both read this contract. The
JSON files in `fixtures/` are test vectors that both test suites load:
`swift test --package-path Core` and `bun test` in `worker/`. When a rule
changes, change the fixture first.

All timestamps in REST bodies are ISO 8601 UTC strings with a `Z` suffix and
no fractional seconds. Every key is `snake_case`. Missing values are `null`.

## Authentication

Every `/v1/*` request needs `Authorization: Bearer <SKYLINE_API_TOKEN>`.
Missing or wrong tokens get `401 {"error":"unauthorized"}`. Errors always look
like `{"error": "<code>", "message": "<human text>"}` (`message` optional).

## Types

### `EventTimes`

```json
{ "scheduled": "2026-12-01T18:00:00Z", "estimated": null, "actual": null }
```

`scheduled` is always present.

### `FlightTimes`

```json
{ "out": EventTimes, "off": EventTimes, "on": EventTimes, "in": EventTimes }
```

`out` is gate departure, `off` is takeoff, `on` is touchdown, `in` is gate
arrival. These are AeroAPI's names. When AeroAPI omits `scheduled_off`, the
Worker uses `scheduled_out`. When it omits `scheduled_on`, it uses
`scheduled_in`.

### `Endpoint`

```json
{
  "code": "SFO",
  "icao": "KSFO",
  "name": "San Francisco Int'l",
  "city": "San Francisco",
  "timezone": "America/Los_Angeles",
  "latitude": 37.6189,
  "longitude": -122.3750,
  "terminal": "3",
  "gate": "F12",
  "baggage_claim": null
}
```

`code` is IATA when known, else ICAO. Coordinates come from AeroAPI
`/airports/{code}`, cached in D1. `baggage_claim` is only set on the
destination.

### `AircraftPosition`

```json
{
  "latitude": 39.1, "longitude": -104.2,
  "altitude_ft": 36000, "groundspeed_kts": 452, "heading": 92,
  "timestamp": "2026-12-01T19:10:00Z"
}
```

### `FlightStatus`

```json
{
  "fa_flight_id": "UAL123-1796000000-airline-0123",
  "ident": "UA123",
  "ident_icao": "UAL123",
  "airline_iata": "UA",
  "flight_number": "123",
  "aircraft_type": "B39M",
  "registration": "N37522",
  "status_text": "Scheduled",
  "cancelled": false,
  "diverted": false,
  "progress_percent": 0,
  "inbound_fa_flight_id": "UAL456-1795990000-airline-0456",
  "schedule_only": false,
  "origin": Endpoint,
  "destination": Endpoint,
  "times": FlightTimes,
  "position": AircraftPosition | null
}
```

`schedule_only` is `true` when the status came from AeroAPI `/schedules`
because the flight is too far out for `/flights`. Such a status has no gates
and no estimates.

### `TrackedFlight`

```json
{
  "id": "flt_3k9x2m",
  "ident": "UA123",
  "flight_date": "2026-12-01",
  "source": "scobot",
  "confirmation_code": "ABC123",
  "seat": "14C",
  "notes": null,
  "archived": false,
  "status": FlightStatus | null,
  "inbound": FlightStatus | null,
  "last_polled_at": "2026-12-01T17:55:00Z",
  "created_at": "2026-11-20T03:12:00Z",
  "updated_at": "2026-12-01T17:55:00Z"
}
```

`ident` is normalized: uppercase with no spaces (`"ua 123"` becomes `"UA123"`).
`flight_date` is the local departure date at the origin. `status` is `null`
until AeroAPI resolves the flight. `archived` means polling stopped. It does
not mean the flight is hidden.

## Endpoints

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| `GET` | `/health` | | `200 {"ok":true,"service":"skyline-worker"}` (no auth) |
| `GET` | `/v1/flights` | | `200 {"flights":[TrackedFlight]}`: every non-archived flight, plus archived flights whose departure was within the last 48 hours, sorted by departure ascending |
| `POST` | `/v1/flights` | `{ident, date, source, fa_flight_id?, confirmation_code?, seat?, notes?, force?}` | `201 {"flight":TrackedFlight}` when created, `200` when the same `(ident, date)` or `fa_flight_id` already exists (non-null optional fields are merged in). `400 invalid_request`. `404 flight_not_found` when AeroAPI has no match and `force` is not `true`. With `force`, the flight is stored unresolved and the poller keeps trying. |
| `GET` | `/v1/flights/search?ident=UA123&date=2026-12-01` | | `200 {"matches":[FlightStatus]}`, never persisted |
| `DELETE` | `/v1/flights/:id` | | `204`, or `404 not_found` |
| `POST` | `/v1/devices` | `{device_id, apns_token, live_activity_start_token?, environment}` | `204`. `environment` is `"sandbox"` or `"production"`. |
| `POST` | `/v1/flights/:id/live-activity` | `{device_id, push_token}` | `204`, or `404 not_found` |
| `DELETE` | `/v1/flights/:id/live-activity?device_id=…` | | `204` |

## Flight phase

The Worker (`worker/src/phase.ts`) and Core (`FlightPhase`) compute the phase
from a `FlightStatus` and the current time, checking these rules in order:

1. `cancelled` → `cancelled`
2. `diverted` → `diverted`
3. `in.actual` → `arrived`
4. `on.actual` → `landed`
5. `off.actual` → `enRoute`
6. `out.actual` → `taxiing`
7. `now >= departure − 40 min` → `boarding`, where departure is
   `out.estimated ?? out.scheduled`
8. otherwise → `scheduled`

## Adaptive polling

The poller sets `next_poll_at` from this decision.

Resolved flights, with `departure = out.actual ?? out.estimated ?? out.scheduled`:

1. `cancelled` → archive.
2. If there is an arrival (`in.actual ?? on.actual`): archive at or after
   arrival + 30 min. Before that, poll every 5 min.
3. If `now >= in.scheduled + 12 h` and nothing has arrived → archive.
4. More than 24 h before departure: poll after `min(6 h, departure − 24 h − now)`.
5. 3 h to 24 h before departure: poll after `min(30 min, departure − 3 h − now)`.
6. Less than 3 h before departure, up to arrival: poll every 5 min.
   `include_inbound` is true when `inbound_fa_flight_id` is set and the
   inbound leg has no `in.actual`.

Unresolved flights (`status == null`), with `day = flight_date at 00:00Z`:

1. `now >= day + 48 h` → archive.
2. `day − now > 48 h` → poll after 6 h.
3. Otherwise → poll after 30 min.

The test vectors are in `fixtures/schedule-cases.json`.

## Push payloads

Alerts use `apns-push-type: alert` and `apns-topic: com.scowalt.skyline`.

```json
{ "aps": { "alert": { "title": "UA123 gate change", "body": "Now departing from gate F14 (was F12)." }, "sound": "default", "thread-id": "flt_3k9x2m" }, "flight_id": "flt_3k9x2m", "kind": "gate_change" }
```

`kind` is one of `gate_change`, `terminal_change`, `delay`, `inbound_delay`,
`check_in`, `boarding`, `landed`, `cancelled`, `diverted`.

Live Activity pushes use `apns-push-type: liveactivity` and
`apns-topic: com.scowalt.skyline.push-type.liveactivity`. `content-state` is
`FlightActivityContent`. Its keys are camelCase because ActivityKit decodes
them with Swift's default `Codable`. Times are Unix seconds, so ActivityKit's
default `Date` strategy never applies.

```json
{
  "aps": {
    "timestamp": 1796152200,
    "event": "update",
    "content-state": FlightActivityContent,
    "stale-date": 1796155800
  }
}
```

A push-to-start sends `"event": "start"`, `"attributes-type": "FlightActivityAttributes"`,
`"attributes": {"flightID": "flt_3k9x2m", "ident": "UA123", "originCode": "SFO", "destinationCode": "EWR"}`,
and an `alert`. Ending sends `"event": "end"` and `"dismissal-date"`.

The `FlightActivityContent` test vector is in `fixtures/live-activity-content.json`.
`departure` is `out.actual ?? out.estimated ?? out.scheduled` and `arrival` is
`in.actual ?? in.estimated ?? in.scheduled`. `progress` is
`progress_percent / 100`, clamped to the range 0 to 1.
