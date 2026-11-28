# Skyline

A personal native iPhone flight tracker (Swift 6, SwiftUI, WidgetKit, ActivityKit) backed by Cloudflare Workers + D1 and FlightAware AeroAPI.

See [docs/SPEC.md](docs/SPEC.md) for the v1 requirements and architecture.

## Layout

| Path | Contents |
| --- | --- |
| `Core/` | `SkylineCore`: domain models, flight state machine, DTOs. Builds and tests on Linux and macOS. |
| `Sources/SkylineKit/` | Backend API client, Keychain, App Group snapshot store, push token registration. |
| `Sources/Skyline/` | The SwiftUI iOS app. |
| `Sources/SkylineWidget/` | WidgetKit widgets and ActivityKit Live Activities. |
| `Support/` | Info.plist and entitlement files. |
| `worker/` | Cloudflare Worker (TypeScript) + D1 schema, AeroAPI poller, APNs sender, ScoBot REST API. |

## Build and test

```sh
swift test --package-path Core
xtool dev build --triple arm64-apple-ios-simulator
```

Worker:

```sh
cd worker && npm install && npm run typecheck
```
