import Foundation
import SmartTubeIOSCore

#if canImport(WebKit)
import WebKit
#endif

// MARK: - WebSessionCookies
//
// One account's Google/YouTube web-session cookies across every cookie store the app uses:
// URLSession's HTTPCookieStorage and, where WebKit exists (iOS, Catalyst), the default
// WKWebsiteDataStore that the IFrame player, Shorts player, BotGuard and the HLS extractor
// share. On an account switch AuthService saves the outgoing account's set, clears both
// stores and restores the incoming account's set, so neither the player nor SAPISIDHASH
// requests can run as the previous account (multi-account plan, Phase 6).
//
// The players also copy HTTPCookieStorage's cookies into WebKit before each load; this
// covers the cookies YouTube sets inside the web view itself, which that copy never removes.

@MainActor
struct WebSessionCookies {

    /// Whether WebKit's cookie store is included. Unit tests turn it off so they never
    /// touch the real WebKit cookie store.
    var includesWebKit = true

    /// The active account's cookies from all stores, encoded for the Keychain; nil if none.
    func export() async -> Data? {
        let urlSession = (HTTPCookieStorage.shared.cookies ?? []).filter(SessionCookieJar.isAccountCookie)
        // WebKit last: it holds the newest values for cookies YouTube refreshed in the player.
        return SessionCookieJar.encode(SessionCookieJar.merge(urlSession, await webKitAccountCookies()))
    }

    /// Removes every account cookie from all stores.
    func clear() async {
        SessionCookieJar.clear()
        #if canImport(WebKit)
        guard includesWebKit else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await webKitAccountCookies() {
            await store.deleteCookie(cookie)
        }
        #endif
    }

    /// Restores a saved set into all stores.
    func restore(_ data: Data?) async {
        let cookies = SessionCookieJar.decode(data)
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
        #if canImport(WebKit)
        guard includesWebKit else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in cookies {
            await store.setCookie(cookie)
        }
        #endif
    }

    private func webKitAccountCookies() async -> [HTTPCookie] {
        #if canImport(WebKit)
        guard includesWebKit else { return [] }
        return await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter(SessionCookieJar.isAccountCookie)
        #else
        []
        #endif
    }
}
