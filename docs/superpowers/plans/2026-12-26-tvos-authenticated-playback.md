# tvOS playback: drop the dead primary path, then play as the signed-in account

Date: 2026-12-26 · Status: Phase A done; B/C ruled out; D not pursued. Spike E (WebKit on tvOS) **stopped** 2026-12-26: render capped at 360p (no MSE on tvOS), extract has nothing to extract. Parked; watching upstream

## Decision (2026-12-26): park it

The only reason for authenticated playback was YouTube Premium. Anonymous visionOS playback
already covers what matters: the app plays no ads, and watch progress is reported with the
account's tracking URLs. What's lost is "1080p Premium" (higher bitrate) and anything that needs
the account (age-restricted, members-only, account-private videos). A SABR client (D) would take
weeks, so it's not worth it now.

**Watch upstream** (`origin`, milika/SmartTubeIOS) for a fix or a different approach:
`git fetch origin && git log --oneline master..origin/master -- SmartTubeIOS/Sources/SmartTubeIOSCore/InnerTubeAPI+Player.swift SmartTubeIOS/Sources/SmartTubeIOSCore/InnerTubeAPI+Networking.swift SmartTubeIOS/Sources/SmartTubeIOS/ViewModels/`.
Look for SABR/UMP support, a new client that returns authenticated HLS, or a working cookie
exchange. Also worth checking yt-dlp's TV client notes and SmartTube Android's
MediaServiceCore. Re-run B0 (the logging is described below) if any of them changes.

## Spike E: the system WKWebView on tvOS (branch `spike/tvos-webkit`)

**Decision (2026-12-26): stopped.** A signed-in 360p web player isn't worth building, and the
MediaSource shim (1–3 weeks, fragile) isn't either, unless it turns out to fix outstanding
issues. The spike code stays on the pushed `spike/tvos-webkit` branch (launch with
`--spike-webkit=<videoId>`) and can be re-run if tvOS WebKit gains MediaSource.

**Did tvOSBrowser solve it? No** (checked 2026-12-26, repo at `2026-12-10`, issues #17, #21,
#60, #62). Its YouTube work (2026-03-04/05) toggles the same private MSE preferences we tried,
then works around the missing MediaSource with a native extractor and an "(experimental)"
full-screen AVPlayer. `BrowserYouTubeExtractor` takes `hlsManifestUrl` if present, otherwise
the best *muxed* MP4 with a plain URL (in practice 360p itag 18), and skips ciphered formats
("signature decipher is not implemented yet"). Its client list (WEB, MWEB, web_safari, IOS,
TVHTML5, TVHTML5_SIMPLY_EMBEDDED_PLAYER) is the set we probed; the IOS client probably gave HLS
back in March but is cipher-only now. Issue #62: full-screen web video never rendered (the
maintainer stopped at "deeper inside the private WebKit/AVKit fullscreen render path").
Nothing mentions MSE, 360p or SABR.

