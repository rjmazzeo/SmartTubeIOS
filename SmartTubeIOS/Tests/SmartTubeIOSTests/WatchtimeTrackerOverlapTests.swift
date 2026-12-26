import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - WatchtimeTrackerOverlapTests
//
// Checkpoints overlap in practice: the TOS player ticks every 250 ms, and pause() is
// followed by saveProgress() on close. WatchtimeTracker used to update its segment state
// only after the network awaits, so overlapping calls re-sent the same watched interval
// and, near the end, the final ping more than once.

private final class StatsCountingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var urls: [URL] = []

    static func reset() { lock.withLock { urls = [] } }
    static func watchtimePings() -> [URL] {
        lock.withLock { urls.filter { $0.path.hasSuffix("/api/stats/watchtime") } }
    }
    static func playbackPings() -> [URL] {
        lock.withLock { urls.filter { $0.path.hasSuffix("/api/stats/playback") } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let url = request.url { Self.lock.withLock { Self.urls.append(url) } }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Suite("WatchtimeTracker overlapping checkpoints", .serialized)
struct WatchtimeTrackerOverlapTests {

    private func makeTracker(withTrackingURLs: Bool = true) -> WatchtimeTracker {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StatsCountingURLProtocol.self]
        let api = InnerTubeAPI(authToken: "fake-token", session: URLSession(configuration: config))
        let tracker = WatchtimeTracker(api: api)
        _ = tracker.transition(
            to: "overlapvid-\(UUID().uuidString)", cpn: "cpn", flushPosition: 0, flushDuration: 0)
        if withTrackingURLs { tracker.setTrackingURLs(Self.boundURLs) }
        return tracker
    }

    private static let boundURLs: PlaybackTrackingURLs = {
        let bound = URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!
        return PlaybackTrackingURLs(playbackURL: bound, watchtimeURL: bound)
    }()

    private func queryValue(_ name: String, in url: URL?) -> String? {
        url.flatMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
        }
    }

    /// The fully-watched ping reports the whole video: st == et == len.
    /// (Every watchtime ping carries final=1, so that flag can't identify it.)
    private func finalFlags(_ urls: [URL]) -> [Bool] {
        urls.map { url in
            let st = queryValue("st", in: url)
            return st != nil && st == queryValue("et", in: url) && st == queryValue("len", in: url)
        }
    }

    @Test("two overlapping checkpoints at the same position send one watchtime ping")
    func overlappingCheckpointsDoNotDuplicate() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)  // opens the record: [0, 10]
        let afterFirst = StatsCountingURLProtocol.watchtimePings().count

        async let a: Void = tracker.checkpoint(position: 20, duration: 1000)
        async let b: Void = tracker.checkpoint(position: 20, duration: 1000)
        _ = await (a, b)

        #expect(StatsCountingURLProtocol.watchtimePings().count - afterFirst == 1)
    }

    @Test("two overlapping near-end checkpoints send the final ping once")
    func overlappingFinalCheckpointsSendFinalOnce() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)

        async let a: Void = tracker.checkpoint(position: 990, duration: 1000)
        async let b: Void = tracker.checkpoint(position: 991, duration: 1000)
        _ = await (a, b)

        #expect(finalFlags(StatsCountingURLProtocol.watchtimePings()).filter { $0 }.count == 1)
    }

    @Test("seeking back after the final ping reopens tracking (Loop / rewatch)")
    func seekBackAfterFinalReopensTracking() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)
        await tracker.checkpoint(position: 990, duration: 1000)  // final
        let afterFinal = StatsCountingURLProtocol.watchtimePings().count

        await tracker.checkpoint(position: 30, duration: 1000)  // still finished: ignored
        #expect(StatsCountingURLProtocol.watchtimePings().count == afterFinal)

        await tracker.recordSeek(to: 0, from: 1000, duration: 1000)
        await tracker.checkpoint(position: 30, duration: 1000)
        #expect(StatsCountingURLProtocol.watchtimePings().count == afterFinal + 1)
    }

    @Test("a seek within the end zone after the final ping stays finished")
    func seekWithinEndZoneStaysFinished() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)
        await tracker.checkpoint(position: 990, duration: 1000)
        let afterFinal = StatsCountingURLProtocol.watchtimePings().count

        await tracker.recordSeek(to: 980, from: 995, duration: 1000)
        await tracker.checkpoint(position: 985, duration: 1000)
        #expect(StatsCountingURLProtocol.watchtimePings().count == afterFinal)
    }

    @Test("sequential checkpoints still report each new interval")
    func sequentialCheckpointsStillReport() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)
        await tracker.checkpoint(position: 40, duration: 1000)
        await tracker.checkpoint(position: 70, duration: 1000)
        #expect(StatsCountingURLProtocol.watchtimePings().count == 3)
    }

    @Test("a checkpoint before the tracking URLs arrive doesn't use up the playback ping")
    func checkpointBeforeTrackingURLsDefersRecord() async {
        // Tracking URLs resolve in the background; the first checkpoint can run first.
        // It used to mark the watch record opened even though the ping was dropped, so the
        // playback ping never went out and YouTube ignored every later watchtime ping.
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker(withTrackingURLs: false)
        await tracker.checkpoint(position: 5, duration: 1000)
        #expect(StatsCountingURLProtocol.playbackPings().isEmpty)
        #expect(StatsCountingURLProtocol.watchtimePings().isEmpty)

        tracker.setTrackingURLs(Self.boundURLs)
        await tracker.checkpoint(position: 35, duration: 1000)
        #expect(StatsCountingURLProtocol.playbackPings().count == 1)
        let watchtime = StatsCountingURLProtocol.watchtimePings()
        #expect(watchtime.count == 1)
        #expect(queryValue("st", in: watchtime.first) == "0.000", "The deferred segment must start at 0")
        #expect(queryValue("et", in: watchtime.first) == "35.000")
    }

    @Test("every watchtime ping carries final=1 (Android parity: YouTube keeps only a final ping's position)")
    func everyWatchtimePingIsFinal() async {
        StatsCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 30, duration: 1000)
        await tracker.checkpoint(position: 60, duration: 1000)
        let pings = StatsCountingURLProtocol.watchtimePings()
        #expect(pings.count == 2)
        #expect(pings.allSatisfy { queryValue("final", in: $0) == "1" })
        #expect(StatsCountingURLProtocol.playbackPings().allSatisfy { queryValue("final", in: $0) == nil })
    }
}
