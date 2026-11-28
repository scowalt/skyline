# Skyline Worker

The Cloudflare Worker behind Skyline. It stores tracked flights in D1, polls
FlightAware AeroAPI on a five-minute cron, and sends alerts and Live Activity
updates over APNs. The REST contract is in [`../docs/API.md`](../docs/API.md).

## Develop

```bash
bun install
bun run typecheck
bun test
```

The tests run the router and the cron poller against an in-memory SQLite
database that applies `migrations/*.sql`, with fake AeroAPI and APNs servers.

## Deploy

1. Create the database, then copy the `database_id` it prints into
   `wrangler.toml` in place of `REPLACE_WITH_D1_DATABASE_ID`:

   ```bash
   bunx wrangler d1 create skyline
   ```

2. Set the secrets. Each command prompts for the value.

   ```bash
   bunx wrangler secret put SKYLINE_API_TOKEN
   bunx wrangler secret put FLIGHTAWARE_API_KEY
   bunx wrangler secret put APNS_KEY_ID
   bunx wrangler secret put APNS_TEAM_ID
   bunx wrangler secret put APNS_PRIVATE_KEY
   ```

   | Secret | Value |
   | --- | --- |
   | `SKYLINE_API_TOKEN` | Any long random string, for example from `openssl rand -hex 32`. The app and ScoBot send it as a bearer token. |
   | `FLIGHTAWARE_API_KEY` | An AeroAPI key from flightaware.com/aeroapi/portal. |
   | `APNS_KEY_ID` | The 10-character Key ID of an APNs auth key (`.p8`) from the Apple Developer portal. |
   | `APNS_TEAM_ID` | The 10-character Apple Developer Team ID. |
   | `APNS_PRIVATE_KEY` | The full contents of the `.p8` file, including the `BEGIN` and `END` lines. Pipe it in with `bunx wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXXXXXXXX.p8`. |

   Without all three APNs secrets the Worker still tracks flights and records
   alerts, but sends no pushes. `APNS_BUNDLE_ID` is a plain variable in
   `wrangler.toml` and defaults to `com.scowalt.skyline`.

3. Apply the migrations to the remote database:

   ```bash
   bun run db:migrate:remote
   ```

4. Deploy:

   ```bash
   bun run deploy
   ```

5. Check it answers:

   ```bash
   curl https://skyline-worker.<your-subdomain>.workers.dev/health
   ```

## Add a flight from ScoBot

ScoBot adds flights with the same endpoint the app uses. `source` records who
added it. A second call for the same flight returns `200` with the existing
flight and merges any new `seat`, `confirmation_code` or `notes`.

```bash
curl -X POST "https://skyline-worker.<your-subdomain>.workers.dev/v1/flights" \
  -H "Authorization: Bearer $SKYLINE_API_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"ident":"UA123","date":"2026-12-01","source":"scobot","confirmation_code":"ABC123","seat":"12A"}'
```

`date` is the local departure date at the origin airport. The Worker answers
`201` with the new flight, `404 flight_not_found` when FlightAware has no
matching flight, or `400 invalid_request`. Send `"force": true` to store a
flight FlightAware does not know yet; the poller keeps looking for it.