Idea (2026-12-26, from [tvOSBrowser](https://github.com/jvanakker/tvOSBrowser)): the tvOS SDK
has no WebKit, but the runtime does. `dlopen("/System/Library/Frameworks/WebKit.framework/WebKit")`,
then reach `WKWebView` and friends through `NSClassFromString`. Fine for a personal-use app
that never goes to the App Store. tvOSBrowser has no licence file, so reuse the technique, not
its code. Our spike declares `@objc` protocols mirroring the WebKit API it uses and attaches them
to the runtime classes with `class_addProtocol`, so Swift ARC works normally.

Two ways it could be used, both as an *optional* playback method (the user wants it even
without Premium-quality gains):
- **Extract:** pull a stream URL from a (signed-in) YouTube page and play it in our AVPlayer UI.
- **Render:** let YouTube's own web player play inside the web view (it handles SABR itself).

### S1 result (2026-12-26, tvOS 27.3 simulator, signed out, `dQw4w9WgXcQ`)

- **Engine: works.** WebKit loads, `WKWebView`/`WKUserScript`/`WKWebsiteDataStore` are
  there, the full youtube.com page renders, and `evaluateJavaScript` works.
- **Render: works, but 360p.** The page's `<video>` plays (640×360, captions shown, an ad
  first because signed out). `MediaSource` and `ManagedMediaSource` are `undefined`, so
  YouTube's player falls back to the muxed itag-18 stream. WebKit's `MediaSourceEnabled`
  runtime feature exists (default off). Turning it on (`_setEnabled:forFeature:`,
  `_setMediaSourceEnabled:`, `_setManagedMediaSourceEnabled:`) doesn't expose `MediaSource`
  in the simulator.
- **Extract: nothing to extract.** The page's `ytInitialPlayerResponse` and in-page
  `/youtubei/v1/player` calls for page/MWEB/WEB(Safari UA)/TVHTML5/IOS are all SABR-only: no
  `hlsManifestUrl`, and no adaptive format has a `url` or `signatureCipher`. Same with the
  desktop and mobile (m.youtube.com, iPhone UA) pages.

### Next steps

- [x] S1 on the Apple TV ("Family room", Apple TV 4K 2nd gen, 2026-12-26): **same as the
      simulator.** WebKit loads (606 runtime features), the page plays 640×360,
      `MediaSourceEnabled` exists but stays off: `MediaSource`/`ManagedMediaSource` remain
      `undefined` with every switch set. In-page `/player` calls are SABR-only for all
      clients. Render mode is capped at 360p on tvOS; extract mode has nothing to extract.
- Only remaining way to full quality through the web view: a **MediaSource shim**. Define
  `MediaSource`/`SourceBuffer` in JS so YouTube's own player does SABR (signed in, PO tokens
  and all) and hands the segments to native code over a script message handler. Native code
  then plays them (AVSampleBufferDisplayLayer + AVSampleBufferAudioRenderer, or repackaged as
  local HLS). Needs H.264/AAC fMP4 (ask for `avc1`/`mp4a` via `isTypeSupported`), buffered
  ranges, `remove`, `timestampOffset`, seeking and A/V sync. Estimate: 1–3 weeks, fragile.
  Not started.
- [ ] S2: sign in to youtube.com inside the web view (does Google allow it?). Signed in with
      Premium, render mode should also lose the ads. Re-run the in-page client probe while signed in.
- [ ] Render-mode UX if it's worth pursuing: Siri Remote control of the page's player
      (play/pause/seek via JS), full-screen video only (`/embed/` or `/tv` page instead of
      the desktop page), memory use on the Apple TV.

## Why

On tvOS no video is streamed as the signed-in user. The account is used for everything
around playback (feeds, the child check, watch-progress tracking URLs), but the stream
itself comes from an anonymous request.

How a tap played a video before Phase A (verified by reading the code on 2026-12-26):

1. `loadAsync` waits up to 2 s for a BotGuard PO token. Only the iOS client's adaptive
   streams use it.
2. The primary request goes to the **iOS client without the account's token**
   (`api.fetchPlayerInfo`). YouTube returns cipher-protected URLs (no HLS) to the iOS, TV
   and Android clients, so `parsePlayerInfo` throws `.unavailable`.
3. If signed in, two more doomed calls: authenticated TVHTML5, then Android.
4. The catch routes `.unavailable` to `exhaustiveRetry`. On tvOS its first step is the
   **visionOS client**, which is anonymous: public API key, no OAuth, cookies taken
   from an anonymous watch-page load (`seedVisionOSSession`, `postVisionOS`). It returns
   plain H.264 HLS up to 1080p. This is what actually plays.
5. The WKWebView/BotGuard paths of the cascade are compiled out on tvOS
   (`#if canImport(WebKit)`), and the n-descrambler only runs in the simulator.

Feed prefetching (`VideoPreloadCache.getOrFetchPlayerInfo`) also calls the iOS client
for every prefetched card, and that call fails the same way.

Options considered (2026-12-26 conversation):

| | Option | Authenticated stream? | Effort |
|---|---|---|---|
| A | visionOS first on tvOS; stop the doomed iOS/TV/Android calls | No: faster, fewer calls | Small |
| B | TVHTML5 + Bearer token, with signature/`n` deciphering in JavaScriptCore (how SmartTube Android works) | Yes | Medium–large |
| C | Send the account's youtube.com cookies (OAuthLogin → MergeSession, `AuthService+YouTubeCookies`) with the visionOS request | Maybe | Small spike |
| D | Native SABR/UMP client remuxed to HLS through a local proxy (how the official TV app streams) | Yes | Large |

Decision: do A now, then B. C is a cheap side experiment worth trying during B0. D is the
fallback if B0 shows the TV client only returns SABR.

## Phase A: visionOS first on tvOS

