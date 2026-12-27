# Skyline

A personal native iPhone flight tracker (Swift 6, SwiftUI, WidgetKit, ActivityKit) backed by Cloudflare Workers + D1. Flight data comes from airline status pages, FlightStats, Flightradar24 and adsb.lol.

See [docs/SPEC.md](docs/SPEC.md) for the v1 requirements and architecture.

## Layout

| Path | Contents |
| --- | --- |
| `Core/` | `SkylineCore`: domain models, flight state machine, DTOs. Builds and tests on Linux and macOS. |
| `Sources/SkylineKit/` | Backend API client, Keychain, App Group snapshot store, push token registration. |
| `Sources/Skyline/` | The SwiftUI iOS app. |
| `Sources/SkylineWidget/` | WidgetKit widgets and ActivityKit Live Activities. |
| `Support/` | Info.plist and entitlement files. |
| `worker/` | Cloudflare Worker (TypeScript) + D1 schema, airline-status poller, APNs sender, ScoBot REST API, and the relay that fetches airline pages from a residential IP. |

## Build and test

```sh
swift test --package-path Core
xtool dev build --triple arm64-apple-ios-simulator
cd worker && bun install && bun run typecheck && bun test
```

`docs/API.md` is the contract between the app and the Worker. Both test suites
load the vectors in `fixtures/`.

On an Apple silicon Mac with Xcode 27, run `scripts/test-native-errors` to replay
pending edit, registration, and decode failures. It creates a disposable iPhone
simulator, uses a fake server, and intercepts requests before they leave the app.

## Simulator

`scripts/sim` builds on Linux and runs the app in a simulator on a Mac over SSH
(`SKYLINE_SIM_HOST`, default `minith`; empty runs locally).

```sh
scripts/sim run -demo
scripts/sim launch -demo -open flt_demo_ua431
scripts/sim screenshot shot.png
scripts/sim smoke
scripts/sim shutdown
```

Run `scripts/sim shutdown` when you finish with the simulator. Each booted
simulator runs over 150 processes on the Mac, and a few left running use
up the per-user process limit on minith, which then refuses every SSH command.

`-demo` shows four sample flights: one in flight, one boarding soon with a late
inbound aircraft and United's boarding time (with a simulated user location in
SFO Terminal 3 to exercise live airport wayfinding), one tomorrow that shows the
approximate 40-minute boarding time, and one that just landed. `-open <flight id>`
opens a flight's detail screen. `-demo -offline` fails every request as if the
phone had no network, to try the offline banner and adding a flight offline.
`install` removes `aps-environment` from the app and every extension before
installing, because the simulator refuses to launch an ad hoc build that has it.
xtool 1.24 signs each extension with the app's entitlements, so the widget has it
too.

## Connecting the app

Deploy the Worker (see `worker/README.md`), then open Settings in the app and
enter the Worker URL and `SKYLINE_API_TOKEN`. Skyline keeps both in the Keychain.

## Importing from Flighty

Export your flights from Flighty as CSV, then run
`scripts/import-flighty <export.csv>` (`--dry-run` to preview). It adds every
upcoming flight with its seat and confirmation code, skips flights that have
landed and airlines Skyline can't read, and is safe to rerun. Skyline reads United,
American and Delta. United only lists
flights a few days ahead, so later United flights are stored by route and
resolve when the airline lists them.

## Releasing

`scripts/appstore signing` registers the App IDs (App Groups, plus Push
Notifications for the app) and writes signing files. Every push to
`main` releases through GitHub Actions: `deploy-worker.yml` deploys the Worker
when `worker/` changes, and `testflight.yml` builds, signs with
`aps-environment` set to `production`, and uploads a TestFlight build when the
app changes. Never deploy from a workstation.
