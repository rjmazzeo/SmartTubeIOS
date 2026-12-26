> status: current (2026-12-25)

# How to capture device/app logs

**When to use:** debugging a test failure/skip, or investigating runtime behavior (quality
switches, network calls, stats snapshots) — anything where you need to see what the app actually
logged, not just whether an assertion passed.

## From a test run (simulator, deterministic)

`xcodebuild` does not write app `Logger` output to stdout. Use `-resultBundlePath` and extract with
`xcresulttool`:

```bash
RESULT=/tmp/smarttube-test-$(date +%s).xcresult
xcodebuild test \
  -workspace SmartTube.xcworkspace -scheme "Smart Tube" \
  -destination "platform=tvOS Simulator,name=Apple TV 4K (4th generation)" \
  -only-testing:SmartTubeTVUITests/<SuiteClass>/<testMethod> \
  -resultBundlePath "$RESULT" 2>&1 | tee /tmp/smarttube-test-xcodebuild.log

LOG_DIR=/tmp/smarttube-diag-$(date +%s)
xcrun xcresulttool export diagnostics --path "$RESULT" --output-path "$LOG_DIR"
APP_LOG=$(find "$LOG_DIR" -name "*smarttube*" -o -name "*com.void*" 2>/dev/null | grep -v "Runner\|UITests" | head -1)
wc -l "$APP_LOG"
```

**Do NOT use `log stream`** for this — it's unreliable (the simulator can be shut down before the
stream starts, timing races cause truncation). `-resultBundlePath` is atomic and reliable.

`just test-ui` already writes a result bundle to `~/DevTemp/smarttube/logs/smarttube-tv-ui.xcresult`.

## From a physical device (live, manual reproduction)

For an **intermittent bug that scripted UI taps can't reproduce** after several attempts, live
manual reproduction with log streaming is faster than more scripted attempts.

On the Apple TV, the simplest route is Console.app: pick the Apple TV (it must be paired with
Xcode) in the sidebar, start streaming, and filter on subsystem `com.rjmazzeo.smarttube.tv` (the bundle ID; see `AppSubsystem.swift`). The
`idevicesyslog` recipe below was written for an iPhone over a cable and hasn't been checked
against an Apple TV paired over the network.

```bash
brew install libimobiledevice
idevice_id -l   # note: a DIFFERENT UDID format than `xcrun devicectl list devices` —
                 # devicectl's identifier does not work with idevicesyslog
idevicesyslog -u <idevice_id-format-UDID> > /tmp/capture.log 2>&1 &
# ask the user to reproduce the bug manually on the device, then:
pkill -f idevicesyslog
grep <relevant-tag> /tmp/capture.log
```

## `AGENT-POST-RUN-CHECK` marker

Tests that require log inspection after every run carry a structured comment block at the top of
their file (`// AGENT-POST-RUN-CHECK: ui-tests-with-logs`). When running such a test, extract the
app log as above and explain every skip before calling the task done.
