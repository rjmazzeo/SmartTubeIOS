# Architecture overview

> This fork ships only the tvOS app. The package still contains upstream's iOS/macOS code;
> this doc describes what runs on Apple TV and mentions the rest only where it shares code.
> Describe the system as it is, and update this doc in the same commit as the change.

## Containers

```mermaid
graph TD
    subgraph Apps["SmartTubeApp/ (Xcode project)"]
        TV["tvOS app 'Smart Tube'<br/>Smart Tube/Smart_TubeApp.swift"]
        UITests["SmartTubeTVUITests<br/>UITests/"]
    end
    subgraph Pkg["SmartTubeIOS/ (Swift package)"]
        UI["SmartTubeIOS<br/>Views, view models, services"]
        Core["SmartTubeIOSCore<br/>Models, InnerTube API, stores, feed view models"]
    end
    subgraph Ext["External systems"]
        InnerTube["InnerTube endpoints<br/>(youtubei.googleapis.com, www.youtube.com)"]
        SponsorBlock["SponsorBlock / DeArrow APIs"]
        Blocklist["AiSList channel blocklist"]
        Firebase["Firebase Crashlytics (optional)"]
        iCloudKVS["iCloud key-value store"]
        WebKit["WKWebView-hosted YouTube pages<br/>(BotGuard, n-descrambling, HLS extraction)"]
    end

    TV --> UI
    UITests -.->|launch arguments| TV
    UI --> Core
    Core --> InnerTube
    Core --> SponsorBlock
    Core --> Blocklist
    UI --> Firebase
    Core --> iCloudKVS
    UI --> WebKit
    WebKit --> InnerTube
```

Dependency direction: `SmartTubeIOSCore` must never import `SmartTubeIOS`, SwiftUI, UIKit,
AVFoundation or WebKit (declared in `Package.swift`, not enforced by the compiler). The app
depends on the package; the package never depends on the app.

## Modules

| Module / area | Directory | Notes |
|---|---|---|
| `SmartTubeIOSCore` | `SmartTubeIOS/Sources/SmartTubeIOSCore/` | InnerTube API (`InnerTubeAPI+*.swift`), models, stores, `BrowseViewModel`/`HomeViewModel`, profiles (`AccountRegistry`, `ProfileStorage`), `ChannelBlocklist`, `FeedFreshness` |
| `SmartTubeIOS` | `SmartTubeIOS/Sources/SmartTubeIOS/` | Views, `AuthService`, `SettingsStore`, player features |
| Root and tabs | `Views/RootView.swift` (`MainTVTabView`) | Top bar tabs, the account tab, "Who's watching?" at launch; rebuilt per account with `.id(auth.activeProfile)` |
| Feeds | `Views/Browse/BrowseView.swift`, `Views/Home/HomeView.swift` | tvOS rows: focused row pins to top and enlarges, cards placed with a computed offset, last-focused card remembered per row |
| Playback | `ViewModels/PlaybackViewModel*.swift`, `Views/Player/PlayerView*.swift` | The AVPlayer path — see below. `PlayerView+tvOS.swift` has the remote controls |
| Shorts | `Views/Player/ShortsPlayerView*.swift`, `ShortsEmbed*.swift` | |
| Stream resolution | `Services/YouTube*.swift`, `BotGuardWebViewRunner.swift`, `YTHLSProxyLoader.swift` | |
| Upstream-only | `TOSPlayer*`, `PlayerRouter.swift`, `Intents/`, `Widgets/`, `OrientationManager.swift` | iOS/macOS code kept for merges; not built into the tvOS app's behaviour |
| App target | `SmartTubeApp/Smart Tube/`, `SmartTubeApp/SmartTubeTVApp/Info.plist` | Composition root: creates `SettingsStore`, `AuthService`, `InnerTubeAPI`, `BrowseViewModel` after `ProfileBootstrap` |
| Tests | `SmartTubeIOS/Tests/`, `SmartTubeApp/UITests/` | Swift Testing on the Mac; XCUITest on the Apple TV simulator |
| Tooling | `justfile`, `scripts/`, `.claude/` | Local only; there is no hosted CI |

## Playback

