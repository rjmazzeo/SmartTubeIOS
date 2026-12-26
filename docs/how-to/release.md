> status: current (2026-12-25)

# How to install a build on the Apple TV

**When to use:** putting a new build on the living-room Apple TV. This fork has no TestFlight,
App Store or hosted CI/CD; builds go straight from Xcode to the device.

## Steps

1. `just ci` passes, and the change is committed and pushed to `fork` `master`.
2. If the build should be distinguishable on the device, bump `CURRENT_PROJECT_VERSION` (and
   `MARKETING_VERSION` if you like) in Xcode's project build settings (5.9 build 2 as of
   2026-12-25). The project doesn't reference the `SmartTubeApp/Config/*.xcconfig` files, so
   their version values have no effect.
3. In Xcode, select the `Smart Tube` scheme and the Apple TV as run destination (it must be
   paired: Apple TV › Settings › Remotes and Devices › Remote App and Devices, then Xcode ›
   Devices and Simulators). Choose the Release configuration under Product › Scheme › Edit
   Scheme › Run if you want an optimized build; Debug is fine for checking a change.
4. Product › Run. The app keeps running after Xcode disconnects.

Signing uses automatic signing with the team and bundle ID set on the `Smart Tube` target
(`com.rjmazzeo.smarttube.tv`). Someone building their own copy changes both in Xcode.
Development-signed builds expire after a while (7 days with a free account, a year with a paid
one); re-run from Xcode when the app stops launching.

## Data on the device

- Sign-ins can't be copied from the simulator. Tokens live in the Keychain, so sign in on the
  TV itself.
- Settings can be copied: each account's prefs are `Library/Preferences/smarttube.profile.<gaia>.plist`
  in the app container, readable and writable with
  `xcrun devicectl device copy from|to --domain-type appDataContainer`. The device ID is in
  CLAUDE.local.md.

## Changelog

`CHANGELOG.md` is upstream's release history. `just changelog` drafts an Unreleased section from
Conventional Commits (`cliff.toml`) if you want one; nothing requires it.
