> status: current (2026-12-25)

# How to run tests

**When to use:** running unit or UI tests locally, or setting up a fresh simulator.

All commands are `just` recipes (run `just` from the repo root to list them). Don't run tests
with the Xcode MCP test tools: the recipes pin the simulator, the worker count and the serial
unit-test run.

## Commands

- `just test-unit` — Swift Testing package tests on the Mac, no simulator. Always serial
  (`--no-parallel`): suites share `NotificationCenter`, `UserDefaults` and Keychain state.
- `just test-unit-filter <Name>` — one suite or test.
- `just test-ui` — tvOS UI tests (`SmartTubeTVUITests`), 3 parallel workers. The result bundle
  and log go to `~/DevTemp/smarttube/logs/`.
- `just test-ui-one SmartTubeTVUITests/<Suite>/<testMethod>` — a single UI test.
- `just ci` — the local pre-commit gate (secrets, doc links, format, lint, unit tests). There is
  no hosted CI.
- Capturing app logs from a run: docs/how-to/device-logs.md.

## Target simulator

UI tests run on an Apple TV simulator named by `SMARTTUBE_TV_SIM`, default
`Apple TV 4K (4th generation)`. Override per run:
`just tv_sim="Apple TV 4K (4th generation) (at 1080p)" test-ui`. Specific UDIDs for this machine
are in CLAUDE.local.md (gitignored).

Live suites hit real YouTube and need the simulator signed in to a Google account (sign in once
by hand in the app on that simulator). They skip, rather than fail, when signed out. Tests that
need several accounts use `--uitesting-fake-accounts=N` instead of real sign-ins.

### One-time simulator setup

Disable the crash dialog so a mid-test crash doesn't block later tests (persists until the
simulator is erased):

```bash
SIM="Apple TV 4K (4th generation)"
xcrun simctl boot "$SIM" 2>/dev/null
xcrun simctl spawn "$SIM" defaults write com.apple.CrashReporter DialogType none
xcrun simctl spawn "$SIM" defaults read com.apple.CrashReporter DialogType   # prints: none
```

## Memory ceiling

16 GB Mac Mini. Each simulator clone adds ~500–750 MB RAM (copy-on-write). **3 workers is the
ceiling**: 5 stalls clone boot indefinitely with no output. `justfile` hardcodes 3; don't raise
it without more RAM.

## Writing tests

- Unit tests: Swift Testing, no `Task.sleep`, no live network, fakes at protocol seams.
- UI tests: identifiers from `AccessibilityID`, `waitForExistence`, never `sleep`. New UI-test
  files must be added to `SmartTubeTVUITests` in Xcode (the project file can't be hand-edited).
- The Simulator can't decode VP9/AV1, so assert which stream was *selected*, not that it played.
