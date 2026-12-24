import Foundation
import SmartTubeIOSCore

// MARK: - Multiple accounts
//
// Each Google account is a profile (docs/superpowers/plans/2026-12-23-multi-account-profiles.md).
// The observable auth state (`accessToken`, `accountName`, `channels`, ...) always describes the
// active account; switching swaps tokens, web-session cookies and every user-data store.
//
// Feeds reload because `accessToken` changes (the app's `onChange(of: accessToken)` pushes it
// to the API and BrowseViewModel). An account switch deliberately does not post
// `activeChannelDidChange`: a listener could reload before the new token reached the API.

extension AuthService {

    // MARK: - Launch

    /// Call once from the app entry point's `.task`. Hands over the settings store, runs the
    /// one-time profile migration if it hasn't completed, and loads the saved accounts.
    /// Not called from `init` so tests that create an AuthService never touch the network.
    public func startProfileServices(settingsStore: SettingsStore) async {
        profileSwitcher.settingsStore = settingsStore
        // UI tests seeded fake accounts in init; leave the real registry alone.
        guard !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix(Self.fakeAccountsArgument) }) else {
            return
        }
        await migrateIfNeeded()
        await refreshAccounts()
    }

    func migrateIfNeeded() async {
        if let running = migrationTask {
            await running.value
            return
        }
        let task = Task { await runMigration() }
        migrationTask = task
        await task.value
        migrationTask = nil
    }

    private func runMigration() async {
        let migration = ProfileMigration(registry: registry)
        guard !migration.isCompleted else { return }
        let outcome = await migration.run { [weak self] _ in
            guard let self else { return nil }
            return try await self.fetchGaiaID(token: try await self.validAccessToken())
        }
        authLog.notice("migrateIfNeeded() — \(String(describing: outcome))")
        guard case .migrated(let profile) = outcome else { return }
        // Same account, so tokens and cookies stay as they are; only where they're stored
        // changes. Save the in-memory tokens too, in case a refresh ran during the migration.
        tokenManager = TokenManager(profile: profile)
        activeProfile = profile
        gaiaId = profile.rawValue
        saveToKeychain()
        await tokenManager.setSAPISID(sapisid)
        await tokenManager.setPageId(activePageId)
        await profileSwitcher.activate(ProfileStorage(profile: profile))
    }

    // MARK: - Sign-in

    /// Registers the account behind a fresh device-code grant and switches to it. Signing in
    /// again with an already-saved account refreshes its tokens instead of adding a duplicate.
    func completeSignIn(with grant: TokenGrant) async throws {
        // A sign-in must land in a per-profile layout. The migration normally completed at
        // launch; this only matters if it was deferred (offline) and the user adds an account.
        await migrateIfNeeded()

        let gaia = try await retryWithBackoff { [self] in try await fetchGaiaID(token: grant.accessToken) }
        guard let gaia else { throw AuthError.tokenExchangeFailed }
        let profile = ProfileID(rawValue: gaia)

        let stored = TokenManager(profile: profile)
        let previous = stored.initialSnapshot
        await stored.setToken(
            access: grant.accessToken,
            refresh: grant.refreshToken ?? previous.refreshToken,
            expiry: grant.expiry,
            accountName: previous.accountName,
            avatarURL: previous.accountAvatarURL
        )
        let existing = await registry.account(for: profile)
        await registry.upsert(
            existing
                ?? SavedAccount(id: profile, name: previous.accountName ?? "", avatarURL: previous.accountAvatarURL))

        await activate(profile: profile)
        try await fetchUserInfo()
        Task { await self.fetchYouTubeWebCookies() }
    }

    // MARK: - Switching

    /// Switches to a saved account, optionally to one of its Brand Accounts (nil = the
    /// account's primary channel, or whichever channel it last used if `pageId` is omitted).
    public func switchTo(account profile: ProfileID, pageId: String?? = .none) async {
        if case .some(let pageId) = pageId {
            await TokenManager(profile: profile).setPageId(pageId)
        }
        guard profile != activeProfile else {
            if case .some(let pageId) = pageId, let channel = channels.first(where: { $0.pageId == pageId }) {
                selectChannel(channel)
            }
            return
        }
        await activate(profile: profile)
    }

    /// Makes `profile` the active one: saves the outgoing account's web cookies, loads the
    /// incoming account's tokens and cookies, and moves every store to its storage.
    func activate(profile: ProfileID) async {
        authLog.notice("activate(profile:) — switching account")
        profileSwitcher.willSwitch?()
        pollTask?.cancel()
        pollTask = nil
        tokenRefreshTask?.cancel()
        tokenRefreshTask = nil
        pendingActivation = nil
        error = nil

        await tokenManager.setWebCookies(await webCookies.export())
        await webCookies.clear()

        let incoming = TokenManager(profile: profile)
        let snapshot = incoming.initialSnapshot
        await webCookies.restore(snapshot.webCookies)
        tokenManager = incoming
        activeProfile = profile
        gaiaId = profile.isSignedOut ? nil : profile.rawValue
        channels = []
        apply(snapshot)

        await registry.setActive(profile)
        await refreshAccounts()
        // Before the stores switch, so the player checks a child's first video.
        ActiveProfile.shared.setKind(await registry.account(for: profile)?.kind ?? .standard)
        await profileSwitcher.activate(ProfileStorage(profile: profile))

        if isSignedIn {
            Task {
                do { try await self.fetchUserInfo() } catch {
                    authLog.error("activate(profile:) — fetchUserInfo failed: \(String(describing: error))")
                }
            }
        }
    }

    // MARK: - Sign-out

    /// Signs out of the active account and removes it; the next saved account (or the
    /// signed-out profile) becomes active. The account's local data stays on the device and
    /// comes back if it signs in again.
    public func signOutCurrentAccount() async {
        let removed = activeProfile
        clearCurrentAccountSession()
        await finishSignOut(removing: removed)
    }

    /// Signs out of every saved account and returns to the signed-out profile.
    public func signOutAllAccounts() async {
        clearCurrentAccountSession()
        await webCookies.clear()
        await registry.removeAll()
        await activate(profile: .signedOut)
    }

    func finishSignOut(removing removed: ProfileID) async {
        guard !removed.isSignedOut else { return }
        // Clear cookies first so `activate` saves nothing for the removed account.
        await webCookies.clear()
        let next = await registry.remove(removed)
        await activate(profile: next)
    }

    // MARK: - Registry bookkeeping

    func refreshAccounts() async {
        accounts = await registry.accounts
        hasLoadedAccounts = true
    }

    /// Records the active account's name, avatar and channel in the registry so the
    /// switcher can show accounts that aren't active.
    func recordActiveAccountDetails(kind: AccountKind? = nil) async {
        guard !activeProfile.isSignedOut, var account = await registry.account(for: activeProfile) else { return }
        if let kind, kind != account.kind {
            authLog.notice("recordActiveAccountDetails() — account kind is now \(String(describing: kind))")
            account.kind = kind
            ActiveProfile.shared.setKind(kind)
        }
        let primary = channels.first(where: \.isPrimary)
        account.name = primary?.name ?? accountName ?? account.name
        account.avatarURL = primary?.avatarURL ?? accountAvatarURL ?? account.avatarURL
        account.lastPageId = activePageId
        await registry.upsert(account)
        await refreshAccounts()
    }
}
