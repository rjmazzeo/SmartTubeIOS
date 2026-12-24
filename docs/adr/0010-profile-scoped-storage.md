---
status: proposed
date: 2026-12-23
deciders: maintainer
---
# 0010. Multi-account support uses profile-scoped storage

## Context and problem statement

The app supports one Google account. Tokens are a single set of Keychain items. Settings,
history, subscriptions, queue and downloads are app-wide. Several people sharing an Apple TV
need their own accounts, including child accounts, without their data mixing.

## Decision

Each saved Google account (or kid profile) is a **profile**, identified by a `ProfileID` (the Gaia ID).
`ProfileStorage` is the single place that maps a profile to its storage locations: a UserDefaults
suite, a downloads directory, an iCloud key prefix and a Keychain item prefix. The signed-out
profile keeps the legacy app-wide locations. `AccountRegistry` lists the saved profiles in
`UserDefaults.standard`. Store singletons keep their `.shared` entry point and gain
`activate(_ storage:)`. One switch coordinator calls these in a fixed order, and stores never
read `ActiveProfile` themselves (ADR-0004). Plan: `docs/superpowers/plans/2026-12-23-multi-account-profiles.md`.

## Consequences

- Good: no call-site churn for the 70+ `.shared` users. Signed-out installs need no migration.
  Child kinds (`AccountKind`) are modeled from day one.
- Bad: stores have mutable storage, and a switch must flush and reload all of them in order.
  A missed store leaks data between profiles, so each store gets an isolation test.

## Alternatives considered

- Recreate every store per profile and inject them through the environment: cleaner ownership,
  but touches every call site at once.
- Separate app instances or App Groups per account: not possible on tvOS.
