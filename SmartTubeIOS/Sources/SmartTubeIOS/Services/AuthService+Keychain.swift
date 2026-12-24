import Foundation
import SmartTubeIOSCore

extension AuthService {

    // MARK: - Persistence (delegates to TokenManager)

    func saveToKeychain() {
        let access = accessToken
        let refresh = refreshToken
        let expiry = tokenExpiry
        let name = accountName
        let avatar = accountAvatarURL
        // Capture the manager now: an account switch may replace it before the task runs.
        let manager = tokenManager
        Task {
            await manager.setToken(
                access: access,
                refresh: refresh,
                expiry: expiry,
                accountName: name,
                avatarURL: avatar
            )
        }
    }

    func loadFromKeychain() {
        apply(tokenManager.initialSnapshot)
    }

    /// Makes `snap` (one profile's stored tokens) the in-memory auth state.
    func apply(_ snap: TokenManager.Snapshot) {
        accessToken = snap.accessToken
        refreshToken = snap.refreshToken
        tokenExpiry = snap.tokenExpiry
        accountName = snap.accountName
        accountAvatarURL = snap.accountAvatarURL
        sapisid = snap.sapisid
        activePageId = snap.pageId
        ActiveChannel.shared.set(pageId: snap.pageId)
        // If the stored access token has already expired, clear it so that
        // view observers (e.g. HomeView.task(id: auth.accessToken)) don't fire
        // API requests with a stale token. scheduleProactiveRefresh() will
        // obtain a fresh token and set accessToken once it succeeds.
        if let expiry = tokenExpiry, expiry <= Date() {
            accessToken = nil
        }
        isSignedIn = accessToken != nil || refreshToken != nil
        if isSignedIn { scheduleProactiveRefresh() }
        // If signed in but no SAPISID, attempt to obtain it in the background.
        // Trigger even when accessToken is nil (expired) — fetchYouTubeWebCookies
        // calls validAccessToken() which refreshes the token if needed before
        // making any API requests (OAuthLogin → Multilogin).
        if isSignedIn && sapisid == nil {
            Task { await self.fetchYouTubeWebCookies() }
        }
    }

    /// Whether `manager` still holds the active account's tokens. Async work started for
    /// one account checks this before writing its result, so a switch mid-request never
    /// applies account A's response to account B.
    func isActive(_ manager: TokenManager) -> Bool {
        manager === tokenManager
    }

    func clearKeychain() {
        let manager = tokenManager
        Task { await manager.clearToken() }
    }
}
