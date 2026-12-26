# SmartTube (tvOS fork) — agent guide

A personal fork of [milika/SmartTubeIOS](https://github.com/milika/SmartTubeIOS), a native
Swift/SwiftUI YouTube client. **This fork ships one app: Apple TV (tvOS 17+).** Since 2026-12-24
the iOS/Catalyst app, Share and Safari extensions, Download widget and iOS UI tests are gone.
It focuses on a family living-room TV: several Google accounts with a "Who's watching?" picker,
Family Link child accounts, a cleaner Home feed and Siri Remote focus behaviour.

Layout: package `SmartTubeIOS/` (targets `SmartTubeIOSCore` = Foundation-only models/API/stores,
`SmartTubeIOS` = SwiftUI views, view models, services) + Xcode project `SmartTubeApp/`
(tvOS app `Smart Tube`, entry point `SmartTubeApp/Smart Tube/Smart_TubeApp.swift`, and
`SmartTubeTVUITests` in `SmartTubeApp/UITests/`).
Architecture: docs/architecture.md · Glossary: CONTEXT.md · Decisions: docs/adr/ ·
Docs index: docs/README.md · Known bugs: docs/known-issues.md

## Upstream and the shared package
- The package still has upstream's iOS/macOS code and `#if os(iOS)`/`os(macOS)` branches.
  **Keep them** so merges from `origin` (upstream) stay clean. Don't delete or refactor them
  unless asked, and don't spend effort on iOS/macOS UI. Build and verify for tvOS only.
- On tvOS, videos play through the **AVPlayer path** (`PlayerView` + `PlaybackViewModel`). The
  TOS/IFrame player (ADR-0006/0007) and the Share/Safari/Siri deep links are iOS/macOS only.
- Remotes: `fork` = rjmazzeo/SmartTubeIOS (push here, branch `master`; there is no `main`),
  `origin` = upstream (fetch only, never push).
- No CI or CD. Nothing runs on GitHub, and there's no TestFlight or App Store release. `just ci`
  is the local check you run before committing. Builds go to the Apple TV from Xcode
  (docs/how-to/release.md).

## Commands (always via `just`; run `just` to list)
- `just ci` — secrets check + doc links + format check + lint + unit tests. Run before committing.
- `just build` — tvOS simulator build, no signing needed.
- `just test-unit` / `just test-unit-filter <Name>` — Swift Testing package tests on the Mac (no simulator).
- `just test-ui` / `just test-ui-one <id>` — tvOS UI tests (signed-in Apple TV simulator for live
  suites; 3 workers max, see docs/how-to/run-tests.md).
- `just format` — swift-format in place. `just lint` — SwiftLint against the committed baseline.

## Rules that differ from defaults
- Swift 6 strict concurrency everywhere. View models are `@MainActor @Observable`. No `ObservableObject`, `@Published`, Combine, `DispatchQueue`, completion handlers in new code.
- `SmartTubeIOSCore` must stay Foundation-only (no SwiftUI/UIKit/AVFoundation/WebKit). Put platform code in `SmartTubeIOS`.
- One definition per constant/identifier/threshold. Accessibility identifiers come from `AccessibilityID`; SF Symbols from `AppSymbol`; playback timeouts from `PlaybackTuning`.
- Wrap UIKit-only API in `#if os(iOS)`; provide AppKit/tvOS branches. Never nest `NavigationStack`s.
- Never hand-edit `project.pbxproj` (a hook blocks it). New Swift files under synchronized folders are picked up automatically; UI-test files must be added in Xcode.
- Tests: Swift Testing for unit tests; no `Task.sleep`, no live network, fakes at protocol seams. UI tests use `AccessibilityID` and `waitForExistence`, never `sleep`.
- Logging via `os.Logger` (subsystem `AppSubsystem`), never `print`.
- Commits: Conventional Commits, **no task IDs** (they came from upstream's private tracker; this
  fork has none), e.g. `fix(player): keep the screensaver off while a video plays`.
- Found a bug that's out of scope but looks fixable? Add it to docs/known-issues.md (how it was
  found, suspected cause) in the same commit, and delete the entry when the fix lands.

## Accounts, profiles and children
Read docs/architecture.md#accounts-and-profiles and the plan
(docs/superpowers/plans/2026-12-23-multi-account-profiles.md) before touching auth or storage.
- Every user-data store is per profile. A new store needs `activate(_ storage: ProfileStorage)`,
  a call from `ProfileSwitcher`, its key in `ProfileStorage.userDataKeys`, and an isolation test
  in `StoreProfileSwitchTests`. Async auth work checks `isActive(manager)` before writing.