Scope: tvOS only (`#if os(tvOS)`). The iOS/macOS paths are untouched so upstream merges
stay clean. `PlaybackViewModel+Fallback.swift` stays frozen: no new branches there.

- [x] A1. `loadAsync` (tvOS): don't wait for the BotGuard PO token. It still runs in the
      background for the later cascade steps that use it.
- [x] A2. `loadAsync` (tvOS): replace the iOS → TV-auth → Android chain with one visionOS
      call, played through `tryAllStreams(label: "VisionOS", skipMuxed: true)`. The label
      selects `HLSPlaybackPolicy`'s visionOS settings (UA, H.264 only, 1080p cap, filtered
      master manifest), which the primary path's own item setup doesn't apply.
      - `ipBlocked` stops at once, with no fallback, as the iOS primary path did. This
        keeps the IP-block short-circuit and the prefetch cooldown.
      - Any other failure (request or playback) goes to `exhaustiveRetry`, as before.
        Known cost: the cascade fetches visionOS once more before its legacy steps. That's
        fine because the cascade is frozen, and it's still fewer calls than before.
      - `--uitesting-force-stream-method` still goes straight to `exhaustiveRetry`.
- [x] A3. `VideoPreloadCache` (tvOS): skip the per-card iOS player prefetch. On tvOS it
      never produces a usable `PlayerInfo`. The other prefetched data (next, SponsorBlock,
      end cards, DeArrow) is unchanged. Not switched to visionOS: that would be two calls
      per card (watch-page seed + `/player`), which risks IP blocks.
- [x] A4. Verify on the tvOS simulator: compare timing and logs with
      `TVVideoPlaybackBenchmarkUITests` before and after. Then `just ci`, commit, push.
- [x] A5. Update docs/architecture.md#playback and the AGENTS.md gotcha about `.unavailable`.

### Phase A result (2026-12-26, tvOS simulator, `TVVideoPlaybackBenchmarkUITests`, signed in)

| | Before | After |
|---|---|---|
| `loadAsync` start → visionOS HLS playing | 2.0–2.7 s | 1.2–1.9 s |
| Cipher-protected `/player` failures per run (4 taps + Home prefetch) | 126 | 0 |
| Account-bound tracking sessions / ok pings | 1 / 3 | 2 / 6 |

Not covered by tests: the IP-block short-circuit on the new path (it needs a flagged IP).
`swift test` runs on macOS, so the `#if os(tvOS)` code isn't compiled there.

## Phase B: authenticated TVHTML5 playback with JavaScriptCore deciphering

Goal: on tvOS the stream request carries the profile's Bearer token, so the video plays
as that account. That covers age-restricted, members-only and account-private videos,
Premium quality, and YouTube's own account-level checks (a child profile's stream then
comes from the child's own session, not an anonymous one).

### B0. Spike: what does the TV client return today? (decides B vs D)

- [x] Signed in on the simulator, log a `fetchPlayerInfoAuthenticated` response for a few
      videos. Not yet repeated on the Apple TV or with age-restricted/members-only videos.
- [x] Note whether the URLs carry `rqh=1` / need `pot=`.
- [x] Side experiment C (cookies for visionOS).
- Exit: if ciphered adaptive URLs are present → B1. If only SABR → write up D as its own
  plan. If cookies on visionOS give authenticated HLS → consider C instead (much smaller).

**B0 result (2026-12-26, tvOS simulator, parent account, 4 public videos).** Temporary logging
in `fetchPlayerInfoAuthenticated` during `TVVideoPlaybackBenchmarkUITests`, since reverted.
The same for every video:

- `playabilityStatus` `OK`. `streamingData` keys: `adaptiveFormats`, `expiresInSeconds`,
  `formats`, `serverAbrStreamingUrl`. **No `hlsManifestUrl`, no `dashManifestUrl`.**
- `adaptiveFormats` (26–110 entries, H.264/VP9/AV1 up to 2160p, AAC/Opus, all with `initRange`
  and `indexRange`): **no `url` and no `signatureCipher` on any of them.** They exist only as
  format descriptions for SABR. There's nothing to decipher, so B1–B3 as written can't work.
- `formats`: a single muxed itag 18 (360p H.264+AAC) with a plain URL, `c=TVHTML5`, an unsolved
  `n`, and `rqh=1`. That's the only non-SABR stream, and 360p isn't worth a JS solver.
