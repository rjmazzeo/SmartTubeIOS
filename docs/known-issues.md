# Known issues

Bugs we've seen and think we can fix, newest first. Each entry says how it was found and what
we suspect; delete it when the fix lands. Seen on the tvOS simulator unless noted.

## Player

Found while benchmarking visionOS-first playback (2026-12-26, `TVVideoPlaybackBenchmarkUITests`).

- **Some high-resolution uploads don't play at all.** `OU-cZIZYOfM` (an 8K upload): visionOS HLS
  fails at once with `CoreMediaErrorDomain -12646`, then the cascade's TV-auth/MWEB (muxed
  only) and AndroidVR (rqh=1, `loadTracks` fails) attempts fail 3× and the player stays blank.
  Seen before and after the visionOS-first change. Suspect the filtered visionOS master
  manifest (H.264, ≤1080p) has no usable variant left for this video; log the filtered
  manifest to confirm. Phase B (authenticated TV client) may cover it.

Found while fixing watch-progress reporting (2026-12-26), with two simulators on one account.

- **Watch progress doesn't sync between devices yet (unverified fix).** Pings now use signed-in
  TVHTML5 tracking URLs, and YouTube does create a record for the account. But the other device
  resumed at ~10% (24s of 246s, 6s of 65s) instead of the reported ~52–55%. Last change, not yet
  verified live: send the cpn in the tracking `/player` body and `final=1` on every watchtime
  ping, as Android's `TrackingApi`/`QueryBuilder` do. To verify: watch a fresh video to the
  middle on one simulator, wait ~5 min, check its card and resume point on the other.

Found while verifying resume-from-YouTube (2026-12-25).

- **Related videos are always empty.** `fetchNextInfo` logs `[parseRelatedVideos] found=0` for
  every video: the WEB `/next` response no longer contains `compactVideoRenderer`. The signed-in
  TV `/next` response has the related list as `tileRenderer`s under
  `singleColumnWatchNextResults.pivot` (mixed with other shelves), so parsing those is the likely
  fix — and would carry the account's watch progress for free.
- **Player focus and hierarchy:** pressing Select to show the controls focuses
  `player.nextBtn` rather than play/pause or the scrubber, and the hierarchy has two
  `player.titleLabel` / `player.backButton` elements.

## tvOS feed rows (Home shelves, section grids)

Found while adding the age to video cards (2026-12-26).

- **TV tiles never show a view count.** TVHTML5 tiles now put views on the *first* metadata line,
  after the channel name (`315K`, accessibility label "315 thousand views"), but the `viewCount`
  closure in `parseTileRenderer` (`InnerTubeAPI+VideoRenderers.swift`) scans `lines.dropFirst()`.
  The publish date had the same bug; it now scans every item after the channel name, which is
  probably the fix here too. Fixing it adds a views line under every card, so check the layout.

Found while verifying row focus memory (2026-12-25). The first two items also happen on the
commit before that change.

- **Feed drifts down on left/right.** After UP/DOWN pins the focused row to the top (row
  title at y≈304), a LEFT/RIGHT move that slides the row shifts the whole feed down ≈74pt, and
  the previous row's text peeks out under the chip bar. Suspect: the focus engine scrolls the
  outer vertical `ScrollView` to give the lifted card margin. The pin only runs on a row change
  (`VideoShelfList` / `VideoGridSection` in `BrowseView.swift`), so nothing re-pins after.
- **UP from a pinned row can skip the row above.** With Recommended pinned and Subscriptions
  scrolled fully off screen above, UP sometimes jumps to the chip bar's Refresh button instead of
  Subscriptions (2 of 7 tries). DOWN from there skips Subscriptions too. Suspect: the row above is
  too far off screen for the focus engine to treat it as the nearest candidate.
- **Focused first card overlaps its row title.** The 1.08× lift and glow of the first card reach
  into the row's title text.
- **Right chevron draws over the focused card** when that card sits at the right edge of the
  row.
- **Unverified:** the stuck-DOWN press seen after the cached-to-fresh Subscriptions data swap
  hasn't reproduced since rows recompute their offset when their videos change, but no test run
  has caught a swap since.
- **Unverified:** leaving Settings after a change should reset every row to its first card (same
  path as the Refresh button, which was verified). Not checked on the simulator.
