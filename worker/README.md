# Skyline Worker

The Cloudflare Worker behind Skyline. It stores tracked flights in D1, polls
airline flight status on a five-minute cron, and sends alerts and Live Activity
updates over APNs. The REST contract is in [`../docs/API.md`](../docs/API.md).

## Where flight data comes from

Flight status comes from Flightradar24, FlightStats, united.com, aa.com and delta.com.
Airline bot protection blocks Cloudflare's network, so a small relay
([`relay/relay.ts`](relay/relay.ts)) runs on a machine with a residential IP.
The relay long-polls `GET /v1/relay/requests`, fetches each requested flight
with curl and browser headers, and posts the raw response to
`POST /v1/relay/results`. The Worker queues requests in the `airline_fetches`
table, waits up to 20 seconds for the answer, and parses it itself. Answers
are reused for 60 seconds. If the relay has not polled for three minutes, the
Worker stops waiting and returns `502 upstream_unavailable` straight away.

For Delta flights within FlightStats's live window (roughly two days back
through two days ahead), the relay reads FlightStats's JSON flight-tracker API
over plain curl (`other-days` + per-leg detail). For Delta flights further out,
it falls back to one attempt on Delta's status page in `stealthfox` (Camoufox)
with a fresh profile ([`relay/delta.py`](relay/delta.py)), serialized and spaced
60 seconds apart.

United's status service only answers from today through two days ahead. For
a tracked United flight further out, the Worker asks the relay for the
schedule on that flight's route, and the relay reads it from United's booking
search in `stealthfox` ([`relay/united_schedule.py`](relay/united_schedule.py)).
Schedules are reused for six hours. Browser requests run one at a time.

