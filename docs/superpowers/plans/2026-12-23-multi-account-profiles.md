# Multi-account profiles — implementation plan

Date: 2026-12-23 · Status: in progress — Phases 1–8 and 10 (docs) done; kid profiles (9) blocked (branch `feat/multi-account-profiles`)

**Platform priority:** tvOS first, iOS second. macOS Catalyst only has to keep building (no
Catalyst-specific UI or testing). The Share/Safari extensions and the Download widget are out of scope.
Commits leave out task IDs because this fork has no `tasks/` list.

## Goal

Let several Google accounts be signed in at the same time and switch between them instantly.
Each account is a full **profile**: it has its own YouTube session, settings, local data and
downloads. Nothing carries over between profiles.

## Decisions (from the 2026-12-23 Q&A)

| # | Decision |
|---|---|
| D1 | One unified switcher, grouped by Google account. Each group lists the primary channel and its Brand Accounts. Choosing a row switches account and/or channel. |
| D2 | Entry points: a "Who's watching?" picker at tvOS launch when 2+ profiles exist, and Settings on both platforms (replaces `ChannelSwitcherView`). The iOS avatar quick-switch menu comes later (Phase 7). |
| D3 | Everything is per profile: `AppSettings` (including blocked channels, playback/UI, SponsorBlock, captions), downloads, watch history, local subscriptions, RSS feeds, search history, video resume state, play queue, Watch Later membership. |
| D4 | Signed-out use keeps today's behavior: the app works with local data and auth-only sections show the sign-in prompt. It runs on a built-in **signed-out profile** (`ProfileID.signedOut`). This profile doesn't appear as an account in the switcher. It's only used when no accounts are saved. |
| D5 | No limit on the number of accounts. "Sign out" removes only the current account and switches to the next saved one, or to the signed-out profile if none is left. A separate action signs out of all accounts. |
| D6 | Migration: all existing app-wide data goes to the current profile (the signed-in account, or the signed-out profile if nobody is signed in). New accounts start with factory-default `AppSettings` and empty stores. |
| D8 | Child accounts are a follow-on (Phases 8–9) but the data model is ready for them from Phase 1. Both kinds are supported: **supervised Google accounts** (Family Link, YouTube's supervised experience) and **kid profiles** under a parent account (the TV app's "Add a kid" flow). There's no app-side lock: anyone can switch profiles, and the only restrictions are the ones YouTube applies to the child account. |
| D7 | iCloud sync is namespaced per Google account (by Gaia ID). A profile syncs between devices signed in to the same Google account. The signed-out profile uses the legacy un-namespaced keys. |

## Current state (verified 2026-12-23)

- `TokenManager` (Core): one set of Keychain items (`st_access_token`, `st_refresh_token`,
  `st_token_expiry`, `st_account_name`, `st_avatar_url`, `st_sapisid`, `st_page_id`) under
  service `com.smarttube.auth`.
- `AuthService`: a single session. `gaiaId` comes from tokeninfo in `fetchYouTubeWebCookies` but is
  **not persisted**. Brand Accounts are handled by `channels`, `activePageId` and
  `ActiveChannel.shared` (`X-Goog-Pageid`).
- Web session: SAPISID cookie in `HTTPCookieStorage.shared`. The IFrame/TOS player, BotGuard,
  the HLS extractor and the n-descrambler use `WKWebsiteDataStore.default()`, which holds
  `__Secure-YT_TVFAS` and others. Both are global.
- User-data singletons in Core: `LocalWatchHistoryStore`, `LocalSubscriptionStore`, `RSSFeedStore`,
  `SearchHistoryStore`, `VideoStateStore`, `WatchLaterMembershipStore`, `CurrentQueueStore`
  (39 `.shared` call sites), `DownloadStore` (`Documents/SmartTubeDownloads`). Most read
  `UserDefaults.standard`. Several already have a `suiteName:` init.
- `SettingsStore`: `AppSettings` JSON in `UserDefaults.standard["smarttube_app_settings"]`.
- `iCloudSyncManager`: keys `smarttube_subscriptions|rss_feeds|video_state|current_queue`.
- Feed reloads listen for `.activeChannelDidChange` (HomeViewModel, BrowseViewModel, RootView ×3).
- Not affected: Spotlight index keys (`spotlight.*`). The widget snapshot (app group) and the extensions are out of scope.

## Architecture

### New concepts (Core, Foundation-only)

