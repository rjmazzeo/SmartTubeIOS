import Foundation

// MARK: - SessionCookieJar
//
// Saves and restores one account's Google/YouTube web-session cookies (SAPISID and friends,
// set by the OAuthLogin/MergeSession exchange) in a cookie storage. On an account switch
// the outgoing account's cookies are exported and stored with its tokens, the storage is
// cleared of Google/YouTube cookies, and the incoming account's cookies are restored, so
// SAPISIDHASH requests never run as the wrong account.
//
// Covers URLSession's HTTPCookieStorage only. WKWebView's cookie store is separate and is
// isolated per profile on iOS in a later phase; tvOS has no WebKit.

public enum SessionCookieJar {

    /// Domains whose cookies belong to the signed-in account.
    static let accountDomains = ["google.com", "youtube.com"]

    static func isAccountCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return accountDomains.contains { domain == $0 || domain.hasSuffix(".\($0)") }
    }

    /// The account cookies in `storage`, encoded as a property list; nil if there are none.
    public static func export(from storage: HTTPCookieStorage = .shared) -> Data? {
        let properties: [[String: Any]] = (storage.cookies ?? []).filter(isAccountCookie).compactMap { cookie in
            guard let props = cookie.properties else { return nil }
            return Dictionary(uniqueKeysWithValues: props.map { ($0.key.rawValue, $0.value) })
        }
        guard !properties.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0)
    }

    /// Removes every account cookie from `storage`.
    public static func clear(in storage: HTTPCookieStorage = .shared) {
        for cookie in (storage.cookies ?? []).filter(isAccountCookie) {
            storage.deleteCookie(cookie)
        }
    }

    /// Adds the cookies in `data` (from `export`) to `storage`. Expired cookies are skipped
    /// by HTTPCookieStorage itself.
    public static func restore(_ data: Data?, into storage: HTTPCookieStorage = .shared) {
        guard let data,
            let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [[String: Any]]
        else { return }
        for raw in list {
            let props = Dictionary(uniqueKeysWithValues: raw.map { (HTTPCookiePropertyKey($0.key), $0.value) })
            if let cookie = HTTPCookie(properties: props) {
                storage.setCookie(cookie)
            }
        }
    }
}
