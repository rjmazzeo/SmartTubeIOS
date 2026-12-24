import Foundation

// MARK: - ProfileBootstrap
//
// Decides which profile the app launches as, before any store or service exists. Call it
// first in `App.init`: the shared stores, SettingsStore and AuthService take their initial
// storage from `ActiveProfile.shared` when they are created.
//
// Until the one-time migration has completed, the app launches as the signed-out profile,
// whose storage is the legacy app-wide layout, so a not-yet-migrated install behaves exactly
// as it did before multi-account support.

public enum ProfileBootstrap {

    @discardableResult
    public static func activateLaunchProfile(defaults: UserDefaults = .standard) -> ProfileStorage {
        let migrated = defaults.bool(forKey: ProfileMigration.completedKey)
        let profile = migrated ? AccountRegistry.storedActiveProfile(in: defaults) : .signedOut
        let storage = ProfileStorage(profile: profile)
        ActiveProfile.shared.setKind(AccountRegistry.storedKind(of: profile, in: defaults))
        ActiveProfile.shared.activate(storage)
        return storage
    }
}
