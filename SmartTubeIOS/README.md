# SmartTubeIOS package

The shared Swift package behind the tvOS app in `SmartTubeApp/`. This fork only ships the
Apple TV app, but the package keeps upstream's iOS and macOS code (`#if os(iOS)` /
`os(macOS)` branches) so upstream changes merge cleanly. See [../AGENTS.md](../AGENTS.md).

## Targets

| Target | What's in it | Rule |
|---|---|---|
| `SmartTubeIOSCore` | Models, InnerTube API (`InnerTubeAPI+*.swift`), stores, feed and Home view models, account and profile primitives | Foundation only — no SwiftUI, UIKit, AVFoundation or WebKit |
| `SmartTubeIOS` | SwiftUI views, the playback view models, auth, BotGuard, stream extraction, player features | Platform code lives here |

Tests are in `Tests/SmartTubeIOSTests` (Swift Testing) and run on the Mac:

```bash
just test-unit                      # from the repo root; serial, like swift test --no-parallel
just test-unit-filter HLSManifestParserTests
```

Run them serially: suites share `NotificationCenter`, `UserDefaults` and Keychain state.

## Where to read next

- [docs/architecture.md](../docs/architecture.md): module map, playback on tvOS, accounts and profiles
- [CONTEXT.md](../CONTEXT.md): glossary (feed, shelf, stream source, profile, …)

## Notes

- The InnerTube API is **unofficial** and changes without notice. Stream URLs from the player
  endpoint expire.
- Sign-in uses the YouTube TV device-code flow; tokens are kept per account in the Keychain.
