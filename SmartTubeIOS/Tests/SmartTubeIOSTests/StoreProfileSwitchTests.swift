import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Store profile switching (multi-account plan, Phase 2)
//
// Every user-data store must keep each profile's data separate: write in A, switch to B →
// B sees defaults/empty, switch back → A's data is intact. A store that leaks here would
// show one person's history, settings or subscriptions to another.
//
// Each test uses fresh random profile IDs and removes their UserDefaults suites afterwards.

/// Two throwaway account profiles whose UserDefaults suites are deleted on `cleanUp()`.
private struct TwoProfiles {
    let a = ProfileStorage(profile: ProfileID(rawValue: "test-a-\(UUID().uuidString)"))
    let b = ProfileStorage(profile: ProfileID(rawValue: "test-b-\(UUID().uuidString)"))

    func cleanUp() {
        for storage in [a, b] {
            if let suite = storage.defaultsSuiteName {
                UserDefaults.standard.removePersistentDomain(forName: suite)
            }
        }
    }
}

private func sampleVideo(_ id: String) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Channel")
}

@Suite("Store profile switching", .serialized)
struct StoreProfileSwitchTests {

    @Test("LocalSubscriptionStore keeps each profile's followed channels separate")
    func localSubscriptions() async {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = LocalSubscriptionStore(suiteName: "unused-\(UUID().uuidString)")

        await store.activate(profiles.a)
        await store.follow(LocalChannel(id: "UC1", title: "One", thumbnailURL: nil))
        await store.activate(profiles.b)
        #expect(await store.allChannels().isEmpty)
        await store.activate(profiles.a)
        #expect(await store.isFollowing("UC1"))
    }

    @Test("SearchHistoryStore keeps each profile's searches separate")
    func searchHistory() async {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = SearchHistoryStore(suiteName: "unused-\(UUID().uuidString)")

        await store.activate(profiles.a)
        await store.add("cats")
        await store.activate(profiles.b)
        #expect(await store.all.isEmpty)
        await store.activate(profiles.a)
        #expect(await store.all.map(\.query) == ["cats"])
    }

    @Test("VideoStateStore keeps each profile's resume positions separate")
    func videoState() async {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = VideoStateStore(suiteName: "unused-\(UUID().uuidString)")

        await store.activate(profiles.a)
        await store.save(videoId: "v1", position: 42, duration: 100)
        await store.activate(profiles.b)
        #expect(await store.state(for: "v1") == nil)
        await store.activate(profiles.a)
        #expect(await store.state(for: "v1")?.position == 42)
    }

    @Test("CurrentQueueStore keeps each profile's queue separate")
    func currentQueue() async {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = CurrentQueueStore(suiteName: "unused-\(UUID().uuidString)")

        await store.activate(profiles.a)
        await store.append(sampleVideo("q1"))
        await store.activate(profiles.b)
        #expect(await store.videos.isEmpty)
        await store.activate(profiles.a)
        #expect(await store.videos.map(\.id) == ["q1"])
    }

    @Test("RSSFeedStore keeps each profile's feeds separate")
    func rssFeeds() async throws {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = RSSFeedStore(suiteName: "unused-\(UUID().uuidString)")
        let url = try #require(URL(string: "https://example.com/feed.xml"))

        await store.activate(profiles.a)
        await store.addFeed(RSSFeedInfo(title: "Feed", feedURL: url))
        await store.activate(profiles.b)
        #expect(await store.allFeeds().isEmpty)
        await store.activate(profiles.a)
        #expect(await store.allFeeds().map(\.feedURL) == [url])
    }

    @MainActor
    @Test("LocalWatchHistoryStore keeps each profile's history separate")
    func localWatchHistory() {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = LocalWatchHistoryStore(defaults: profiles.a.defaults)

        store.record(sampleVideo("h1"))
        store.activate(profiles.b)
        #expect(store.entries.isEmpty)
        store.activate(profiles.a)
        #expect(store.videos.map(\.id) == ["h1"])
    }

    @MainActor
    @Test("WatchLaterMembershipStore keeps each profile's saves separate, including this session's")
    func watchLaterMembership() {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = WatchLaterMembershipStore(defaults: profiles.a.defaults)

        store.markSaved(sampleVideo("w1"), setVideoId: "set-1")
        store.activate(profiles.b)
        #expect(!store.contains("w1"))
        #expect(store.savedVideo("w1") == nil)
        #expect(store.recentlySaved(within: 3_600).isEmpty)
        store.activate(profiles.a)
        #expect(store.contains("w1"))
    }

    @MainActor
    @Test("SettingsStore gives a new profile factory defaults and restores each profile's own")
    func settings() {
        let profiles = TwoProfiles()
        defer { profiles.cleanUp() }
        let store = SettingsStore()

        store.activate(profiles.a)
        store.settings.hideShorts = !AppSettings().hideShorts
        store.activate(profiles.b)
        #expect(store.settings.hideShorts == AppSettings().hideShorts)
        store.activate(profiles.a)
        #expect(store.settings.hideShorts == !AppSettings().hideShorts)
        // Leave the shared store's later readers on the signed-out profile.
        store.activate(ProfileStorage(profile: .signedOut))
    }

    @Test("iCloudSyncManager namespaces keys per account; the signed-out profile keeps the legacy keys")
    func iCloudKeys() async {
        let account = ProfileStorage(profile: ProfileID(rawValue: "1234"))
        let sync = iCloudSyncManager.shared

        await sync.activate(ProfileStorage(profile: .signedOut))
        #expect(await sync.key(for: .subscriptions) == SyncableStore.subscriptions.rawValue)
        await sync.activate(account)
        #expect(await sync.key(for: .subscriptions) == "smarttube_1234_subscriptions")
        #expect(await sync.key(for: .currentQueue) == "smarttube_1234_current_queue")
        // Leave the shared manager on the signed-out profile for later tests.
        await sync.activate(ProfileStorage(profile: .signedOut))
    }
}
