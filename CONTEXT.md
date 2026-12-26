# Domain glossary

One line per term, with rejected synonyms in parens where a wrong word has been used before.
Naming a new module after a concept not listed here requires adding the term in the same commit
(`docs/README.md`).

## Domain terms

- **Video** — a single YouTube video, the base content unit.
- **Short** — a vertical, short-form video; classified independently by 7 renderer parsers plus a
  `duration <= 180` heuristic (a known duplication).
- **Feed / Feed row / Continuation** — a screen section (Home, Subscriptions, Search results, …)
  is a *feed*; a horizontal group within it is a *row*; the pagination token to fetch more of a
  feed is a *continuation*.
- **Shelf** — one titled group in YouTube's TVHTML5 home response (`shelfRenderer`: "Recommended",
  "Recently uploaded", interest shelves). Each shelf is shown as its own Home row. Home pages with
  the shelf list's continuation, not a shelf's sideways one.
- **Featured video** — a video YouTube promotes with a "YouTube featured" badge
  (`Video.isFeatured`, matched on badge style so it's locale-independent). On TVHTML5 the badge
  sits on the shelf header, so every video in such a shelf counts as featured. Hidden by default.
- **Blocked channel** — a channel hidden from feeds, from the AiSList blocklist or "Don't
  Recommend Channel" (`ChannelBlocklist`).
- **Feed freshness** — how old a loaded feed may get before it's reloaded on return to the app or
  the Home tab (`FeedFreshness`, setting "Refresh Feed After").
- **Remembered card** — the card a tvOS feed row had focused when it was last left; moving
  UP/DOWN into the row returns there.
- **Stream source / Stream method** — one way of resolving a playable URL for a video (e.g. iOS
  HLS, DASH composition, embed, yt-dlp-style, n-descrambled). *Rejected*: "playback method",
  "fallback path" — both blur the distinction between a method and the cascade that orders them.
- **Client profile** — an InnerTube client context: WEB, iOS, TVHTML5, MWEB, Android, AndroidVR,
  VisionOS, WebSafari, WebCreator. Each has its own auth rules, API key, and available fields.
- **PoToken / BotGuard** — the proof-of-origin token YouTube requires for some playback requests,
  and the JS-challenge-solving pipeline (`BotGuardWebViewRunner`, `BotGuardClient`) that obtains it.
- **AVPlayer path** — resolve a raw stream URL and hand it to AVPlayer. The only player in
  the tvOS app.
- **TOS player** — upstream's WKWebView-hosted YouTube IFrame embed player (`TOSPlayerViewModel`),
  the iOS default since ADR-0006. "TOS" = terms-of-service-compliant. Not used on tvOS.
- **Shorts embed player** — the WKWebView/iframe pipeline specifically for Shorts
  (`ShortsEmbedPlayerViewModel`), distinct from the TOS player though architecturally similar.
- **Playback session** — an idea from upstream, not implemented: one interface shared by the
  AVPlayer, TOS and Shorts players so SponsorBlock/watch-history/Now-Playing wiring isn't tripled.
- **Player engine** — the underlying playback technology (AVPlayer vs. WKWebView/IFrame) as
  distinct from the view model that drives it.
- **Queue** — the ordered list of upcoming videos (`CurrentQueueStore`), independent of any one
  feed.
- **Watch state / Watch history / Watchtime reporting** — *watch state* is per-video playback
  position (`VideoStateStore`; when it has none, the resume point comes from YouTube's tile); *watch history* is the list of previously-watched videos reported
  to YouTube; *watchtime reporting* is the periodic InnerTube checkpoint call
  (`WatchtimeTracker`) that attributes viewing time to a signed-in account.
- **SponsorBlock segment / Skip decision** — a *segment* is a timestamped range from the
  SponsorBlock API (sponsor, intro, outro, …); a *skip decision* is what
  `SponsorBlockDecisionEngine.decide` returns for a given playback position (skip / show toast /
  do nothing).
- **DeArrow branding** — community-submitted alternative titles/thumbnails from the DeArrow API.
- **Local subscription** — a followed channel that doesn't require Google sign-in (as opposed to
  a YouTube-account subscription).
- **RSS feed** — a channel feed added by RSS URL rather than by subscribing via YouTube.
- **Quality (ABR hint, cap, override)** — *ABR hint* nudges adaptive bitrate selection; a *cap*
  is a hard ceiling (e.g. "never above 1080p"); an *override* is a per-video manual quality pin.
  None of these apply on the TOS-player path (YouTube's own player owns ABR there — ADR-0006).
- **Audio track / Caption track** — a selectable dubbed-audio or subtitle track on a video.
- **Deep link / Pending action** — a *deep link* is an external entry point that names a
  video/channel to open; a *pending action* is the queued intent waiting for the app to be ready.
  The tvOS app has none; the iOS-only entry points (Share/Safari extensions, Siri, URL scheme)
  were deleted with the iOS app.
- **Live suite** — a UI-test suite that hits real YouTube over the network; needs a signed-in
  simulator and skips when signed out.

- **Profile** — everything that belongs to one person using the app: a Google account's session
  (tokens, cookies, Brand Account) plus its local data (settings, history, subscriptions, queue,
  downloads). Identified by `ProfileID` (the Gaia ID); `.signedOut` is the profile with no account.
  *Rejected*: "user" (ambiguous with the device owner), "client profile" (an InnerTube client, above).
- **Saved account** — a profile remembered on this device (`SavedAccount` in `AccountRegistry`);
  the *active account* is the one the app currently runs as.
- **Brand Account / channel** — a YouTube channel owned by a Google account other than its primary
  channel; selected with `X-Goog-Pageid` under the same tokens. Switching channel ≠ switching account.
- **Supervised account** — a child's own Google account managed with Family Link (YouTube's
  "supervised experience"); restrictions are enforced by YouTube on authenticated requests only, so
  the app has YouTube approve each video for the account before playing it. Shown as "Child account".
- **Kid profile** — a child reached through a parent's session (the TV app's "Add a kid"). The
  spike found these are Family Link children with their own Gaia ID that the parent's token can't
  act as; not supported yet — sign the child in with their own account instead.

## Architecture vocabulary

From the `improve-codebase-architecture` skill's `LANGUAGE.md` — use these exactly; never
substitute "component," "service," "API," or "boundary."

- **Module** — anything with an interface and an implementation (function, class, package, or a
  tier-spanning slice).
- **Interface** — everything a caller must know to use a module correctly: type signature, plus
  invariants, ordering constraints, error modes, required configuration, performance.
- **Seam** — a place where behaviour can be altered without editing in that place (Feathers).
- **Adapter** — a concrete thing that satisfies an interface at a seam.
- **Depth** — leverage at the interface: how much behaviour a caller gets per unit of interface
  they have to learn. Deep = small interface, large behaviour. Shallow = the opposite.
- **Leverage** — what callers get from depth: one implementation paying back across many call
  sites and tests.
- **Locality** — how close together the pieces someone needs to understand or change a behaviour
  live, versus scattered across the codebase.
