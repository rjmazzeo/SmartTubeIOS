import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ChannelBlocklist tests
//
// Covers AiSList list parsing, the thread-safe lookup used by the parsers,
// feed filtering in parseVideoGroup, and ChannelBlocklistService's download /
// cache / toggle behaviour (with a fake fetcher — no live network).

private let blockedID = "UCaaaaaaaaaaaaaaaaaaaaaa"
private let otherBlockedID = "UCbbbbbbbbbbbbbbbbbbbbbb"
private let allowedID = "UCcccccccccccccccccccccc"

private let sampleList = """
    ! Title: AISList - Blocklist (Channel IDs)
    ! License: CC BY-NC 4.0
    !
    \(blockedID)
    @somehandle

    not-a-channel
    UCtooShort
    \(otherBlockedID)\r
    """

@Suite("ChannelBlocklistParser")
struct ChannelBlocklistParserTests {

    @Test("Keeps only well-formed channel IDs, skipping comments, handles and junk")
    func parsesChannelIDs() {
        let ids = ChannelBlocklistParser.parseChannelIDs(sampleList)
        #expect(ids == [blockedID, otherBlockedID])
    }

    @Test("Rejects IDs with the wrong prefix, length or characters")
    func validatesChannelIDs() {
        #expect(ChannelBlocklistParser.isChannelID("UC-_09azAZ-_09azAZ-_09az"))
        #expect(!ChannelBlocklistParser.isChannelID("UXaaaaaaaaaaaaaaaaaaaaaa"))
        #expect(!ChannelBlocklistParser.isChannelID("UCaaaaaaaaaaaaaaaaaaaaa"))
        #expect(!ChannelBlocklistParser.isChannelID("UCaaaaaaaaaaaaaaaaaaaa!a"))
    }
}

@Suite("ChannelBlocklist")
struct ChannelBlocklistLookupTests {

    private func video(_ id: String, channel: String?) -> Video {
        Video(id: id, title: id, channelTitle: "c", channelId: channel)
    }

    @Test("Filters videos from any source and keeps videos without a channel ID")
    func filtersAcrossSources() {
        let list = ChannelBlocklist()
        list.setChannels([blockedID], forSource: "a")
        list.setChannels([otherBlockedID], forSource: "b")
        let videos = [
            video("1", channel: blockedID), video("2", channel: otherBlockedID),
            video("3", channel: allowedID), video("4", channel: nil),
        ]
        #expect(list.filter(videos).map(\.id) == ["3", "4"])
        #expect(list.isBlocked(channelId: blockedID))
        #expect(!list.isBlocked(channelId: nil))
    }

    @Test("Removing a source unblocks its channels")
    func removeSource() {
        let list = ChannelBlocklist()
        list.setChannels([blockedID], forSource: "a")
        list.removeSource("a")
        #expect(!list.isBlocked(channelId: blockedID))
    }
}

@Suite("Blocklist filtering in parseVideoGroup")
struct BlocklistParseVideoGroupTests {

    private func renderer(videoId: String, channelId: String) -> [String: Any] {
        [
            "playlistVideoRenderer": [
                "videoId": videoId,
                "title": ["simpleText": "Video \(videoId)"],
                "shortBylineText": [
                    "runs": [
                        [
                            "text": "Channel",
                            "navigationEndpoint": ["browseEndpoint": ["browseId": channelId]],
                        ]
                    ]
                ],
                "thumbnail": ["thumbnails": [["url": "https://example.com/t.jpg", "width": 120, "height": 90]]],
            ]
        ]
    }

    @Test("Videos from blocked channels are dropped from parsed feeds")
    func dropsBlockedChannels() async throws {
        let api = InnerTubeAPI()
        let list = ChannelBlocklist()
        list.setChannels([blockedID], forSource: "test")
        await api.setChannelBlocklistForTesting(list)

        let json: [String: Any] = [
            "items": [
                renderer(videoId: "BLOCKED", channelId: blockedID), renderer(videoId: "OK", channelId: allowedID),
            ]
        ]
        let group = try await api.parseVideoGroupForTesting(json, title: nil)
        #expect(group.videos.map(\.id) == ["OK"])
    }
}

@Suite("ChannelBlocklistService", .serialized)
@MainActor
struct ChannelBlocklistServiceTests {