```swift
/// Stable identity of a profile. Gaia ID for accounts; a fixed sentinel when signed out.
public struct ProfileID: Hashable, Codable, Sendable, RawRepresentable {
    public static let signedOut = ProfileID(rawValue: "signed-out")
}

/// Persisted (non-secret) metadata for one saved Google account.
public struct SavedAccount: Codable, Sendable, Identifiable {
    public let id: ProfileID          // Gaia ID
    public var name: String
    public var avatarURL: URL?
    public var email: String?
    public var lastPageId: String?    // Brand Account last used in this account
    public var kind: AccountKind      // only .standard until Phase 8; child kinds added in Phases 8–9
    public var addedAt: Date
}

/// Kind of saved profile. Declared in Phase 1 so storage, migration and the switcher are
/// built around it from the start; only `.standard` is produced until Phase 8.
public enum AccountKind: Codable, Sendable, Hashable {
    case standard
    case supervised                          // Family Link child signed in with their own Google account
    case kidProfile(parent: ProfileID)       // kid profile reached through a parent's session
}

/// Per-profile storage roots. The single source of truth for "where does profile X keep data".
public struct ProfileStorage: Sendable {
    public let profile: ProfileID
    public var defaults: UserDefaults      // suite "smarttube.profile.<id>"; .standard for legacy/signedOut (see migration)
    public var downloadsDirectory: URL     // Documents/Profiles/<id>/SmartTubeDownloads
    public var iCloudKeyPrefix: String     // "smarttube_" (signedOut) or "smarttube_<gaia>_"
}

/// Owns the active profile and broadcasts switches. Process-wide like ActiveChannel.
public final class ActiveProfile: Sendable {
    public static let shared: ActiveProfile
    public var current: ProfileStorage { get }
    public func activate(_ storage: ProfileStorage)   // posts .activeProfileDidChange
}
```

- **`AccountRegistry`** (Core actor): saves `[SavedAccount]` plus the active `ProfileID` as JSON in
  `UserDefaults.standard` (not secret). It also owns the per-account Keychain items through
  `TokenManager`.
- **`TokenManager` becomes per account.** Keychain items are keyed `service = "com.smarttube.auth"`,
  `account = "<gaia>.st_access_token"` and so on. It gets `init(profile:)`, plus `static func
  deleteAll(for:)` for removing an account. The existing un-prefixed items are the migration source.

### Stores

Each user-data singleton keeps its `.shared` entry point, so the 70+ call sites stay unchanged.
Each one gains `func activate(_ storage: ProfileStorage) async`, which:
1. flushes pending writes to the old profile,
2. swaps its `defaults` (or directory) to the new profile's storage,
3. reloads its in-memory state and notifies observers.

The ordering is coordinated by one `ProfileSwitcher` (app target, `@MainActor`). Stores never
read `ActiveProfile` themselves, which keeps them testable with injected `ProfileStorage` (ADR-0004
plain init injection). The `UserDefaultsBackedStore` protocol gets a shared default
implementation of `activate` so the logic exists once.

`SettingsStore.activate(_:)` reloads `AppSettings` from the new profile's defaults. A
profile with no saved settings gets `AppSettings()`, which gives D6 factory defaults.

### Auth

`AuthService` keeps its current observable surface (`isSignedIn`, `accountName`, `channels`,
`activePageId`, ...) so it always describes the **active** account. New members:

```swift
public internal(set) var accounts: [SavedAccount]
public func beginAddAccount() async          // device flow; on success -> register + switch
public func switchTo(account: ProfileID, pageId: String?) async
public func signOutCurrentAccount() async    // D5
public func signOutAllAccounts() async       // D5
```

- After a successful device-code sign-in, the Gaia ID is resolved **before** the account is
  registered: tokeninfo `sub` comes first, with the id_token `sub` as a fallback. The ID is
  persisted. If the Gaia ID matches a saved account, that account's tokens are refreshed and no
  duplicate is created.
- Background refresh runs only for the active account. Inactive accounts refresh lazily
  on switch through `validAccessToken()`, which already handles expired tokens.
- `selectChannel` is unchanged within an account and also writes `lastPageId` to the
  `SavedAccount`.

### Web session isolation

> **As built (Phase 6, 2026-12-23):** the fallback was chosen instead of per-identifier
> `WKWebsiteDataStore`s. The players already copy HTTPCookieStorage's account cookies into
> `WKWebsiteDataStore.default()` before every load, so `WebSessionCookies` saves, clears and
> restores the Google/YouTube cookies of *both* stores as one set per account on each switch.
> No WebKit call site changed, so no lint rule and no spike were needed. If per-account WebKit
> stores are ever wanted (e.g. for faster switches), the original design below still applies.

**tvOS has no WebKit**, so the tvOS release only needs the URLSession cookie save-and-restore below.
WebKit isolation is iOS-only and comes in its own later phase.

