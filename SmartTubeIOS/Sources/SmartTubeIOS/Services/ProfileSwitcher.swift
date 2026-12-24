import Foundation
import SmartTubeIOSCore

// MARK: - ProfileSwitcher
//
// Moves every user-data store to another profile's storage, in a fixed order: settings
// first (other stores' readers may depend on them), the shared stores next, iCloud keys,
// and finally `ActiveProfile`, whose `activeProfileDidChange` notification tells the UI
// the switch is complete. Adding a store means adding it here; StoreProfileSwitchTests
// checks each store keeps profiles apart.

@MainActor
public final class ProfileSwitcher {

    /// The app's settings store. It is created per app (not a singleton), so the app entry
    /// point hands it over via `AuthService.startProfileServices(settingsStore:)`.
    public weak var settingsStore: SettingsStore?

    /// Runs before an account switch changes anything, e.g. to stop playback that belongs
    /// to the outgoing account. Set by the app entry point.
    public var willSwitch: (@MainActor () -> Void)?

    public init() {}

    public func activate(_ storage: ProfileStorage) async {
        settingsStore?.activate(storage)
        LocalWatchHistoryStore.shared.activate(storage)
        WatchLaterMembershipStore.shared.activate(storage)
        await LocalSubscriptionStore.shared.activate(storage)
        await RSSFeedStore.shared.activate(storage)
        await SearchHistoryStore.shared.activate(storage)
        await VideoStateStore.shared.activate(storage)
        await CurrentQueueStore.shared.activate(storage)
        #if ENABLE_DOWNLOADS
        DownloadStore.shared.activate(storage)
        #endif
        await iCloudSyncManager.shared.activate(storage)
        ActiveProfile.shared.activate(storage)
    }
}
