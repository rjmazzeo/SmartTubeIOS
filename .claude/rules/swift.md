---
paths: ["**/*.swift"]
---

<!-- synced with AGENTS.md "Rules that differ from defaults" and "tvOS SwiftUI / focus" -->

- tvOS is the only shipped platform. Keep existing `#if os(iOS)`/`os(macOS)` code for upstream merges, but build and verify for tvOS.
- Swift 6 strict concurrency everywhere. View models are `@MainActor @Observable`. No `ObservableObject`, `@Published`, Combine, `DispatchQueue`, completion handlers in new code.
- `SmartTubeIOSCore` must stay Foundation-only (no SwiftUI/UIKit/AVFoundation/WebKit). Put platform code in `SmartTubeIOS`.
- One definition per constant/identifier/threshold. Accessibility identifiers come from `AccessibilityID`; SF Symbols from `AppSymbol`; playback timeouts from `PlaybackTuning`.
- Wrap UIKit-only API in `#if os(iOS)`; provide AppKit/tvOS branches. Never nest `NavigationStack`s.
- Never hand-edit `project.pbxproj` (a hook blocks it).
- Tests: Swift Testing for unit tests; no `Task.sleep`, no live network, fakes at protocol seams. UI tests use `AccessibilityID` and `waitForExistence`, never `sleep`.
- Logging via `os.Logger` (subsystem `AppSubsystem`), never `print`.
- New user-data stores must be profile-scoped (see AGENTS.md "Accounts, profiles and children"). Child profiles never fall back to unauthenticated requests.
- tvOS Forms: `.pickerStyle(.menu)`. Don't trust `defaultFocus` across rows, and keep per-row state outside lazy rows.