Cookies must not leak between accounts, or the TOS player, SAPISIDHASH and BotGuard would act
as the wrong user.

- **WebKit (iOS; Catalyst only has to compile):** give each profile its own persistent `WKWebsiteDataStore(forIdentifier:)`
  (iOS 17 / macOS 14). Its UUID is derived deterministically from the `ProfileID`. Every
  `WKWebViewConfiguration` built in `TOSPlayerViewModel`, `ShortsEmbedPlayerViewModel`,
  `BotGuardWebViewRunner`, `YouTubeWebViewHLSExtractor` and `YouTubeNDescrambler` gets its store from a
  single `WebSessionStore.current` accessor, so no file calls `.default()` directly. A SwiftLint custom
  rule bans `WKWebsiteDataStore.default()` outside that accessor.
- **URLSession cookies (all platforms, including tvOS which has no WebKit):** on switch, save
  the `google.com`/`youtube.com` cookies from `HTTPCookieStorage.shared` into the outgoing account's
  Keychain blob, clear them, then restore the incoming account's blob. SAPISID is already saved per
  account, so if the blob is missing, `fetchYouTubeWebCookies()` rebuilds it.
- **Spike before Phase 6 (iOS only):** confirm that a non-default `WKWebsiteDataStore` keeps
  `__Secure-YT_TVFAS` across relaunch and that the TOS player accepts it. Also confirm the
  `.default()` store can be migrated to the signed-in account's identifier store (copy cookies through
  `httpCookieStore.getAllCookies` → `setCookie`).

### Switch sequence (`ProfileSwitcher.switch(to:)`)

1. Stop playback, close the mini player and cancel in-flight feed loads.
2. `AuthService`: cancel the refresh task, save cookies for the outgoing account, load the incoming
   `TokenManager`, restore its cookies and `pageId`, then publish the new observable state.
3. `ActiveProfile.activate(storage)`, then `await` each store's `activate` (`SettingsStore`
   first, so stores that read settings see the new values).
4. `iCloudSyncManager.setKeyPrefix(storage.iCloudKeyPrefix)` and pull.
5. Post `.activeProfileDidChange`. Every current `.activeChannelDidChange` listener also listens
   for it, using a shared `AsyncStream` helper so the listening code exists once. Navigation
   resets to the root.
6. Start the proactive token refresh for the new account.

The whole sequence is `@MainActor` and serialized. A second switch while one is running is
queued, not interleaved.

## UI

- **`AccountSwitcherView`** (replaces `ChannelSwitcherView`): sections per `SavedAccount` with
  the primary channel and Brand Accounts. A checkmark marks the active `(ProfileID, pageId)`. It
  also has "Add account" (starts the device flow in `SignInView`), "Sign out of <name>" and "Sign out
  of all accounts". Channels of inactive accounts come from a cached `[YouTubeChannel]` on
  `SavedAccount`; if the cache is empty, an inactive account shows only its primary row.
- **iOS avatar menu (Phase 7):** the avatar at `RootView.swift:434` becomes a `Menu` listing
  accounts and channels, plus "Manage accounts…" which opens Settings. On Catalyst it falls back to
  the iOS menu with no extra work.
- **tvOS "Who's watching?":** a full-screen focusable grid shown at launch when
  `accounts.count >= 2`. It includes an "Add account" tile. The last-used account gets
  initial focus. It is skipped under `--uitesting-*` flags unless `--uitesting-profile-picker`
  is passed.
- All new identifiers go in `AccessibilityID`, all symbols in `AppSymbol`, and strings in the String
  Catalog.

## Migration (runs once, `ProfileMigration.v1`, idempotent, flag in `UserDefaults.standard`)

1. If legacy Keychain tokens exist: resolve the Gaia ID (one network call). If offline, defer
   the migration and keep running on legacy keys until it succeeds. Then copy the tokens into the
   per-account items and create a `SavedAccount`. The target profile is that account; otherwise
   it's `.signedOut`.
2. Move every legacy `UserDefaults.standard` user-data key into the target profile's suite.
   The key list is the single `ProfileStorage.userDataKeys` constant. Spotlight, crash-report and
   window-state keys stay global.
3. Move `Documents/SmartTubeDownloads` → `Documents/Profiles/<id>/SmartTubeDownloads` and
   rewrite the manifest file URLs.
4. iCloud: if the target is an account, copy the legacy `smarttube_*` values to
   `smarttube_<gaia>_*`. The legacy keys stay in place for the signed-out profile and older app
   versions on other devices.
