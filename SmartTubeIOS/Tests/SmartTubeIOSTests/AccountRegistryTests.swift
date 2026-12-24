import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - AccountRegistry + per-profile TokenManager (multi-account plan, Phase 1)
//
// Every test uses its own UserDefaults suite and Keychain service, so nothing touches the
// real `com.smarttube.auth` items or the app's registry.

@Suite("AccountRegistry", .serialized)
struct AccountRegistryTests {

    private let suiteName = "test-registry-\(UUID().uuidString)"
    private let keychainService = "test-registry-kc-\(UUID().uuidString)"
    private let alice = ProfileID(rawValue: "111")
    private let bob = ProfileID(rawValue: "222")

    private func makeRegistry() throws -> AccountRegistry {
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return AccountRegistry(defaults: defaults, keychainService: keychainService)
    }

    private func cleanUp() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        for id in [alice, bob, .kid("k", parent: alice)] {
            TokenManager.deleteAll(keychainService: keychainService, profile: id)
        }
    }

    @Test("starts empty and signed out")
    func startsEmpty() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        #expect(await registry.accounts.isEmpty)
        #expect(await registry.activeProfile == .signedOut)
    }

    @Test("upsert adds accounts in order and persists them across instances")
    func upsertPersists() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        await registry.upsert(SavedAccount(id: alice, name: "Alice"))
        await registry.upsert(SavedAccount(id: bob, name: "Bob"))
        await registry.setActive(bob)

        let reloaded = try makeRegistry()
        #expect(await reloaded.accounts.map(\.id) == [alice, bob])
        #expect(await reloaded.activeProfile == bob)
    }

    @Test("upsert of an already-saved account updates it without duplicating or reordering")
    func upsertDeduplicates() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        let added = Date(timeIntervalSince1970: 100)
        await registry.upsert(SavedAccount(id: alice, name: "Alice", addedAt: added))
        await registry.upsert(SavedAccount(id: bob, name: "Bob"))
        await registry.upsert(SavedAccount(id: alice, name: "Alice Renamed", addedAt: Date()))

        let accounts = await registry.accounts
        #expect(accounts.map(\.id) == [alice, bob])
        #expect(accounts.first?.name == "Alice Renamed")
        #expect(accounts.first?.addedAt == added)
    }

    @Test("setActive ignores profiles that are not saved")
    func setActiveIgnoresUnknown() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        await registry.setActive(alice)
        #expect(await registry.activeProfile == .signedOut)
    }

    @Test("removing the active account switches to the next saved one, then to signed out")
    func removeActiveFallsBack() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        await registry.upsert(SavedAccount(id: alice, name: "Alice"))
        await registry.upsert(SavedAccount(id: bob, name: "Bob"))
        await registry.setActive(alice)

        #expect(await registry.remove(alice) == bob)
        #expect(await registry.remove(bob) == .signedOut)
        #expect(await registry.accounts.isEmpty)
    }

    @Test("removing an inactive account keeps the active one")
    func removeInactiveKeepsActive() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        await registry.upsert(SavedAccount(id: alice, name: "Alice"))
        await registry.upsert(SavedAccount(id: bob, name: "Bob"))
        await registry.setActive(alice)

        #expect(await registry.remove(bob) == alice)
    }

    @Test("removing a parent also removes its kid profiles")
    func removeCascadesToKids() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        let kid = ProfileID.kid("k", parent: alice)
        await registry.upsert(SavedAccount(id: alice, name: "Alice"))
        await registry.upsert(SavedAccount(id: kid, name: "Kid", kind: .kidProfile(parent: alice)))
        await registry.upsert(SavedAccount(id: bob, name: "Bob"))
        await registry.setActive(kid)

        #expect(await registry.kidProfiles(of: alice).map(\.id) == [kid])
        #expect(await registry.remove(alice) == bob)
        #expect(await registry.accounts.map(\.id) == [bob])
    }

    @Test("remove deletes only that account's Keychain items")
    func removeDeletesOnlyItsTokens() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        await registry.upsert(SavedAccount(id: alice, name: "Alice"))
        await registry.upsert(SavedAccount(id: bob, name: "Bob"))
        await TokenManager(keychainService: keychainService, profile: alice)
            .setToken(access: "a", refresh: "ra", expiry: nil, accountName: "Alice", avatarURL: nil)
        await TokenManager(keychainService: keychainService, profile: bob)
            .setToken(access: "b", refresh: "rb", expiry: nil, accountName: "Bob", avatarURL: nil)

        await registry.remove(alice)

        #expect(TokenManager(keychainService: keychainService, profile: alice).initialSnapshot.refreshToken == nil)
        #expect(TokenManager(keychainService: keychainService, profile: bob).initialSnapshot.refreshToken == "rb")
    }

    @Test("removeAll clears every account and its tokens and returns to signed out")
    func removeAllClearsEverything() async throws {
        defer { cleanUp() }
        let registry = try makeRegistry()
        await registry.upsert(SavedAccount(id: alice, name: "Alice"))
        await registry.setActive(alice)
        await TokenManager(keychainService: keychainService, profile: alice)
            .setToken(access: "a", refresh: "ra", expiry: nil, accountName: "Alice", avatarURL: nil)

        await registry.removeAll()

        #expect(await registry.accounts.isEmpty)
        #expect(await registry.activeProfile == .signedOut)
        #expect(TokenManager(keychainService: keychainService, profile: alice).initialSnapshot.refreshToken == nil)
    }
}

// MARK: - TokenManager per-profile isolation

@Suite("TokenManager — per-profile Keychain items", .serialized)
struct TokenManagerProfileTests {

    private let service = "test-tm-profile-\(UUID().uuidString)"
    private let alice = ProfileID(rawValue: "111")
    private let bob = ProfileID(rawValue: "222")

    @Test("each profile reads and writes only its own tokens")
    func profilesAreIsolated() async {
        defer {
            for id in [alice, bob, .signedOut] { TokenManager.deleteAll(keychainService: service, profile: id) }
        }
        await TokenManager(keychainService: service, profile: alice)
            .setToken(access: "a", refresh: "ra", expiry: nil, accountName: "Alice", avatarURL: nil)
        await TokenManager(keychainService: service, profile: alice).setPageId("brand-1")

        let bobSnapshot = TokenManager(keychainService: service, profile: bob).initialSnapshot
        #expect(bobSnapshot.accessToken == nil)
        #expect(bobSnapshot.pageId == nil)

        let legacySnapshot = TokenManager(keychainService: service, profile: .signedOut).initialSnapshot
        #expect(legacySnapshot.refreshToken == nil)

        let aliceSnapshot = TokenManager(keychainService: service, profile: alice).initialSnapshot
        #expect(aliceSnapshot.refreshToken == "ra")
        #expect(aliceSnapshot.accountName == "Alice")
        #expect(aliceSnapshot.pageId == "brand-1")
    }

    @Test("legacy items written without a profile are what the signed-out manager reads")
    func legacyItemsMatchDefaultInit() async {
        defer { TokenManager.deleteAll(keychainService: service, profile: .signedOut) }
        await TokenManager(keychainService: service)
            .setToken(access: "x", refresh: "rx", expiry: nil, accountName: nil, avatarURL: nil)
        #expect(TokenManager(keychainService: service, profile: .signedOut).initialSnapshot.refreshToken == "rx")
        #expect(TokenManager(keychainService: service, profile: alice).initialSnapshot.refreshToken == nil)
    }
}
