import Foundation
import os

private let registryLog = Logger(subsystem: appSubsystem, category: "AccountRegistry")

// MARK: - AccountRegistry
//
// The list of profiles saved on this device and which one is active. Non-secret, so it is
// JSON in UserDefaults.standard (app-wide, never per profile). Tokens stay in the Keychain
// via TokenManager; removing an account deletes its Keychain items too.

public actor AccountRegistry {

    public static let shared = AccountRegistry()

    struct State: Codable, Equatable {
        var accounts: [SavedAccount] = []
        var activeProfile: ProfileID = .signedOut
    }

    static let defaultsKey = "smarttube_account_registry"

    private let defaults: UserDefaults
    private let keychainService: String
    private var state: State

    /// - Parameters:
    ///   - defaults: where the registry is stored; tests pass an isolated suite.
    ///   - keychainService: whose Keychain items `remove` deletes; tests pass a unique service.
    public init(defaults: UserDefaults = .standard, keychainService: String = TokenManager.defaultKeychainService) {
        self.defaults = defaults
        self.keychainService = keychainService
        if let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? JSONDecoder().decode(State.self, from: data)
        {
            state = decoded
        } else {
            state = State()
        }
    }

    /// Test initializer: an isolated registry in the `suiteName` UserDefaults suite. Takes the
    /// suite name (Sendable) rather than a UserDefaults so it can be called from any isolation.
    init(suiteName: String, keychainService: String) {
        self.init(defaults: UserDefaults(suiteName: suiteName) ?? .standard, keychainService: keychainService)
    }

    /// The active profile stored in `defaults`, read synchronously at launch before any
    /// store or service is created (see `ProfileBootstrap`).
    public nonisolated static func storedActiveProfile(in defaults: UserDefaults = .standard) -> ProfileID {
        guard let data = defaults.data(forKey: defaultsKey),
            let state = try? JSONDecoder().decode(State.self, from: data)
        else { return .signedOut }
        return state.activeProfile
    }

    /// The saved kind of `profile`, read synchronously at launch; `.standard` if unknown.
    public nonisolated static func storedKind(of profile: ProfileID, in defaults: UserDefaults) -> AccountKind {
        guard let data = defaults.data(forKey: defaultsKey),
            let state = try? JSONDecoder().decode(State.self, from: data)
        else { return .standard }
        return state.accounts.first { $0.id == profile }?.kind ?? .standard
    }

    // MARK: - Reads

    /// Saved profiles in the order they were added.
    public var accounts: [SavedAccount] { state.accounts }

    /// The active profile; `.signedOut` when no account is saved.
    public var activeProfile: ProfileID { state.activeProfile }

    public func account(for id: ProfileID) -> SavedAccount? {
        state.accounts.first { $0.id == id }
    }

    /// Kid profiles that use `parent`'s session.
    public func kidProfiles(of parent: ProfileID) -> [SavedAccount] {
        state.accounts.filter { $0.kind.parent == parent }
    }

    // MARK: - Mutations

    /// Adds `account`, or updates the saved one with the same ID (signing in again with an
    /// account that is already saved must not create a duplicate). Keeps the original
    /// `addedAt` so the switcher order stays stable.
    public func upsert(_ account: SavedAccount) {
        if let index = state.accounts.firstIndex(where: { $0.id == account.id }) {
            var updated = account
            updated.addedAt = state.accounts[index].addedAt
            state.accounts[index] = updated
        } else {
            state.accounts.append(account)
        }
        persist()
    }

    /// Marks `profile` active. Ignored for a profile that isn't saved (other than `.signedOut`).
    public func setActive(_ profile: ProfileID) {
        guard profile.isSignedOut || account(for: profile) != nil else {
            registryLog.error("setActive() — unknown profile, ignoring")
            return
        }
        state.activeProfile = profile
        persist()
    }

    /// Removes `id`, its kid profiles and their Keychain items. If the active profile was
    /// removed, the first remaining profile becomes active, or `.signedOut` if none is left.
    /// - Returns: the active profile after removal.
    @discardableResult
    public func remove(_ id: ProfileID) -> ProfileID {
        let removed = state.accounts.filter { $0.id == id || $0.kind.parent == id }.map(\.id)
        guard !removed.isEmpty else { return state.activeProfile }
        state.accounts.removeAll { removed.contains($0.id) }
        for profile in removed {
            TokenManager.deleteAll(keychainService: keychainService, profile: profile)
        }
        if removed.contains(state.activeProfile) {
            state.activeProfile = state.accounts.first?.id ?? .signedOut
        }
        persist()
        return state.activeProfile
    }

    /// Removes every saved profile and its Keychain items; the app goes back to `.signedOut`.
    public func removeAll() {
        for account in state.accounts {
            TokenManager.deleteAll(keychainService: keychainService, profile: account.id)
        }
        state = State()
        persist()
    }

    // MARK: - Persistence

    private func persist() {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.defaultsKey)
        } catch {
            registryLog.error("persist() failed: \(String(describing: error), privacy: .public)")
        }
    }
}