Live positions come from adsb.lol, by registration (United, Delta and Southwest when known) or
callsign (American, Delta and Southwest). adsb.lol refuses Cloudflare's network, so the Worker
queues those URLs in `url_fetches`, waits up to 10 seconds, and reuses an answer for
30. Pre-departure Delta flights (and any other pre-departure flight with a tail
registration whose airline feed omits an inbound leg) also queue Flightradar24 tail
history lookups (`api.flightradar24.com/common/v1/flight/list.json?`) in `url_fetches`,
reused for five minutes, to resolve the inbound leg. The relay only fetches URLs from
`api.adsb.lol` and that Flightradar24 flight list endpoint. While a flight is airborne
its `progress_percent` is the aircraft's share of the great-circle route, from that
position. Airport names, coordinates and timezones are bundled in
`src/airportData.ts`; `bun scripts/generate-airports.ts` regenerates it from
[mwgg/Airports](https://github.com/mwgg/Airports).

For Southwest (WN or SWA), the relay reads the Flightradar24 flight list.
The Worker matches the number and local departure date, and reuses the list
for 60 seconds. It treats actual times as takeoff and touchdown, and puts the
gate arrival 10 minutes after the actual or estimated touchdown. This feed
does not supply gate assignments. The list covers about a week ahead. For a
later date, the Worker takes the routes the flight number flies on the days
the list shows, and the relay reads each route's schedule for that date from
southwest.com's flight-status page in `stealthfox`
([`relay/southwest_schedule.py`](relay/southwest_schedule.py)). Schedules are
reused for six hours. Once the list shows the date, its data replaces the
schedule.

## Develop

```bash
bun install
bun run typecheck
bun test
```

The tests run the router and the cron poller against an in-memory SQLite
database that applies `migrations/*.sql`, with a fake relay, adsb.lol and APNs.

## Deploy

1. Create the database, then copy the `database_id` it prints into
   `wrangler.toml` in place of `REPLACE_WITH_D1_DATABASE_ID`:

   ```bash
   bunx wrangler d1 create skyline
   ```

2. Set the secrets. Each command prompts for the value.

   ```bash
   bunx wrangler secret put SKYLINE_API_TOKEN
   bunx wrangler secret put APNS_KEY_ID
   bunx wrangler secret put APNS_TEAM_ID
   bunx wrangler secret put APNS_PRIVATE_KEY
   ```

   | Secret | Value |
   | --- | --- |
   | `SKYLINE_API_TOKEN` | Any long random string, for example from `openssl rand -hex 32`. The app and ScoBot send it as a bearer token. |
   | `APNS_KEY_ID` | The 10-character Key ID of an APNs auth key (`.p8`) from the Apple Developer portal. |
   | `APNS_TEAM_ID` | The 10-character Apple Developer Team ID. |
   | `APNS_PRIVATE_KEY` | The full contents of the `.p8` file, including the `BEGIN` and `END` lines. Pipe it in with `bunx wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXXXXXXXX.p8`. |

   Without all three APNs secrets the Worker still tracks flights and records
   alerts, but sends no pushes. The alerting secrets in
   [Alerting](#alerting) are optional too. `APNS_BUNDLE_ID` is a plain variable in
   `wrangler.toml` and defaults to `com.scowalt.skyline`.

3. Merge to `main`. `.github/workflows/deploy-worker.yml` applies the D1
   migrations, deploys and checks `/health`. `bun run deploy` refuses to run
   outside GitHub Actions.

4. Check it answers:

   ```bash
   curl https://skyline-worker.<your-subdomain>.workers.dev/health
   ```

5. Run the relay on a machine with a residential IP. On beegent it is the
   systemd user service `skyline-relay`, which runs
   `~/.local/share/skyline-relay/relay.ts` with `SKYLINE_API_TOKEN` from
   `~/.config/skyline/relay.env`:

   ```bash
   cp relay/relay.ts relay/reporting.ts relay/delta.py relay/united_schedule.py relay/southwest_schedule.py ~/.local/share/skyline-relay/
   systemctl --user restart skyline-relay
   journalctl --user -u skyline-relay -f
   ```

   To report relay poll and delivery failures, give the relay the same optional
   `ERROR_TRACKING_HOST` and `ERROR_TRACKING_KEY` as the Worker. It runs without them.
   `SKYLINE_WORKER_URL` overrides the Worker it polls. The unit's `PATH` must
   include `~/.local/bin` (for `stealthfox`) and `uv`, which `stealthfox` runs.

## Alerting

The Worker reports to Scott's alerts router at `ALERTS_URL`
(`https://alerts.scowalt.com`, set in `wrangler.toml`). Infisical project
`skyline`, environment `prod`, holds these Worker secrets:

| Secret | Use |
| --- | --- |
| `ERROR_TRACKING_HOST`, `ERROR_TRACKING_KEY` | PostHog error tracking. A request that fails with `500` or a cron tick that throws sends a `$exception` event with `$lib` `skyline-worker` to PostHog project 308110, which Skyline shares with Shipline and Steam Value. Its **Error issues to alerts router** destination raises each new issue as a P3 alert keyed `posthog:skyline:<issue id>`. |
| `ALERTS_HEARTBEAT_TOKEN` | The router token of source `skyline`. After each cron tick that finishes, the Worker posts heartbeat `skyline/poller` (every 15 minutes). When the relay has polled in the last three minutes, it also posts `skyline/relay` (every 30 minutes). A silent job raises `heartbeat:skyline/<job>` at P2 after its interval plus 10 minutes. |

The Worker also reports failed flight polls that it defers, flight lookups that
return `502`, and failed database checks for the relay heartbeat. The relay
reports failures getting work or delivering results, except for the Worker's own
`500` errors. These reports use fixed descriptions without flight or request
information, at most once per failure type per 15 minutes in each Worker isolate
or relay process. Ordinary polling retries and unsupported airlines stay quiet.

Without a secret, that report is off and the Worker runs as before. Set them
with the Cloudflare API or `bunx wrangler secret put <name>`.

[d1-backups](https://github.com/scowalt/d1-backups) exports the database at
07:00 UTC every day. D1 refuses every query while an export runs, with
`D1_ERROR: Currently processing a long-running export.` The Worker repeats a
refused query every 200 ms until the export ends
([`src/d1Export.ts`](src/d1Export.ts)), so the request or cron tick finishes
late instead of failing. After 5 seconds it gives up, and the failure is
reported like any other.

## Add a flight from ScoBot

ScoBot adds flights with the same endpoint the app uses. `source` records who
added it. A second call for the same flight returns `200` with the existing
flight and merges any new `seat`, `confirmation_code` or `notes`. An empty
`seat` clears the stored one.

```bash
curl -X POST "https://skyline-worker.<your-subdomain>.workers.dev/v1/flights" \
  -H "Authorization: Bearer $SKYLINE_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"ident":"UA123","date":"2026-12-01","source":"scobot","confirmation_code":"ABC123","seat":"12A"}'
```

`date` is the local departure date at the origin airport. The Worker answers
`201` with the new flight, `404 flight_not_found` when the airline has no
matching flight, `422 unsupported_airline`, `502 upstream_unavailable`, or
`400 invalid_request`. Send `"force": true` to store a flight the airline does
not know yet; the poller keeps looking for it.
