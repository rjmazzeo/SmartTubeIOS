@AGENTS.md

## Claude Code specifics
- Use `superpowers:brainstorming` before new features and `superpowers:writing-plans` before multi-step work; plans go to docs/superpowers/plans/ and track their own phase status.
- For concurrency questions load the `swift-concurrency` skill; for architecture work load `improve-codebase-architecture`.
- Run tests and builds through `just`, not the Xcode MCP test runners: the recipes pin the tvOS simulator, the worker count and the serial unit-test run. Xcode MCP tools are fine for diagnostics, previews and snippets.
- Verify UI changes on the tvOS simulator (Siri Remote focus behaviour can't be checked by reading code). If the change needs a signed-in account, say so instead of claiming it works.
- Hooks in `.claude/settings.json`: edits to `project.pbxproj` are blocked; edited Swift files are formatted automatically.
- Machine-specific paths, simulator names, the physical Apple TV's device ID and test accounts live in CLAUDE.local.md (gitignored), not here.
