# SmartTube for Apple TV (fork)

A personal fork of [milika/SmartTubeIOS](https://github.com/milika/SmartTubeIOS), the native
Swift/SwiftUI YouTube client, cut down to **Apple TV only** and tuned for a family living room.
Zero ads, SponsorBlock auto-skip, DeArrow titles, Google sign-in.

For the iPhone, iPad and Mac app, see [upstream](https://github.com/milika/SmartTubeIOS) and its
[App Store listing](https://apps.apple.com/us/app/smart-tube-bdp/id6761388918). This fork isn't
published to the App Store or TestFlight.

Inspired by the original [SmartTube Android app](https://github.com/yuliskov/SmartTube).

---

## What this fork adds

- **Several Google accounts on one TV.** Each account is a profile with its own settings,
  history, subscriptions and queue, plus a "Who's watching?" picker at launch. Switch accounts
  from the avatar at the end of the top bar.
- **Family Link child accounts.** YouTube approves each video for the child's account before
  it plays, and anything YouTube doesn't approve is blocked (fails closed).
- **A cleaner Home feed.** YouTube's home shelves appear as labeled rows. It hides "YouTube
  featured" videos and shelves, hides channels on the AiSList blocklist and channels you
  blocked, and refreshes feeds after a configurable age (Apple TV apps stay open for days).
- **Siri Remote navigation.** The focused row pins to the top and enlarges, each row remembers
  its focused card, and focus stays put after Open Channel.
- **Player.** Resumes from YouTube's watch position (synced from other devices), has a captions
  button in the bottom row, and keeps the screensaver off while a video plays.

## Features from upstream (tvOS)

- Adaptive HLS/DASH playback through AVPlayer with a manual quality picker
- Multi-track audio and caption selection with remembered languages
- Home, Subscriptions, Shorts, History, Search, Playlists, Library, channel pages
- Local subscriptions and RSS channel feeds without a Google account; iCloud sync
- SponsorBlock with per-category controls; DeArrow community titles and thumbnails
- Google sign-in with the YouTube TV device-code flow (QR code + yt.be/activate)
- Watch-time reporting, like/dislike, comments, Stats for Nerds, sleep timer

---

## Project structure

```
SmartTubeIOS/          Swift package: SmartTubeIOSCore (models, InnerTube API, stores)
                       and SmartTubeIOS (views, view models, services)
SmartTubeApp/          Xcode project: the tvOS app "Smart Tube" and its UI tests
SmartTube.xcworkspace/ Workspace that opens both
docs/                  Architecture, decisions, how-tos (start at docs/README.md)
```

The package still contains upstream's iOS/macOS code so upstream changes merge cleanly; only
the tvOS app is built here.

## Requirements

| Item | Minimum |
|---|---|
| tvOS | 17.0 |
| Xcode | 26 |
| Swift | 6.0 |
| Tools | [`just`](https://github.com/casey/just), SwiftLint (`brew install just swiftlint`) |

## Getting started

```bash
git clone https://github.com/rjmazzeo/SmartTubeIOS
cd SmartTubeIOS
just build        # tvOS simulator build, no signing needed
open SmartTube.xcworkspace
```

To run on a real Apple TV, choose your own team for the `Smart Tube` target in Xcode
(Signing & Capabilities) and a bundle ID you own, then run the `Smart Tube` scheme on the
device. See [docs/how-to/release.md](docs/how-to/release.md).

Firebase Crashlytics is optional. Without a `GoogleService-Info.plist` (gitignored; template at
`SmartTubeApp/SmartTubeApp/GoogleService-Info.plist.example`) the app runs with crash reporting
turned off.

## Development

`just` lists every recipe. `just ci` runs the local pre-commit checks (secrets, doc links,
format, lint, unit tests). Contributor and agent rules are in [AGENTS.md](AGENTS.md).

## License

[GPL-3.0](LICENSE). Original work © the upstream SmartTube iOS authors; if you find it useful,
consider supporting upstream via [Ko-fi](https://ko-fi.com/milikadelic).