    private final class FakeFetcher: @unchecked Sendable {
        var responses: [URL: Data] = [:]
        var requests: [URL] = []
        func fetch(_ url: URL) throws -> Data {
            requests.append(url)
            guard let data = responses[url] else { throw URLError(.notConnectedToInternet) }
            return data
        }
    }

    private func makeCacheDir() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("blocklist-tests-\(UUID().uuidString)")
    }

    private func makeService(
        blocklist: ChannelBlocklist, cacheDir: URL, fetcher: FakeFetcher, now: Date = Date()
    ) -> ChannelBlocklistService {
        ChannelBlocklistService(
            blocklist: blocklist, cacheDirectory: cacheDir,
            fetch: { url in try fetcher.fetch(url) }, now: { now })
    }

    @Test("Downloads an enabled list, applies it and records status")
    func downloadsEnabledList() async {
        let blocklist = ChannelBlocklist()
        let fetcher = FakeFetcher()
        fetcher.responses[ChannelBlocklistService.RemoteList.aiSListBlocklist.url] = Data(sampleList.utf8)
        let service = makeService(blocklist: blocklist, cacheDir: makeCacheDir(), fetcher: fetcher)

        await service.configure(enabledLists: [.aiSListBlocklist], manualChannelIDs: [])

        #expect(blocklist.isBlocked(channelId: blockedID))
        #expect(service.status[.aiSListBlocklist]?.channelCount == 2)
        #expect(service.revision == 1)
        #expect(fetcher.requests == [ChannelBlocklistService.RemoteList.aiSListBlocklist.url])
    }

    @Test("Manual blocks apply without any download")
    func manualBlocks() async {
        let blocklist = ChannelBlocklist()
        let service = makeService(blocklist: blocklist, cacheDir: makeCacheDir(), fetcher: FakeFetcher())
        await service.configure(enabledLists: [], manualChannelIDs: [allowedID])
        #expect(blocklist.isBlocked(channelId: allowedID))
        #expect(service.revision == 0)
    }

    @Test("Disabling a list unblocks its channels")
    func disablingRemovesList() async {
        let blocklist = ChannelBlocklist()
        let fetcher = FakeFetcher()
        fetcher.responses[ChannelBlocklistService.RemoteList.aiSListBlocklist.url] = Data(sampleList.utf8)
        let service = makeService(blocklist: blocklist, cacheDir: makeCacheDir(), fetcher: fetcher)

        await service.configure(enabledLists: [.aiSListBlocklist], manualChannelIDs: [])
        await service.configure(enabledLists: [], manualChannelIDs: [])

        #expect(!blocklist.isBlocked(channelId: blockedID))
        #expect(service.status[.aiSListBlocklist]?.channelCount == 0)
    }

    @Test("A fresh cached list is used on the next launch without hitting the network")
    func usesFreshCache() async {
        let cacheDir = makeCacheDir()
        let fetcher = FakeFetcher()
        fetcher.responses[ChannelBlocklistService.RemoteList.aiSListBlocklist.url] = Data(sampleList.utf8)
        let first = makeService(blocklist: ChannelBlocklist(), cacheDir: cacheDir, fetcher: fetcher)
        await first.configure(enabledLists: [.aiSListBlocklist], manualChannelIDs: [])

        let offline = FakeFetcher()
        let blocklist = ChannelBlocklist()
        let second = makeService(blocklist: blocklist, cacheDir: cacheDir, fetcher: offline)
        await second.configure(enabledLists: [.aiSListBlocklist], manualChannelIDs: [])

        #expect(blocklist.isBlocked(channelId: blockedID))
        #expect(offline.requests.isEmpty)
    }

    @Test("A failed or empty download keeps the previously loaded list")
    func failedRefreshKeepsList() async {
        let blocklist = ChannelBlocklist()
        let fetcher = FakeFetcher()
        let url = ChannelBlocklistService.RemoteList.aiSListBlocklist.url
        fetcher.responses[url] = Data(sampleList.utf8)
        let service = makeService(blocklist: blocklist, cacheDir: makeCacheDir(), fetcher: fetcher)
        await service.configure(enabledLists: [.aiSListBlocklist], manualChannelIDs: [])

        fetcher.responses[url] = Data("! header only\n".utf8)
        await service.refresh(force: true)

        #expect(blocklist.isBlocked(channelId: blockedID))
        #expect(service.status[.aiSListBlocklist]?.lastError != nil)
    }
}
