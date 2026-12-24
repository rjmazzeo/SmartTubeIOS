> status: current (2026-12-23)

# How to test with multiple accounts

**When to use:** checking account switching, the tvOS "Who's watching?" picker, sign-out, or the
one-time profile migration. Background: `docs/architecture.md#accounts-and-profiles`.

## Without real accounts (UI only)

Launch arguments seed fake accounts in memory (never saved; their tokens are empty, so switching
to one shows it as signed out):

| Argument | Effect |
|---|---|
| `--uitesting-fake-accounts=N` | `AuthService.accounts` holds N fake accounts; the real registry and migration are skipped. |
| `--uitesting-profile-picker` | Lets the tvOS picker appear under UI testing (it is suppressed for any other `--uitesting*` run). |

```bash
xcrun simctl launch <TV_SIM_UDID> com.rjmazzeo.smarttube.tv --uitesting-fake-accounts=3 --uitesting-profile-picker
```

## With real accounts (Apple TV or simulator)

1. Settings › Accounts & Channels › **Add Account**, enter the code at yt.be/activate with account A.
2. Repeat with account B. B becomes active; A is listed with "Switch to this account".
3. Check after each switch: Home/Subscriptions are the active account's, Settings values and History
   are per account, and (iOS) a playing video stops.
4. Relaunch with 2+ accounts saved: tvOS shows "Who's watching?" with the last-used account focused.
5. **Sign Out of <account>** removes it and switches to the next one; its local data stays on the
   device and returns if it signs in again.

## Migration of an existing install

Install a build from before multi-account support, sign in, then install the new build. On first
launch `ProfileMigration` logs `migrated the signed-in account to its profile` (category
`ProfileMigration`, see `device-logs.md`). Offline at launch it logs `deferring` and retries next
launch; the app keeps working on the legacy items meanwhile.