5. Copy the WebKit cookies from `.default()` into the account's identifier store.
6. Delete the legacy Keychain items last, only after every step above has succeeded.

## Phases (each passes `just ci` before the next starts; tvOS is usable after Phase 5)

| Phase | Scope | Exit criteria |
|---|---|---|
| 1. Core primitives | `ProfileID`, `SavedAccount`, `ProfileStorage`, `ActiveProfile`, `AccountRegistry`; per-account `TokenManager`. Short ADR-0010 "Profile-scoped storage". | Unit tests: registry CRUD, Keychain isolation between two IDs, delete-all. |
| 2. Stores become profile-aware | `activate(_:)` on all 8 stores + `SettingsStore`; `DownloadStore` directory per profile; `iCloudSyncManager` key prefix. | Unit tests per store: write in A, switch to B → empty/defaults, switch back → A's data. |
| 3. Migration | `ProfileMigration.v1` for both the signed-in and signed-out paths (no WebKit step yet). | Unit tests with fake Keychain/defaults/file system: idempotent, partial-failure resume, offline deferral. |
| 4. Auth multi-account | Gaia ID persistence, `accounts`, add/switch/sign-out APIs, URLSession cookie save and restore, `ProfileSwitcher`. | Unit tests with a fake token endpoint: add second account, duplicate Gaia ID, sign-out current → next, sign-out all → signedOut. |
| 5. tvOS UI | "Who's watching?" launch picker, `AccountSwitcherView` in tvOS Settings (focus-driven), `.activeProfileDidChange` listeners. | `just build-tvos`; tvOS smoke UI test with `--uitesting-fake-accounts=2`: picker appears and focuses last-used, Settings lists 2 accounts; manual check on Apple TV with two real accounts. **First usable release.** *Later: on tvOS the switcher moved out of Settings to an account item at the end of the top bar, styled like the launch picker (`AccountsTabView`).* |
| 6. iOS web session isolation | Spike: `WKWebsiteDataStore(forIdentifier:)` with the TOS player and `__Secure-YT_TVFAS`, then `WebSessionStore.current` adopted by all five WebKit users, lint rule, WebKit cookie migration step. | `just build`; manual: TOS player plays as A, switch → B's identity (like state, history). |
| 7. iOS UI | `AccountSwitcherView` in iOS Settings, avatar quick-switch menu, Spotlight re-index on switch. | iOS smoke UI test with `--uitesting-fake-accounts=2`. *As built: iOS uses the same Settings switcher; playback stops before a switch and the tab view is rebuilt per account. The avatar quick-switch menu was not built: the iOS UI has no avatar to attach it to.* |
| 8. Supervised Google accounts | Spike: device-code sign-in with a Family Link account (are the scopes granted, does a parent approval step appear, does `accounts_list`/tokeninfo identify it as supervised, does the SAPISID exchange work). Then detect the account as `.supervised`, hide unavailable features (comments, uploads, Brand Accounts), and apply the **no-anonymous-fallback** policy (below). | Manual check with a real Family Link account on Apple TV; unit tests for detection parsing and the policy. *As built: see "Phase 8 as built" below.* |
| 9. Kid profiles | Spike: capture how the YouTube TV app lists and activates a parent's kid profiles (InnerTube endpoint, client name such as a kids TV client, and the header or context field carrying the kid identity). Then: `ProfileID` = `<parentGaia>.kid.<kidId>`, list kid profiles under the parent in the switcher and tvOS picker, and route requests through the kid identity. The kid shares the parent's tokens but has its own local data (D3). Removing the parent removes its kids. | Manual check on Apple TV with a parent that has one kid profile; unit tests for parsing and parent-removal cascade. *Blocked: see "Phase 9 spike" below.* |
| 10. Docs | `docs/architecture.md` auth/profile section, `CONTEXT.md` glossary (Profile, SavedAccount, Brand Account, supervised account, kid profile), how-to for testing with 2 accounts. | Docs reviewed. |

Until Phase 6 ships, an iOS build that switches accounts could reuse the previous account's WebKit
cookies in the TOS player. Phases 4–5 therefore hide the add/switch UI on iOS with `#if os(tvOS)`.

## Child accounts (Phases 8–9)

**No anonymous fallback.** YouTube enforces child restrictions on its servers, and only on
*authenticated* requests. Today the playback pipeline can fall back to unauthenticated clients
(the visionOS, embed and WEB fallbacks), and the home/browse feeds can load signed out. Those paths
would bypass the child's restrictions. For `.supervised` and `.kidProfile` profiles:
- each `StreamSource` declares whether it sends the account's auth. A `PlaybackPolicy` read from the
  active profile drops non-authenticated sources. This lives in the StreamSource pipeline (ADR-0005),
  **not** in `PlaybackViewModel+Fallback.swift` (WS4 freeze);
