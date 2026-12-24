import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Account switching (multi-account plan, Phase 4)
//
// No network: seeded accounts have names and Brand Account IDs but no tokens, so AuthService
// never starts a refresh, user-info or cookie request. Every profile ID is random and its
// Keychain items, UserDefaults suites and cookies are removed afterwards; the shared
// ActiveProfile/ActiveChannel/stores are returned to the signed-out profile.

@Suite("SessionCookieJar", .serialized)
struct SessionCookieJarTests {

    private func cookie(_ name: String, domain: String) throws -> HTTPCookie {
        try #require(
            HTTPCookie(properties: [
                .name: name, .value: "v-\(name)", .domain: domain, .path: "/",
                .expires: Date(timeIntervalSinceNow: 3_600),
            ]))
    }

    @Test("exports, clears and restores only Google/YouTube cookies")
    func roundTrip() throws {
        let storage = HTTPCookieStorage.sharedCookieStorage(
            forGroupContainerIdentifier: "test-jar-\(UUID().uuidString)")
        storage.setCookie(try cookie("SAPISID", domain: ".youtube.com"))
        storage.setCookie(try cookie("SID", domain: ".google.com"))
        storage.setCookie(try cookie("other", domain: "example.com"))

        let saved = SessionCookieJar.export(from: storage)
        SessionCookieJar.clear(in: storage)
        #expect(storage.cookies?.map(\.name) == ["other"])

        SessionCookieJar.restore(saved, into: storage)
        #expect(Set(storage.cookies?.map(\.name) ?? []) == ["SAPISID", "SID", "other"])
    }

    @Test("matches subdomains but not look-alike domains")
    func domainMatching() throws {
        #expect(SessionCookieJar.isAccountCookie(try cookie("a", domain: "accounts.google.com")))
        #expect(SessionCookieJar.isAccountCookie(try cookie("b", domain: ".youtube.com")))
        #expect(!SessionCookieJar.isAccountCookie(try cookie("c", domain: "notyoutube.com")))
    }

    @Test("exports nothing when there are no account cookies")
    func emptyExport() {
        let storage = HTTPCookieStorage.sharedCookieStorage(
            forGroupContainerIdentifier: "test-jar-\(UUID().uuidString)")
        #expect(SessionCookieJar.export(from: storage) == nil)
    }
}

@Suite("ProfileBootstrap", .serialized)
struct ProfileBootstrapTests {

    @Test("launches as signed out until the migration has completed, then as the registry's active profile")
    func launchProfile() async throws {
        let suite = "test-bootstrap-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let account = ProfileID(rawValue: "boot-\(UUID().uuidString)")
        defer {
            UserDefaults.standard.removePersistentDomain(forName: suite)
            ActiveProfile.shared.activate(ProfileStorage(profile: .signedOut))
        }
        let registry = AccountRegistry(suiteName: suite, keychainService: "test-bootstrap-kc")
        await registry.upsert(SavedAccount(id: account, name: "A"))
        await registry.setActive(account)

        #expect(ProfileBootstrap.activateLaunchProfile(defaults: defaults).profile == .signedOut)

        defaults.set(true, forKey: ProfileMigration.completedKey)
        #expect(ProfileBootstrap.activateLaunchProfile(defaults: defaults).profile == account)
        #expect(ActiveProfile.shared.current.profile == account)
    }
}

@MainActor
@Suite("AuthService — account switching", .serialized)
struct AccountSwitchingTests {

    private let registrySuite = "test-switch-registry-\(UUID().uuidString)"
    private let alice = ProfileID(rawValue: "alice-\(UUID().uuidString)")
    private let bob = ProfileID(rawValue: "bob-\(UUID().uuidString)")

    private func makeAuth() async -> AuthService {
        let registry = AccountRegistry(suiteName: registrySuite, keychainService: TokenManager.defaultKeychainService)
        for (id, name, pageId) in [(alice, "Alice", "alice-brand"), (bob, "Bob", nil)] {
            let tokens = TokenManager(profile: id)
            await tokens.setToken(access: nil, refresh: nil, expiry: nil, accountName: name, avatarURL: nil)
            await tokens.setPageId(pageId)
            await registry.upsert(SavedAccount(id: id, name: name))
        }
        // Keep the real WebKit cookie store out of unit tests.
        return AuthService(registry: registry, webCookies: WebSessionCookies(includesWebKit: false))
    }