- The existing D-16 probe (plain GET of `serverAbrStreamingUrl` with the Bearer token):
  HTTP 403 `application/vnd.yt-ump`. SABR needs its protobuf POST protocol, not a GET.
- C: the cookie exchange is refused for the device-code token. `OAuthLogin` returns 403, and
  `Multilogin` (MultiBearer) returns `INVALID_TOKENS` / `RECOVERABLE`, so
  `setSAPISID: nil`. With no cookies, C can't even be tried. This matches the comment in
  `VideoPreloadCache.runPrefetch`.

**Where this leaves us.** The only authenticated stream YouTube offers a TV client is SABR.
- **D: SABR client.** Implement the UMP/SABR protocol: protobuf `VideoPlaybackAbrRequest`
  POSTs to `serverAbrStreamingUrl`, parse UMP parts (media headers, media segments,
  next-request policy, redirects), then rebuild fMP4 init + segments from `initRange`/`indexRange`
  for H.264/AAC, and serve them to AVPlayer as a local HLS stream through
  `AVAssetResourceLoaderDelegate` (or a loopback HTTP server). Open questions: does the TV
  client's SABR need a PO token (`rqh=1` on itag 18 suggests GVS attestation)? Is a reference
  implementation's licence compatible (SmartTube Android's MediaServiceCore,
  LuanRT/googlevideo, yt-dlp's SABR work)? Size: several weeks. YouTube changes this protocol
  more often than `/player`.
- **Stay anonymous** (today's state after A). Account features stay as they are: tracking,
  the child check, feeds. Videos that need the account (age-restricted, members-only,
  account-private) don't play.
- Before choosing, it's worth a cheap check of how much this matters: try a known
  age-restricted and a members-only video on visionOS. If they fail, that's the concrete
  cost of staying anonymous.

### B1. Player JS + solver in JavaScriptCore (no WebKit) — ruled out by B0, kept for reference

- [ ] Fetch the TV player JS (`/s/player/<id>/…/base.js`; we already fetch it for
      `signatureTimestamp` in `fetchSignatureTimestampIfNeeded`) and cache it by player ID.
- [ ] Run yt-dlp's EJS solver (`yt.solver.lib.min.js` + `yt.solver.core.min.js`, already
      bundled) in a `JSContext`: decipher `s` for `signatureCipher`, transform `n`.
      `BotGuardClient` already uses JavaScriptCore, so JSC is fine on tvOS and in Core.
- [ ] Unit tests with a recorded player JS fixture and known input → output pairs
      (no live network).

### B2. `StreamSource` for the authenticated TV client (ADR-0005)

- [ ] Add it as a `StreamSource` rather than a cascade branch. On tvOS, signed-in profiles
      try it first, ahead of anonymous visionOS.
- [ ] Child profiles: decide whether the authenticated stream should be *required*
      (fail closed) rather than falling back to anonymous visionOS. Probably yes; record
      it as an ADR.
- [ ] Watch-progress tracking can then come from the same response, so the separate
      tracking-URL call can go.

### B3. Getting TV adaptive streams into AVPlayer

The TV client gives separate video and audio streams, not HLS. Options, in order:
- [ ] Existing `AVMutableComposition` path (`attemptComposition`). Check start time, seeking
      and quality switching on long videos.
- [ ] Better: generate a local HLS playlist (fMP4 byte ranges built from `initRange`/`indexRange`)
      served through `AVAssetResourceLoaderDelegate`, so AVPlayer does ABR and seeking.
- 4K is VP9/AV1 only. The Simulator can't decode either (assert stream *selection* in
  tests). Check which codecs the Apple TV hardware can decode before offering >1080p.

### B4. Rollout

- [ ] Settings toggle (on by default once verified) so anonymous visionOS remains reachable.
- [ ] Verify on the physical Apple TV with the parent and child accounts.
- [ ] ADR: tvOS stream order (authenticated TV → anonymous visionOS → frozen cascade).

## Risks

- YouTube may move the TV client to SABR-only at any time (the D-16 probe exists because
  of this). B0 is the cheap check before committing to B.
- The player JS changes often. The EJS solver is maintained by yt-dlp, so updating it means
  refreshing two bundled files. Keep a log line with the player ID when solving fails.
- Requests tied to an account: a bot flag might land on the account, not only the IP.
  Keep the `ipBlocked` short-circuit on every new path.
