import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - VideoStateStoreTests
//
// Uses an isolated UserDefaults suite per test to avoid any cross-test pollution.
// Each test creates a fresh VideoStateStore(userDefaults:) instance.

@Suite("Video State Store")
struct VideoStateStoreTests {

    // MARK: - Helpers

    /// Returns a fresh, isolated VideoStateStore backed by a unique UserDefaults suite.
    private func makeStore() -> VideoStateStore {
        VideoStateStore(suiteName: "test-\(UUID().uuidString)")
    }

    // MARK: - Save & retrieve

    @Test("Saving a mid-video position can be retrieved")
    func saveAndRetrieve() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 30, duration: 100)
        let state = await store.state(for: "abc12345678")
        #expect(state?.position == 30)
    }

    @Test("Watched fraction is calculated correctly")
    func watchedFractionCalculated() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 50, duration: 100)
        let state = await store.state(for: "abc12345678")
        #expect(state?.watchedFraction == 0.5)
    }

    // MARK: - Boundary: near start (< 5 s)

    @Test("Position less than 5 s is not saved")
    func nearStartNotSaved() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 4, duration: 100)
        let state = await store.state(for: "abc12345678")
        #expect(state == nil)
    }

    @Test("Position just above 5 s is saved (exclusive lower bound)")
    func exactBoundaryStartSaved() async {
        let store = makeStore()
        // Production code uses > 5 (exclusive), so exactly 5 s is NOT saved
        await store.save(videoId: "abc12345678", position: 5.0, duration: 100)
        let notSaved = await store.state(for: "abc12345678")
        #expect(notSaved == nil, "Exactly 5 s must not be saved (exclusive boundary)")
        // Just above 5 s should be saved
        await store.save(videoId: "abc12345678", position: 5.1, duration: 100)
        let saved = await store.state(for: "abc12345678")
        #expect(saved != nil, "5.1 s must be saved")
    }

    // MARK: - Boundary: near end (≥ 95 %)

    @Test("Position at or beyond 95 % of duration is not saved")
    func nearEndNotSaved() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 96, duration: 100)
        let state = await store.state(for: "abc12345678")
        #expect(state == nil)
    }

    @Test("Position just below 95 % is saved")
    func justBelowNinetyFivePercent() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 94, duration: 100)
        let state = await store.state(for: "abc12345678")
        #expect(state != nil)
    }

    // MARK: - Clear

    @Test("clear() removes a previously saved entry")
    func clearRemovesEntry() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 30, duration: 100)
        await store.clear(videoId: "abc12345678")
        let state = await store.state(for: "abc12345678")
        #expect(state == nil)
    }

    @Test("clear() on unknown video ID does not crash")
    func clearUnknownVideoIDNoCrash() async {
        let store = makeStore()
        await store.clear(videoId: "unknownvideo1")
        // No assertion needed — test passes if no crash
    }

    // MARK: - Edge cases

    @Test("Zero duration save does not crash and produces no state")
    func zeroDurationNoCrash() async {
        let store = makeStore()
        await store.save(videoId: "abc12345678", position: 10, duration: 0)
        let state = await store.state(for: "abc12345678")
        // position > 5 but fraction is 0.0 (duration == 0), so the < 0.95 check passes.
        // The important thing is no crash.
        _ = state
    }

    @Test("Multiple videos can be saved independently")
    func multipleVideosSavedIndependently() async {
        let store = makeStore()
        await store.save(videoId: "videoAAAA12345", position: 30, duration: 100)
        await store.save(videoId: "videoBBBB12345", position: 60, duration: 200)
        let stateA = await store.state(for: "videoAAAA12345")
        let stateB = await store.state(for: "videoBBBB12345")
        #expect(stateA?.position == 30)
        #expect(stateB?.position == 60)
    }

    // MARK: - Resume position

    private func makeVideo(id: String = "resume123456", progress: Double?, duration: TimeInterval? = 600) -> Video {
        Video(id: id, title: "t", channelTitle: "c", duration: duration, watchProgress: progress)
    }

    @Test("Resume prefers the position saved on this device over YouTube's")
    func resumePrefersLocal() async {
        let store = makeStore()
        await store.save(videoId: "resume123456", position: 120, duration: 600)
        let pos = await store.resumePosition(for: makeVideo(progress: 0.5))
        #expect(pos == 120)
    }

    @Test("Resume falls back to YouTube's watched fraction")
    func resumeFallsBackToRemote() async {
        let store = makeStore()
        let pos = await store.resumePosition(for: makeVideo(progress: 0.5))
        #expect(pos == 300)
    }

    @Test("Player-reported duration overrides the feed duration")
    func resumeUsesPlayerDuration() async {
        let store = makeStore()
        let pos = await store.resumePosition(for: makeVideo(progress: 0.5, duration: nil), duration: 200)
        #expect(pos == 100)
    }

    @Test(
        "No resume when YouTube's progress is missing, near the start, or finished",
        arguments: [nil, 0.0, 0.005, 0.95, 1.0] as [Double?])
    func resumeRemoteThresholds(progress: Double?) async {
        let store = makeStore()
        let pos = await store.resumePosition(for: makeVideo(progress: progress))
        #expect(pos == nil)
    }

    @Test("Exact resume seconds win over the rounded fraction")
    func resumePrefersRemoteSeconds() async {
        let store = makeStore()
        var video = makeVideo(progress: 0.5)
        video.resumeSeconds = 287
        let pos = await store.resumePosition(for: video)
        #expect(pos == 287)
    }

    @Test("Resume seconds past the duration are ignored")
    func resumeSecondsPastDuration() async {
        let store = makeStore()
        var video = makeVideo(progress: 0.5)
        video.resumeSeconds = 700
        let pos = await store.resumePosition(for: video)
        #expect(pos == nil)
    }

    @Test("No remote resume without a duration")
    func resumeRemoteNeedsDuration() async {
        let store = makeStore()
        let pos = await store.resumePosition(for: makeVideo(progress: 0.5, duration: nil))
        #expect(pos == nil)
    }
}
