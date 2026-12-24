import Foundation

// MARK: - SessionCookieJar
//
// Saves and restores one account's Google/YouTube web-session cookies (SAPISID and friends,
// set by the OAuthLogin/MergeSession exchange) in a cookie storage. On an account switch
// the outgoing account's cookies are exported and stored with its tokens, the storage is
// cleared of Google/YouTube cookies, and the incoming account's cookies are restored, so
// SAPISIDHASH requests never run as the wrong account.
//
// Covers URLSession's HTTPCookieStorage. On platforms with WebKit, WebSessionCookies (app
// target) also includes WKWebsiteDataStore.default()'s cookies in the same saved set.

public enum SessionCookieJar {

    /// Domains whose cookies belong to the signed-in account.
    static let accountDomains = ["google.com", "youtube.com"]

    /// Whether `cookie` belongs to the signed-in account (google.com / youtube.com and subdomains).
    public static func isAccountCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        return accountDomains.contains { domain == $0 || domain.hasSuffix(".\($0)") }
    }

    /// The account cookies in `storage`, encoded as a property list; nil if there are none.
    public static func export(from storage: HTTPCookieStorage = .shared) -> Data? {
        encode((storage.cookies ?? []).filter(isAccountCookie))
    }

    /// Removes every account cookie from `storage`.
    public static func clear(in storage: HTTPCookieStorage = .shared) {
        for cookie in (storage.cookies ?? []).filter(isAccountCookie) {
            storage.deleteCookie(cookie)
        }
    }

    /// Adds the cookies in `data` (from `export`/`encode`) to `storage`.
    public static func restore(_ data: Data?, into storage: HTTPCookieStorage = .shared) {
        for cookie in decode(data) {
            storage.setCookie(cookie)
        }
    }

    // MARK: - Encoding

    /// Encodes cookies as a binary property list; nil when `cookies` is empty.
    public static func encode(_ cookies: [HTTPCookie]) -> Data? {
        let properties: [[String: Any]] = cookies.compactMap { cookie in
            guard let props = cookie.properties else { return nil }
            return Dictionary(uniqueKeysWithValues: props.map { ($0.key.rawValue, $0.value) })
        }
        guard !properties.isEmpty else { return nil }
        return try? PropertyListSerialization.data(fromPropertyList: properties, format: .binary, options: 0)
    }

    /// Decodes cookies from `encode`; skips malformed entries.
    public static func decode(_ data: Data?) -> [HTTPCookie] {
        guard let data,
            let list = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [[String: Any]]
        else { return [] }
        return list.compactMap { raw in
            let properties = raw.map { (HTTPCookiePropertyKey($0.key), $0.value) }
            return HTTPCookie(properties: Dictionary(uniqueKeysWithValues: properties))
        }
    }

    /// Merges cookie lists, keeping the last one for each name + domain + path.
    public static func merge(_ lists: [HTTPCookie]...) -> [HTTPCookie] {
        var byKey: [String: HTTPCookie] = [:]
        var order: [String] = []
        for cookie in lists.joined() {
            let key = "\(cookie.name)|\(cookie.domain)|\(cookie.path)"
            if byKey[key] == nil { order.append(key) }
            byKey[key] = cookie
        }
        return order.compactMap { byKey[$0] }
    }
}
