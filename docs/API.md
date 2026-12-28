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

## Native error reports

The iPhone app and widget use the public Worker while away from home. Like other
`/v1` routes, `POST /v1/native-errors` accepts the existing shared bearer token.
The token identifies Skyline clients as a group. Revoking one client requires
rotating the token for all clients. This route cannot read or write flight data.

Send `application/json` with exactly the fields in [this example](../fixtures/native-error.json),
at most 256 bytes. `platform` is `ios`. `build` is the app's `CFBundleVersion`,
one to three dot-separated numbers with up to 12 digits in the first and 10 in
each of the others. The [accepted codes](../worker/src/nativeErrors.ts) select
fixed messages. An invalid report returns `400 invalid_request`.

`204` acknowledges receipt, not delivery. The app and Worker each suppress repeats
of a code for 15 minutes in memory, per process or Worker instance. The Worker sends
no request details to PostHog and skips delivery if error tracking is off.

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
arrival. Airlines publish scheduled gate times only, so the scheduled `off` is
the scheduled `out` plus the planned taxi-out time (15 minutes when the airline
gives none), and the scheduled `on` is the scheduled `in` minus the taxi-in time
(10 minutes).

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

`code` is IATA when known, else ICAO. Coordinates and timezones come from the
bundled [mwgg/Airports](https://github.com/mwgg/Airports) table. `baggage_claim` is only set on the
destination.

### `AircraftPosition`

```json
{
  "latitude": 39.1, "longitude": -104.2,
  "altitude_ft": 36000, "groundspeed_kts": 452, "heading": 92,
  "timestamp": "2026-12-01T19:10:00Z"
}
```

`altitude_ft`, `groundspeed_kts`, and `heading` are whole-number integers (or `null` when unavailable).

### `FlightStatus`

```json
{
  "fa_flight_id": "UA123:2026-12-01:SFO:EWR",
  "ident": "UA123",
  "ident_icao": "UAL123",
  "airline_iata": "UA",
  "flight_number": "123",
  "aircraft_type": "Boeing 737 MAX 9",
  "registration": "N37522",
  "status_text": "Scheduled",
  "cancelled": false,
  "diverted": false,
  "progress_percent": 0,
  "inbound_fa_flight_id": "UA456:2026-12-01:DEN:SFO",
  "schedule_only": false,
  "origin": Endpoint,
  "destination": Endpoint,
  "times": FlightTimes,
  "boarding_time": "2026-12-01T17:20:00Z",
  "position": AircraftPosition | null
}
```

`fa_flight_id` keeps its old name but now holds Skyline's flight key:
airline, number, origin date, origin and destination. The origin can be empty
when the airline doesn't say where an inbound flight starts
(`AA95:2026-11-24::JFK`). `schedule_only` is `true` for a tracked United
flight more than two days out, which United's status service won't answer
yet. Its times, terminals and aircraft come from United's booking search for
the flight's route, and gates, estimates and status stay empty until the
status service takes over. It is also `true` for a Southwest flight that
Flightradar24 doesn't list yet (about a week out). Its times and aircraft come
from southwest.com's schedule for the route the flight number flies on the days
Flightradar24 lists. `registration` is `null` for American (which
publishes a fleet number instead) and for Delta flights fetched from Delta's
own status page rather than FlightStats. `position` comes
from adsb.lol while the flight is airborne, and then `progress_percent` is
how far along the great-circle route that position is. Without a position,
`progress_percent` is the time since takeoff over the time to the expected
landing: the airline's runway estimate, else the scheduled landing moved by
as much as the gate arrival estimate moved.

`boarding_time` is when the airline says boarding starts: American's
`estimatedBoardingTime` (else `scheduledBoardingTime`) and United's
`GmtEstimatedBoardStartDateTime`. Both publish it only on the day of the
flight, and neither Delta nor Southwest supplies it, so it is often `null`. Wherever Skyline needs a
boarding start, it uses `boarding_time`, or 40 minutes before
`out.estimated ?? out.scheduled` when that is `null`, and the app marks that
fallback as approximate. Statuses stored before this field existed read as
`null`.

It is an estimate, not a report that boarding began. United moves its estimate
only when it moves the departure estimate, and neither airline's feed says when
boarding actually starts, so the app never says it has.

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
  "moved_from": [{ "ident": "UA1659", "flight_date": "2026-12-04" }],
  "created_at": "2026-11-20T03:12:00Z",
  "updated_at": "2026-12-01T17:55:00Z"
}
```

`ident` is normalized: uppercase with no spaces (`"ua 123"` becomes `"UA123"`).
`flight_date` is the local departure date at the origin. `status` is `null`
until the airline resolves the flight. `archived` means polling stopped. It does
not mean the flight is hidden. `moved_from` lists the flights this one was moved
from with `PATCH`, oldest first; it is `[]` for a flight never moved.

## Endpoints

| Method | Path | Body | Response |
| --- | --- | --- | --- |
| `GET` | `/health` | | `200 {"ok":true,"service":"skyline-worker"}` (no auth) |
| `GET` | `/v1/flights` | | `200 {"flights":[TrackedFlight]}`: every non-archived flight, plus archived flights whose departure was within the last 48 hours, sorted by departure ascending |
| `POST` | `/v1/flights` | `{ident, date, source, fa_flight_id?, confirmation_code?, seat?, notes?, force?}` | `201 {"flight":TrackedFlight}` when created, `200` when the same `(ident, date)` or `fa_flight_id` already exists (non-null optional fields are merged in, an empty `seat` clears the stored one, and a changed `seat` updates the flight's running Live Activity). `400 invalid_request`. `404 flight_not_found` when the airline has no match, `422 unsupported_airline` for airlines other than United, American, Delta and Southwest, and `502 upstream_unavailable` when the airline or the relay did not answer; with `force` neither 422 nor 502 is returned. With `force`, the flight is stored unresolved and the poller keeps trying. |
| `GET` | `/v1/flights/search?ident=UA123&date=2026-12-01` | | `200 {"matches":[FlightStatus]}`, never persisted |
| `PATCH` | `/v1/flights/:id` | `{ident, date, fa_flight_id?, force?}` | `200 {"flight":TrackedFlight}`: moves the tracked flight to another flight, as after a rebooking. The ID, source, confirmation code and notes stay; `seat` becomes `null`, because it was on the old flight, and the old `(ident, date)` is appended to `moved_from`. Sent alerts are cleared, and any Live Activity for the old flight gets an `end` push and its token is dropped, so the start window opens a new one. Moving to the flight it already tracks fetches it from the airline now, as one poll would, with the same alerts and Live Activity updates, and keeps everything else. `404 not_found` for an unknown ID, `409 already_tracked` when another tracked flight is the target, and the same `404 flight_not_found`, `422`, `502` and `force` rules as `POST`. |
| `POST` | `/v1/flights/:id/refresh` | | `200 {"flight":TrackedFlight}`: fetches the tracked flight from the airline now (same alerts and Live Activity updates as one poll) without moving it. `404 not_found` for an unknown ID, `502 upstream_unavailable` when the airline or relay does not answer. |
| `DELETE` | `/v1/flights/:id` | | `204`, or `404 not_found` |
| `POST` | `/v1/devices` | `{device_id, apns_token, live_activity_start_token?, environment}` | `204`. `environment` is `"sandbox"` or `"production"`. |
| `POST` | `/v1/flights/:id/live-activity` | `{device_id, push_token}` | `204`, or `404 not_found` |
| `DELETE` | `/v1/flights/:id/live-activity?device_id=…` | | `204` |
| `GET` | `/v1/relay/requests?wait=20` | | `200 {"requests":[{key, airline, flight_number, date, origin, destination}], "fetches":[{url}]}`. `fetches` are adsb.lol URLs the Worker is waiting on, requested within the last minute. Long-polls up to `wait` seconds (20 at most) and records the relay as alive. Only the relay calls this. |
| `POST` | `/v1/relay/results` | `{results?:[{key, status, body}], fetches?:[{url, status, body}]}` | `204`, or `400 invalid_request`. `body` is the raw response text from the airline or adsb.lol. |

## Flight phase

The Worker (`worker/src/phase.ts`) and Core (`FlightPhase`) compute the phase
from a `FlightStatus` and the current time, checking these rules in order:

1. `cancelled` → `cancelled`
2. `diverted` → `diverted`
3. `in.actual` → `arrived`
4. `on.actual` → `landed`, or `arrived` from `presumed_in`, an hour after the
   later of `on.actual` and `in.estimated ?? in.scheduled`, for a flight whose
   airline never reports `in.actual`
5. `off.actual` → `enRoute`
6. `out.actual` → `taxiing`
7. `now >=` the boarding start → `boarding`: `boarding_time`, or
   `out.estimated ?? out.scheduled` minus 40 minutes when it is `null`
8. otherwise → `scheduled`

Phase `boarding` means that boarding is due. The app shows "Boarding delayed"
instead while the inbound flight is known and has not landed.

## Adaptive polling

The poller sets `next_poll_at` from this decision.

Resolved flights, with `departure = out.actual ?? out.estimated ?? out.scheduled`:

1. `cancelled` → archive.
2. If there is an `in.actual`: archive at or after `in.actual` + 30 min. If
   there is only an `on.actual`: archive at or after `presumed_in` (see
   [Flight phase](#flight-phase)). Before that, poll every 5 min.
3. If `now >= in.scheduled + 12 h` and nothing has arrived → archive.
4. More than 72 h before departure: poll after `min(6 h, departure − 72 h − now)`.
   24 h to 72 h before departure: poll after `min(1 h, departure − 24 h − now)`,
   so a newly posted gate is seen within the hour.
5. 3 h to 24 h before departure: poll after `min(30 min, departure − 3 h − now)`.
6. Less than 3 h before departure, up to arrival: poll every 5 min.

In steps 5 and 6, `include_inbound` is true when `inbound_fa_flight_id` is set
and the inbound leg has no `in.actual`. Elsewhere it is false.

Unresolved flights (`status == null`), with `day = flight_date at 00:00Z`:

1. `now >= day + 48 h` → archive.
2. `day − now > 48 h` → poll after 6 h.
3. Otherwise → poll after 30 min.

The test vectors are in `fixtures/schedule-cases.json`.

## Push payloads

Alerts use `apns-push-type: alert` and `apns-topic: com.scowalt.skyline`.

```json
{ "aps": { "alert": { "title": "UA123 terminal change", "body": "Now departing from terminal 1 (was 3)." }, "sound": "default", "thread-id": "flt_3k9x2m" }, "flight_id": "flt_3k9x2m", "kind": "terminal_change" }
```

`kind` is one of `terminal_change`, `delay`, `inbound_delay`, `check_in`,
`boarding`, `landed`, `cancelled`, `diverted`. A `cancelled` alert
also sets `aps.category` to `FLIGHT_CANCELLED`, whose "Move to Another Flight"
action opens the flight with its move sheet up.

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
`progress_percent / 100`, clamped to the range 0 to 1. `airlineBoarding` is
`boarding_time` in Unix seconds, or `null`; content without the key reads as
`null`. `seat` is the tracked flight's `seat`, or `null`, with the same rule.

`inbound` is `{"phase": FlightPhase, "arrival": UnixSeconds}` for the plane
flying in to operate the flight: its phase and its gate arrival
(`in.actual ?? in.estimated ?? in.scheduled`). It is set only while the flight
is `scheduled` or `boarding` and the inbound flight is known, and is `null`
otherwise; content without the key reads as `null`. The vector with an inbound
plane is in `fixtures/live-activity-inbound.json`.