- Child (Family Link) profiles **fail closed**: YouTube must approve each video for the account
  (`PlaybackViewModel+ChildCheck.swift`), and a child profile must never fall back to an
  unauthenticated request. There is no app-side PIN. Kid profiles reached through a parent's
  token don't work (Phase 9 spike), so sign the child in with their own account.

## Gotchas
- The Simulator cannot decode VP9/AV1 and cannot run PiP; assert stream *selection* in tests, not decoding.
- Authenticated InnerTube calls use the TVHTML5 client on youtubei.googleapis.com with a Bearer token and no API key; the WEB client rejects Bearer tokens. Never call `/oauth2/v3/userinfo` for account info (the TV OAuth client isn't Data-API-v3-enabled) — use `account/accounts` with the TVHTML5 context instead.
- YouTube now returns cipher-protected URLs (and no HLS) to the iOS, TV and Android clients. So on tvOS, playback starts with the (anonymous) visionOS client (`PlaybackViewModel+VisionOSFirst.swift`), which still returns plain HLS, and feed prefetching skips the player request. Anything else drops into `exhaustiveRetry`. Plan for authenticated playback: docs/superpowers/plans/2026-12-26-tvos-authenticated-playback.md.
- TVHTML5 puts the "YouTube featured" badge on the *shelf header*, not on tiles; match badge styles, not localized text.
- Embed errors: never guess error 153; report the parsed code or `-1`/`-2`.
- Playback fallback code (`PlaybackViewModel+Fallback.swift`) is frozen: don't add branches there. Add a `StreamSource` instead (ADR-0005).
- Drive per-playback side effects from `isPlaying`'s `didSet`, not from individual start sites. Fallbacks, quality switches and autoplay bypass those sites (that's how the screensaver bug happened).
- Apple TV apps stay resident for days. Anything loaded once (feeds, blocklists) needs a refresh on `scenePhase == .active` or a staleness check (`FeedFreshness`).
- Firebase is optional. `GoogleService-Info.plist` is gitignored, and the app only calls `FirebaseApp.configure()` when `CrashlyticsLogger.hasFirebaseConfig`.
- Downloads are compiled out: the tvOS target doesn't define `ENABLE_DOWNLOADS`.
- Run unit tests serially (`just test-unit`, `swift test --no-parallel`): suites share `NotificationCenter`, `UserDefaults` and Keychain state, so parallel runs fail at random.
- The 16 GB build Mac stalls with > 3 parallel simulator clones; `just` hardcodes 3.

### tvOS SwiftUI / focus
- tvOS 27.2: a navigation-link-style `Picker` inside a `Form` blanks the whole screen and never
  recovers. Use `.pickerStyle(.menu)` in tvOS Forms.
- `defaultFocus` isn't always honoured when focus enters from another row (the engine picks the
  nearest card). Redirect focus explicitly (see `BrowseView.cardFocusChanged`).
- Don't put a row that scales on focus inside a horizontal `ScrollView`: programmatic scrolls stop
  working after the resize. Feed rows position cards with a computed offset instead.
- Lazy stacks discard rows that scroll away, so keep per-row state (such as the remembered
  card) in the parent, not in `@State` on the row. Duplicate IDs break ID-keyed focus bindings,
  so de-duplicate rows.
- Pushing a view while a context menu is still dismissing loses focus to the tab bar; the pushed
  view must pull focus in itself (`ChannelView`).
- Tab bar items take only an `Image`, so remote pictures (account avatar) are downloaded and
  cropped by hand. `AsyncImage` won't work there.

### UI-test launch arguments
`--uitesting-signed-in`, `--uitesting-fake-accounts=N` (in-memory accounts, never persisted),
`--uitesting-profile-picker` (opt into "Who's watching?"), `--uitesting-reset-settings`,
`--uitesting-show-controls`, `--uitesting-deeplink-video=<id>`. Grep `--uitesting-` for the rest.
Live suites skip, rather than fail, when the simulator isn't signed in.

## Where things are
- Playback: docs/architecture.md#playback · Tests: docs/how-to/run-tests.md · Device logs: docs/how-to/device-logs.md
- Installing on the Apple TV: docs/how-to/release.md · Testing accounts: docs/how-to/test-multiple-accounts.md
- Machine-specific values (simulator names, device IDs, test accounts): CLAUDE.local.md (gitignored)
