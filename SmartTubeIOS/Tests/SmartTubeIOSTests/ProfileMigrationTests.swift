import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ProfileMigration (multi-account plan, Phase 3)
//
// Fully isolated: a unique legacy-defaults suite, Keychain service, registry suite, temp
// Documents directory and fake iCloud store per test. The Gaia ID resolver is a closure, so
// no network is involved.

private final class FakeICloud: KeyValueSyncStoring {
    var values: [String: Data] = [:]
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ data: Data?, forKey key: String) { values[key] = data }
}

@MainActor
private final class Fixture {
    let legacySuite = "test-migration-legacy-\(UUID().uuidString)"
    let registrySuite = "test-migration-registry-\(UUID().uuidString)"
    let keychainService = "test-migration-kc-\(UUID().uuidString)"
    let gaia = "gaia-\(UUID().uuidString)"
    let documents = FileManager.default.temporaryDirectory.appendingPathComponent("migration-\(UUID().uuidString)")
    let iCloud = FakeICloud()
    let legacyDefaults: UserDefaults
    let registry: AccountRegistry

    init() throws {
        legacyDefaults = try #require(UserDefaults(suiteName: legacySuite))
        registry = AccountRegistry(suiteName: registrySuite, keychainService: keychainService)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    }

    var profile: ProfileID { ProfileID(rawValue: gaia) }
    var target: ProfileStorage { ProfileStorage(profile: profile) }

    func migration() -> ProfileMigration {
        ProfileMigration(
            legacyDefaults: legacyDefaults, keychainService: keychainService, registry: registry,
            documents: documents, iCloud: iCloud)
    }

    func signInLegacy() async {
        let legacy = TokenManager(keychainService: keychainService, profile: .signedOut)
        await legacy.setToken(
            access: "access", refresh: "refresh", expiry: nil, accountName: "Alice",
            avatarURL: URL(string: "https://example.com/a.jpg"))
        await legacy.setSAPISID("sapisid")
        await legacy.setPageId("brand-1")
    }

    func cleanUp() {
        for suite in [legacySuite, registrySuite] + [target.defaultsSuiteName].compactMap({ $0 }) {
            UserDefaults.standard.removePersistentDomain(forName: suite)
        }
        TokenManager.deleteAll(keychainService: keychainService, profile: .signedOut)
        TokenManager.deleteAll(keychainService: keychainService, profile: profile)
        try? FileManager.default.removeItem(at: documents)
    }
}

@MainActor
@Suite("ProfileMigration", .serialized)
struct ProfileMigrationTests {

    @Test("signed out: nothing moves and the migration completes")
    func signedOut() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        f.legacyDefaults.set(Data("x".utf8), forKey: AppSettings.defaultsKey)
        var resolverCalled = false

        let outcome = await f.migration().run { _ in
            resolverCalled = true
            return nil
        }