- if every authenticated source fails, show an error instead of falling back to anonymous playback;
- skip RSS feeds, local subscriptions fetched anonymously, and unauthenticated search, or route them through the
  authenticated client;
- SponsorBlock and DeArrow are unaffected (they only change what's shown, not which content is reachable).

### Phase 9 spike (2026-12-23)

Run on the tvOS simulator with a parent account that has a Family Link child:

- `accounts_list` (TVHTML5, Bearer) lists the child only with `accountReadMask.returnFamilyChildAccounts: true`.
  The child's item has `allowedAccesses: ["KIDS_ALLOWED_ACCESS_BROADER_YT"]` and, in
  `selectActiveIdentityEndpoint.supportedTokens`, an `accountStateToken` whose
  `registeredGaiaServices` contains `REGISTERED_GAIA_SERVICES_IS_UNICORN_CHILD_ACCOUNT`, a
  `datasyncIdToken` (`<child>||<parent>`) and a `ulpIdToken` (`ulpId`, `parentId`). So the "kid" is a
  Family Link child with its own Gaia ID, not a separate kind of profile.
- The parent's token can't act as the child: `X-Goog-Pageid: <child>` → 401, `context.user.onBehalfOfUser`
  → 400, `X-Goog-Pageid: <datasyncId>` → ignored (parent still selected). The YouTube TV app must get a
  child credential some other way, which needs a capture of its traffic.
- Until then, a child is added by signing in with the child's own Google account (Phase 8).

### Phase 8 as built (the "blunt" approach)

The primary player request (iOS client) is unauthenticated too, not just the fallbacks, so dropping
fallbacks wouldn't protect a child. Instead, for a child profile `PlaybackViewModel.loadAsync` first
calls `InnerTubeAPI.checkAccountPlaybackPermission` — a TVHTML5 `/player` request with the account's
Bearer token and without `racyCheckOk`/`contentCheckOk` — and plays only if `playabilityStatus` is `OK`.
A refusal shows YouTube's reason; a failed check (offline, no token) shows an error: fail closed. The
frozen fallback file is untouched. Checked live: ordinary videos → allowed, a missing video → blocked.

- Detection: `AccountKind.isSupervised(accountItem:)` on the account's own `accounts_list` item, at
  every user-info fetch; stored in the registry and in `ActiveProfile.shared.kind` (set at launch by
  `ProfileBootstrap` and on every switch).
- Not done: hiding comments/uploads/Brand Accounts for children (YouTube refuses them server-side),
  and RSS/anonymous search (they only show titles; playback is still checked). iOS plays through
  YouTube's web player in the child's own web session, so YouTube applies the restrictions there.
- Still to verify: sign-in with the child's own account through the device code (parent approval)
  and that its own `accounts_list` item carries the markers above.

**Ordering:** Phases 8 and 9 depend only on Phases 1–5, so they can follow the tvOS release
without waiting for the iOS phases (6–7). Each phase starts with a spike because Google's
handling of these accounts in the TV device-code flow isn't documented. If a spike finds the flow
is blocked (for example, Google refuses the TV OAuth client for supervised accounts), that kind is
dropped and the plan updated. The rest of the feature doesn't depend on it.

## Testing notes

- Use Swift Testing, run serially (`just test-unit`). These suites touch Keychain and UserDefaults, so every
  test builds isolated `ProfileStorage` with a unique suite name and Keychain service. No test
  uses the real `com.smarttube.auth`.
- No live network: put the Gaia ID lookup and token refresh behind the existing networking seam
  and fake them.
- UI tests can't sign in twice hermetically, so add a `--uitesting-fake-accounts=N` launch
  argument that seeds the `AccountRegistry` with fake accounts whose tokens are never used.

## Risks and open items

- **WebKit cookie isolation (iOS only)** might not behave as expected (the Phase 6 spike decides). The fallback is
  save-and-restore of `.default()` cookies, the same approach as URLSession, at the cost of slower switches.
- **Gaia ID unavailable**: this happens if tokeninfo is missing `sub` on old tokens that lack the `openid` scope.
  Migration then asks the user to sign in again for that account instead of guessing an ID.
- **Downloads in progress during a switch**: let them finish into the originating profile's
  directory. `VideoDownloadService` captures `ProfileStorage` when the download starts.
- `PlaybackViewModel+Fallback.swift` must not change (WS4). Stopping playback on switch goes
  through the existing public stop API.