On tvOS every video plays through AVPlayer. (Upstream's iOS default, the TOS/IFrame player,
ADR-0006, isn't used here.)

1. Selecting a card sets `selectedVideo` in `BrowseView`, which presents `PlayerView`
   full screen; `PlayerView.onAppear` calls `PlaybackViewModel.load` → `loadAsync`.
2. The resume point is resolved first: this device's saved position, else YouTube's
   `startTimeSeconds` from the TV tile, else watched-percentage × duration.
3. For a child profile, YouTube must approve the video for the account first
   (`PlaybackViewModel+ChildCheck.swift`); a refusal stops playback (fails closed).
4. On tvOS the stream comes from the visionOS client (`PlaybackViewModel+VisionOSFirst.swift`),
   played through `tryAllStreams` with the visionOS HLS policy (H.264, ≤1080p). It's an
   anonymous request: the account is used for tracking URLs and the child check, not for the
   stream. YouTube cipher-protects iOS/TV/Android client URLs, so tvOS no longer tries the iOS
   primary client, and feed prefetching skips the player request. If visionOS fails (other than
   an IP block), `exhaustiveRetry` (`PlaybackViewModel+Fallback.swift`) walks an ordered cascade
   of stream methods (`StreamMethodProbeSupport.knownMethods`, plus proxy-HLS, DASH composition,
   muxed, n-descrambled and embed paths). iOS/macOS still start with the iOS client. Plan for
   authenticated playback: docs/superpowers/plans/2026-12-26-tvos-authenticated-playback.md.
5. The cascade is frozen. New ways to get a stream are added as a `StreamSource` (ADR-0005),
   not as another branch.

Side effects that must happen for every playback (such as keeping the screensaver off with
`isIdleTimerDisabled`) hang off `isPlaying`'s `didSet`, because fallbacks, quality switches and autoplay
don't go through the original start sites. The tvOS bottom row has a captions button, which
picks the last-used caption language and then the device's languages; the full track list
is under More › Captions.

## Accounts and profiles

Several Google accounts can be signed in at once; each is a **profile** with its own session and
local data (ADR-0010, plan: `docs/superpowers/plans/2026-12-23-multi-account-profiles.md`).

- **Identity:** `ProfileID` is the account's Gaia ID (tokeninfo `sub`); `.signedOut` is the profile
  used with no account and keeps the legacy app-wide storage. `AccountRegistry` (UserDefaults,
  non-secret) lists the saved `SavedAccount`s and the active one. `AccountKind.supervised` marks a
  Family Link child, detected from `accounts_list`; `.kidProfile` isn't produced (plan, Phase 9 spike).
- **Child accounts:** YouTube applies a child's restrictions only to requests made as the child, and
  most of the playback pipeline is unauthenticated. So for a child profile the player first asks
  YouTube, as the account, whether the video may play (`checkAccountPlaybackPermission`,
  `PlaybackViewModel+ChildCheck.swift`) and fails closed.
- **Storage:** `ProfileStorage` is the one place that maps a profile to its UserDefaults suite,
  downloads directory, iCloud key prefix and Keychain item prefix. `TokenManager(profile:)` keeps
  each account's tokens, SAPISID, Brand Account and saved web cookies apart.
- **Launch:** `ProfileBootstrap.activateLaunchProfile()` runs first in `App.init`; SettingsStore,
  AuthService and the shared stores start on `ActiveProfile.shared`. `AuthService.startProfileServices`
  then runs the one-time `ProfileMigration` (moves a signed-in install's data to its account) and
  loads the accounts.
- **Switching:** `AuthService.switchTo(account:pageId:)` → `activate(profile:)`: `willSwitch` hook
  (iOS stops the player) → save/clear/restore Google+YouTube cookies in HTTPCookieStorage and
  WebKit's default store (`WebSessionCookies`) → load the incoming `TokenManager` → `ProfileSwitcher`
  moves every user-data store, then posts `activeProfileDidChange`. Feeds reload through the
  `accessToken` change; the main tab view is rebuilt per account (`.id(auth.activeProfile)`).
  Async auth work checks `isActive(manager)` before writing, so a mid-request switch never applies
  one account's response to another.
- **Adding a store:** give it `activate(_ storage: ProfileStorage)` (actor stores on
  `UserDefaultsBackedStore` get `switchStorage(to:)`), call it from `ProfileSwitcher`, add its key to
  `ProfileStorage.userDataKeys`, and add an isolation test to `StoreProfileSwitchTests`.
- **UI:** the last item of the tvOS top bar is the active account (picture and name); its
  `AccountsTabView` uses the launch picker's tiles (`AccountTilesRow`) to switch or add an account,
  then lists the account's channels and the sign-out actions. `ProfilePickerView` ("Who's
  watching?") also appears at launch when 2+ accounts are saved. (Upstream's iOS/macOS code uses
  `AccountSwitcherView` in Settings › Accounts & Channels.)

## Deep links

The tvOS app has no external deep links. The Share and Safari extensions, Siri Shortcuts and
the URL-scheme handler were part of the deleted iOS app. `BrowseViewModel.deepLinkedVideo`
remains in shared code, and UI tests reach it with `--uitesting-deeplink-video=<id>`.
