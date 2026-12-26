# Docs index

One line per doc. This fork ships only the tvOS app (see [../AGENTS.md](../AGENTS.md)); many
older docs came from upstream and describe its iOS app. `Status` tells you how far to trust each:

- **current**: describes this fork as it is; keep it up to date in the same commit as the change.
- **reference**: background research; facts about YouTube may have drifted.
- **upstream**: about upstream's iOS/macOS app or process. History only; don't follow it for tvOS work.
- **unverified**: carried over from upstream's notes and never re-checked.

If a doc isn't listed here, treat it as undiscoverable until it is.

## Start here

| Doc | What it is | Status | Last verified |
|---|---|---|---|
| [../AGENTS.md](../AGENTS.md) | Agent entry point: fork scope, commands, rules, gotchas | current | 2026-12-25 |
| [../CLAUDE.md](../CLAUDE.md) | Claude Code specifics, imports AGENTS.md | current | 2026-12-25 |
| [../README.md](../README.md) | What the fork is and how to build it | current | 2026-12-25 |
| [../CONTEXT.md](../CONTEXT.md) | Domain glossary + architecture vocabulary | current | 2026-12-25 |
| [architecture.md](architecture.md) | Containers, module map, tvOS playback, accounts and profiles | current | 2026-12-25 |
| [known-issues.md](known-issues.md) | Bugs we've seen and think we can fix | current | 2026-12-25 |

## How-to

| Doc | What it is | Status | Last verified |
|---|---|---|---|
| [how-to/run-tests.md](how-to/run-tests.md) | Running unit and tvOS UI tests, simulator setup | current | 2026-12-25 |
| [how-to/device-logs.md](how-to/device-logs.md) | Capturing app logs from test runs and the Apple TV | current | 2026-12-25 |
| [how-to/release.md](how-to/release.md) | Installing a build on the Apple TV | current | 2026-12-25 |
| [how-to/test-multiple-accounts.md](how-to/test-multiple-accounts.md) | Testing accounts, the "Who's watching?" picker, child accounts, the migration | current | 2026-12-25 |
| [how-to/localization.md](how-to/localization.md) | String catalog and translation workflow | current | 2026-09-11 |

## Decisions and plans

| Doc | What it is | Status | Last verified |
|---|---|---|---|
| [adr/README.md](adr/README.md) | Architecture Decision Records 0001–0010 | current | 2026-12-25 |
| [superpowers/plans/2026-12-23-multi-account-profiles.md](superpowers/plans/2026-12-23-multi-account-profiles.md) | Multi-account profiles plan, with per-phase status | current | 2026-12-23 |
| [superpowers/specs/2026-06-11-tos-player-shorts-design.md](superpowers/specs/2026-06-11-tos-player-shorts-design.md) | TOS player for Shorts (iOS) design | upstream | 2026-06 |
| [design/tos-player.md](design/tos-player.md) | TOS player (macOS) worklog | upstream | 2026-06 |
| [design/tos-player-ios-plan.md](design/tos-player-ios-plan.md) | TOS player iOS port plan | upstream | 2026-06 |

## Explanation

| Doc | What it is | Status | Last verified |
|---|---|---|---|
| [explanation/swift-style.md](explanation/swift-style.md) | Swift style guide | current | 2026-09-11 |
| [explanation/solid.md](explanation/solid.md) | SOLID principles reference | current | 2026-09-11 |
| [explanation/home-feed-architecture.md](explanation/home-feed-architecture.md) | Home feed / Shorts detection notes (predates the shelf rows) | unverified | 2026-09-11 |
| [explanation/hls-n-descrambler.md](explanation/hls-n-descrambler.md) | HLS n-parameter descrambling | unverified | 2026-09-11 |
| [explanation/dash-quality-switch-tests.md](explanation/dash-quality-switch-tests.md) | DASH quality-switch test notes | unverified | 2026-09-11 |
| [explanation/no-botguard.md](explanation/no-botguard.md) | Avoiding BotGuard | unverified | 2026-09-11 |
| [explanation/reviewer-notes.md](explanation/reviewer-notes.md) | Upstream code-review notes | unverified | 2026-09-11 |
| [explanation/task-89-short-detection-issue.md](explanation/task-89-short-detection-issue.md) | Upstream Shorts-detection investigation | upstream | 2026-09-11 |
| [explanation/changelog-unreleased.md](explanation/changelog-unreleased.md) | Upstream 2.6 release-notes draft | upstream | 2026-09-11 |

## Research

| Doc | What it is | Status | Last verified |
|---|---|---|---|
| [research/playing-methods.md](research/playing-methods.md) | Every known video-ID → AVPlayer path | reference | 2026-09-11 |
| [research/BotGuard.md](research/BotGuard.md) | BotGuard/PoToken state | reference | 2026-09-11 |
| [research/yt-dlp.md](research/yt-dlp.md) | yt-dlp knowledge | reference | 2026-09-11 |
| [research/freetube-analysis.md](research/freetube-analysis.md) | FreeTube analysis | reference | 2026-09-11 |
| [research/android-repos.md](research/android-repos.md) | Original Android repo references | reference | 2026-09-11 |
| [research/AetherEngine.md](research/AetherEngine.md) | AetherEngine proposal — considered, not adopted | reference | 2026-09-11 |
| [archive/2026-05-aether-engine-proposal/AetherEngine.md](archive/2026-05-aether-engine-proposal/AetherEngine.md) | Original AetherEngine integration plan | upstream | 2026-05 |

## Not in this repo

Upstream docs often cite `docs/modernization/` (the WS1–WS8 "workstream" program),
`tasks/` and `.github/skills/`. Those live in upstream's private repo, and this fork has
none of them. Treat `WS…`/`T…` and `#NNN` task references in older docs and code comments as
upstream history.
