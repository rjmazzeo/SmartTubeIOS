import Foundation
import os

private let migrationLog = Logger(subsystem: appSubsystem, category: "ProfileMigration")

// MARK: - Key-value store seam

/// The parts of `NSUbiquitousKeyValueStore` the migration uses, so tests can pass a fake.
public protocol KeyValueSyncStoring: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
}

extension NSUbiquitousKeyValueStore: KeyValueSyncStoring {
    public func set(_ data: Data?, forKey key: String) {
        set(data as Any?, forKey: key)
    }
}

// MARK: - ProfileMigration
//
// One-time move from the single-account layout to profiles (multi-account plan, Phase 3).
//
// - Signed out: nothing moves. The signed-out profile already uses the legacy locations.
// - Signed in: the legacy tokens are copied to the account's per-profile Keychain items, the
//   account is registered and made active, every `ProfileStorage.userDataKeys` value moves from
//   `UserDefaults.standard` into the account's suite, `Documents/SmartTubeDownloads` moves to
//   the account's downloads directory, and the legacy iCloud values are copied (not moved:
//   older app versions on other devices still read them) to the account's keys. The legacy
//   Keychain items are deleted last, so an interrupted run simply runs again next launch.
//
// Every step is idempotent. If the account's Gaia ID cannot be resolved (offline), nothing
// changes and the migration is deferred to the next launch; the app keeps running on the
// legacy items meanwhile.
//
// Must only run once the app reads tokens from per-profile items (Phase 4); before that,
// deleting the legacy items would sign the user out.

@MainActor
public struct ProfileMigration {

    public enum Outcome: Equatable, Sendable {
        /// The migration already completed on an earlier launch.
        case alreadyDone
        /// No account was signed in; nothing needed to move.
        case signedOut
        /// The signed-in account's data now lives in this profile.
        case migrated(ProfileID)
        /// The Gaia ID could not be resolved; try again next launch.
        case deferred
    }

    /// Resolves the Gaia ID of the legacy signed-in account (tokeninfo `sub`). Receives the
    /// legacy token snapshot; returns nil or throws when it can't (e.g. offline).
    public typealias GaiaIDResolver = @MainActor (TokenManager.Snapshot) async throws -> String?

    nonisolated static let completedKey = "smarttube_profile_migration_v1"

    private let legacyDefaults: UserDefaults
    private let keychainService: String
    private let registry: AccountRegistry
    private let documents: URL
    private let iCloud: KeyValueSyncStoring
    private let fileManager: FileManager

    public init(
        legacyDefaults: UserDefaults = .standard,
        keychainService: String = TokenManager.defaultKeychainService,
        registry: AccountRegistry = .shared,
        documents: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
        iCloud: KeyValueSyncStoring = NSUbiquitousKeyValueStore.default,
        fileManager: FileManager = .default
    ) {
        self.legacyDefaults = legacyDefaults
        self.keychainService = keychainService
        self.registry = registry
        self.documents = documents
        self.iCloud = iCloud
        self.fileManager = fileManager
    }

    public var isCompleted: Bool { legacyDefaults.bool(forKey: Self.completedKey) }

    public func run(resolveGaiaID: GaiaIDResolver) async -> Outcome {
        guard !isCompleted else { return .alreadyDone }

        let legacy = TokenManager(keychainService: keychainService, profile: .signedOut).initialSnapshot
        guard legacy.refreshToken != nil || legacy.accessToken != nil else {
            markCompleted()
            migrationLog.notice("run() — signed out, nothing to migrate")
            return .signedOut
        }

        let gaiaID: String?
        do {
            gaiaID = try await resolveGaiaID(legacy)
        } catch {
            migrationLog.notice("run() — Gaia ID lookup failed, deferring: \(String(describing: error))")
            return .deferred
        }
        guard let gaiaID, !gaiaID.isEmpty else {
            migrationLog.notice("run() — no Gaia ID, deferring")
            return .deferred
        }

        let target = ProfileStorage(profile: ProfileID(rawValue: gaiaID))
        await copyTokens(legacy, to: target.profile)
        await registry.upsert(
            SavedAccount(
                id: target.profile,
                name: legacy.accountName ?? "",
                avatarURL: legacy.accountAvatarURL,
                lastPageId: legacy.pageId
            ))
        await registry.setActive(target.profile)
        moveUserDefaults(to: target)
        moveDownloads(to: target)
        copyICloudValues(to: target)
        TokenManager.deleteAll(keychainService: keychainService, profile: .signedOut)
        markCompleted()
        migrationLog.notice("run() — migrated the signed-in account to its profile")
        return .migrated(target.profile)
    }

    // MARK: - Steps

    private func copyTokens(_ legacy: TokenManager.Snapshot, to profile: ProfileID) async {
        let tokens = TokenManager(keychainService: keychainService, profile: profile)
        await tokens.setToken(
            access: legacy.accessToken,
            refresh: legacy.refreshToken,
            expiry: legacy.tokenExpiry,
            accountName: legacy.accountName,
            avatarURL: legacy.accountAvatarURL
        )
        await tokens.setSAPISID(legacy.sapisid)
        await tokens.setPageId(legacy.pageId)
    }

    /// Moves each user-data key that still exists in the legacy defaults. A key already
    /// present in the target (from an interrupted earlier run) is not overwritten.
    private func moveUserDefaults(to target: ProfileStorage) {
        let destination = target.defaults
        for key in ProfileStorage.userDataKeys {
            guard let value = legacyDefaults.object(forKey: key) else { continue }
            if destination.object(forKey: key) == nil {
                destination.set(value, forKey: key)
            }
            legacyDefaults.removeObject(forKey: key)
        }
    }

    /// Moves the legacy downloads directory. `DownloadStore.loadManifest` re-points manifest
    /// entries whose stored file URL no longer exists, so the manifest needs no rewrite.
    private func moveDownloads(to target: ProfileStorage) {
        let source = ProfileStorage(profile: .signedOut).downloadsDirectory(documents: documents)
        let destination = target.downloadsDirectory(documents: documents)
        guard fileManager.fileExists(atPath: source.path),
            !fileManager.fileExists(atPath: destination.path)
        else { return }
        do {
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: source, to: destination)
        } catch {
            migrationLog.error("moveDownloads() failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func copyICloudValues(to target: ProfileStorage) {
        let legacyPrefix = ProfileStorage(profile: .signedOut).iCloudKeyPrefix
        for store in SyncableStore.allCases {
            let destinationKey = store.key(prefix: target.iCloudKeyPrefix)
            guard iCloud.data(forKey: destinationKey) == nil,
                let value = iCloud.data(forKey: store.key(prefix: legacyPrefix))
            else { continue }
            iCloud.set(value, forKey: destinationKey)
        }
    }

    private func markCompleted() {
        legacyDefaults.set(true, forKey: Self.completedKey)
    }
}