    private func cleanUp(_ auth: AuthService) async {
        await auth.activate(profile: .signedOut)
        for id in [alice, bob] {
            TokenManager.deleteAll(profile: id)
            UserDefaults.standard.removePersistentDomain(forName: ProfileStorage(profile: id).defaultsSuiteName ?? "")
        }
        UserDefaults.standard.removePersistentDomain(forName: registrySuite)
        for cookie in HTTPCookieStorage.shared.cookies ?? [] where cookie.name.hasPrefix("test-switch") {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
    }

    @Test("switching loads the other account's identity, Brand Account and stores")
    func switchLoadsIdentity() async {
        let auth = await makeAuth()
        await auth.activate(profile: alice)
        #expect(auth.activeProfile == alice)
        #expect(auth.accountName == "Alice")
        #expect(auth.activePageId == "alice-brand")
        #expect(ActiveChannel.shared.pageId == "alice-brand")
        #expect(ActiveProfile.shared.current.profile == alice)

        await auth.switchTo(account: bob)
        #expect(auth.activeProfile == bob)
        #expect(auth.accountName == "Bob")
        #expect(auth.activePageId == nil)
        #expect(ActiveChannel.shared.pageId == nil)
        #expect(ActiveProfile.shared.current.profile == bob)
        #expect(auth.accounts.map(\.id) == [alice, bob])
        await cleanUp(auth)
    }

    @Test("each account keeps its own web-session cookies")
    func cookiesFollowTheAccount() async throws {
        let auth = await makeAuth()
        await auth.activate(profile: alice)
        let aliceCookie = try #require(
            HTTPCookie(properties: [
                .name: "test-switch-SAPISID", .value: "alice", .domain: ".youtube.com", .path: "/",
                .expires: Date(timeIntervalSinceNow: 3_600),
            ]))
        HTTPCookieStorage.shared.setCookie(aliceCookie)

        await auth.switchTo(account: bob)
        #expect(!(HTTPCookieStorage.shared.cookies ?? []).contains { $0.name == "test-switch-SAPISID" })

        await auth.switchTo(account: alice)
        let restored = (HTTPCookieStorage.shared.cookies ?? []).first { $0.name == "test-switch-SAPISID" }
        #expect(restored?.value == "alice")
        await cleanUp(auth)
    }

    @Test("switching to an account with a Brand Account selects it before the switch")
    func switchToBrandAccount() async {
        let auth = await makeAuth()
        await auth.activate(profile: alice)
        await auth.switchTo(account: bob, pageId: "bob-brand")
        #expect(auth.activePageId == "bob-brand")
        await cleanUp(auth)
    }

    @Test("signing out of the active account removes it and switches to the next one")
    func signOutCurrent() async {
        let auth = await makeAuth()
        await auth.activate(profile: bob)

        await auth.signOutCurrentAccount()

        #expect(auth.activeProfile == alice)
        #expect(auth.accounts.map(\.id) == [alice])
        #expect(TokenManager(profile: bob).initialSnapshot.accountName == nil)
        await cleanUp(auth)
    }

    @Test("signing out of all accounts returns to the signed-out profile")
    func signOutAll() async {
        let auth = await makeAuth()
        await auth.activate(profile: alice)

        await auth.signOutAllAccounts()

        #expect(auth.activeProfile == .signedOut)
        #expect(auth.accounts.isEmpty)
        #expect(!auth.isSignedIn)
        #expect(ActiveProfile.shared.current.profile == .signedOut)
        await cleanUp(auth)
    }
}

@Suite("Profile picker launch policy")
struct ProfilePickerLaunchPolicyTests {

    @Test("appears only when two or more accounts are saved")
    func needsTwoAccounts() {
        #expect(!ProfilePickerLaunchPolicy.shouldShow(accountCount: 0, arguments: []))
        #expect(!ProfilePickerLaunchPolicy.shouldShow(accountCount: 1, arguments: []))
        #expect(ProfilePickerLaunchPolicy.shouldShow(accountCount: 2, arguments: []))
    }

    @Test("stays out of UI tests unless they opt in")
    func uiTestsOptIn() {
        #expect(!ProfilePickerLaunchPolicy.shouldShow(accountCount: 3, arguments: ["--uitesting-signed-in"]))
        #expect(
            ProfilePickerLaunchPolicy.shouldShow(
                accountCount: 3, arguments: ["--uitesting-fake-accounts=3", "--uitesting-profile-picker"]))
    }
}

@Suite("SessionCookieJar — merge")
struct SessionCookieJarMergeTests {

    @Test("keeps one cookie per name, domain and path, preferring the later list")
    func mergePrefersLater() throws {
        func cookie(_ value: String) throws -> HTTPCookie {
            try #require(HTTPCookie(properties: [.name: "SID", .value: value, .domain: ".youtube.com", .path: "/"]))
        }
        let merged = SessionCookieJar.merge([try cookie("old")], [try cookie("new")])
        #expect(merged.map(\.value) == ["new"])
    }

    @Test("encode and decode round-trip")
    func roundTrip() throws {
        let cookie = try #require(
            HTTPCookie(properties: [.name: "SAPISID", .value: "v", .domain: ".youtube.com", .path: "/"]))
        #expect(SessionCookieJar.decode(SessionCookieJar.encode([cookie])).map(\.value) == ["v"])
        #expect(SessionCookieJar.encode([]) == nil)
    }
}