        #expect(outcome == .signedOut)
        #expect(!resolverCalled)
        #expect(f.legacyDefaults.data(forKey: AppSettings.defaultsKey) == Data("x".utf8))
        #expect(await f.migration().run { _ in nil } == .alreadyDone)
    }

    @Test("signed in: tokens, registry, user data, downloads and iCloud values move to the account")
    func signedIn() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        await f.signInLegacy()
        for key in ProfileStorage.userDataKeys { f.legacyDefaults.set(Data(key.utf8), forKey: key) }
        f.legacyDefaults.set("keep", forKey: "unrelated_key")
        let legacyDownloads = ProfileStorage(profile: .signedOut).downloadsDirectory(documents: f.documents)
        try FileManager.default.createDirectory(at: legacyDownloads, withIntermediateDirectories: true)
        try Data("mp4".utf8).write(to: legacyDownloads.appendingPathComponent("v1.mp4"))
        f.iCloud.values[SyncableStore.subscriptions.rawValue] = Data("subs".utf8)

        let outcome = await f.migration().run { snapshot in
            #expect(snapshot.refreshToken == "refresh")
            return f.gaia
        }

        #expect(outcome == .migrated(f.profile))
        // Tokens: copied to the account, legacy items gone.
        let tokens = TokenManager(keychainService: f.keychainService, profile: f.profile).initialSnapshot
        #expect(tokens.refreshToken == "refresh")
        #expect(tokens.sapisid == "sapisid")
        #expect(tokens.pageId == "brand-1")
        let legacyAfter = TokenManager(keychainService: f.keychainService, profile: .signedOut).initialSnapshot
        #expect(legacyAfter.refreshToken == nil)
        // Registry: account saved and active.
        let saved = try #require(await f.registry.account(for: f.profile))
        #expect(saved.name == "Alice")
        #expect(saved.lastPageId == "brand-1")
        #expect(await f.registry.activeProfile == f.profile)
        // User data: moved; unrelated keys stay.
        for key in ProfileStorage.userDataKeys {
            #expect(f.target.defaults.data(forKey: key) == Data(key.utf8))
            #expect(f.legacyDefaults.object(forKey: key) == nil)
        }
        #expect(f.legacyDefaults.string(forKey: "unrelated_key") == "keep")
        // Downloads: moved.
        let moved = f.target.downloadsDirectory(documents: f.documents).appendingPathComponent("v1.mp4")
        #expect(FileManager.default.fileExists(atPath: moved.path))
        #expect(!FileManager.default.fileExists(atPath: legacyDownloads.path))
        // iCloud: copied, legacy kept for older app versions.
        #expect(f.iCloud.values[SyncableStore.subscriptions.key(prefix: f.target.iCloudKeyPrefix)] == Data("subs".utf8))
        #expect(f.iCloud.values[SyncableStore.subscriptions.rawValue] == Data("subs".utf8))
    }

    @Test("Gaia ID unavailable: nothing changes and the migration is deferred")
    func deferredWhenOffline() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        await f.signInLegacy()
        f.legacyDefaults.set(Data("s".utf8), forKey: AppSettings.defaultsKey)
        struct Offline: Error {}

        #expect(await f.migration().run { _ in throw Offline() } == .deferred)
        #expect(await f.migration().run { _ in nil } == .deferred)

        #expect(!f.migration().isCompleted)
        let legacyAfter = TokenManager(keychainService: f.keychainService, profile: .signedOut).initialSnapshot
        #expect(legacyAfter.refreshToken == "refresh")
        #expect(f.legacyDefaults.data(forKey: AppSettings.defaultsKey) == Data("s".utf8))
        #expect(await f.registry.accounts.isEmpty)
    }

    @Test("an interrupted run completes on the next launch without overwriting moved data")
    func resumesAfterInterruption() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        await f.signInLegacy()
        // Simulate a crash after settings moved but before the rest: the target already has
        // the settings, the legacy store has only the queue left.
        f.target.defaults.set(Data("moved-settings".utf8), forKey: AppSettings.defaultsKey)
        f.legacyDefaults.set(Data("queue".utf8), forKey: CurrentQueueStore.defaultsKey)

        #expect(await f.migration().run { _ in f.gaia } == .migrated(f.profile))
        #expect(f.target.defaults.data(forKey: AppSettings.defaultsKey) == Data("moved-settings".utf8))
        #expect(f.target.defaults.data(forKey: CurrentQueueStore.defaultsKey) == Data("queue".utf8))
        #expect(await f.migration().run { _ in f.gaia } == .alreadyDone)
    }

    @Test("migrating an account that is already saved does not duplicate it")
    func noDuplicateAccount() async throws {
        let f = try Fixture()
        defer { f.cleanUp() }
        await f.registry.upsert(SavedAccount(id: f.profile, name: "Alice"))
        await f.signInLegacy()

        _ = await f.migration().run { _ in f.gaia }
        #expect(await f.registry.accounts.count == 1)
    }
}
