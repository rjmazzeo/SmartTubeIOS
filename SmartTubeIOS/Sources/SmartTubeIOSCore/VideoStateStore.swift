import Foundation

// MARK: - VideoStateStore
//
// Persists per-video watch position and progress fraction across sessions.
// Mirrors Android's VideoStateService + VideoStateController.
//
// Thread-safe: implemented as a Swift actor.

public actor VideoStateStore: UserDefaultsBackedStore {

    // MARK: - State

    public struct State: Codable, Sendable {
        /// Saved playback position in seconds.
        public var position: TimeInterval
        /// Fraction watched: 0.0 – 1.0
        public var watchedFraction: Double
        /// When this entry was last updated (used for pruning old entries).
        public var timestamp: Date

        public init(position: TimeInterval, watchedFraction: Double) {
            self.position = position
            self.watchedFraction = watchedFraction
            self.timestamp = Date()
        }
    }

    // MARK: - Singleton

    public static let shared = VideoStateStore()

    // MARK: - Private

    static let defaultsKey = "st_video_states"
    private static let maxEntries = 1_000
    /// Positions at or below this many seconds aren't worth resuming.
    private static let minRestorePosition: TimeInterval = 5
    /// Fractions at or past this count as finished — mirrors Android's RESTORE_POSITION_PERCENTS.
    private static let maxRestoreFraction = 0.95

    private var states: [String: State] = [:]
    var defaults: UserDefaults

    /// The shared instance starts on the launch profile (see `ProfileBootstrap`).
    private init() {
        self.defaults = ActiveProfile.shared.current.defaults
        if let loaded = Self.loadFrom(self.defaults) { states = loaded }
    }

    /// Designated initializer for unit testing. Pass a unique `suiteName` string
    /// (e.g. `"test-\(UUID().uuidString)"`) to get a fully isolated store with
    /// no shared `UserDefaults` state — `String` is `Sendable` so this crosses
    /// actor isolation boundaries cleanly in Swift 6 strict concurrency.
    init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if let loaded = Self.loadFrom(self.defaults) { states = loaded }
    }

    // MARK: - Public API

    /// Returns the saved state for `videoId`, or nil if nothing was saved.
    public func state(for videoId: String) -> State? {
        states[videoId]
    }

    /// Persists watch position. Automatically prunes entries near the start
    /// (< 5 s) or near the end (> 95 %) — mirrors Android's RESTORE_POSITION_PERCENTS.
    public func save(videoId: String, position: TimeInterval, duration: TimeInterval) {
        let fraction = duration > 1 ? min(position / duration, 1.0) : 0.0
        if position > Self.minRestorePosition, fraction < Self.maxRestoreFraction {
            states[videoId] = State(position: position, watchedFraction: fraction)
            prune()
        } else {
            states.removeValue(forKey: videoId)
        }
        persist()
    }

    /// Where playback of `video` should start, or nil to start from the beginning.
    ///
    /// Prefers the position saved on this device; otherwise falls back to YouTube's
    /// own resume signal — the exact `Video.resumeSeconds` when the tile carried it,
    /// else `Video.watchProgress` (whole percent) — so videos partly watched on
    /// another device resume here too.
    /// `duration` overrides `video.duration` when the player knows it more precisely.
    public func resumePosition(for video: Video, duration: TimeInterval? = nil) -> TimeInterval? {
        if let saved = states[video.id]?.position, saved > Self.minRestorePosition {
            return saved
        }
        return Self.remoteResumePosition(
            watchProgress: video.watchProgress, resumeSeconds: video.resumeSeconds,
            duration: duration ?? video.duration)
    }

    /// YouTube's resume point in seconds, using the same thresholds as `save`.
    nonisolated static func remoteResumePosition(
        watchProgress: Double?, resumeSeconds: TimeInterval?, duration: TimeInterval?
    ) -> TimeInterval? {
        guard let watchProgress, let duration, duration > 1,
            watchProgress > 0, watchProgress < maxRestoreFraction
        else { return nil }
        let position = resumeSeconds ?? watchProgress * duration
        return position > minRestorePosition && position < duration ? position : nil
    }

    /// Removes any saved position for `videoId` (e.g. when the user finishes watching).
    public func clear(videoId: String) {
        states.removeValue(forKey: videoId)
        persist()
    }

    // MARK: - UserDefaultsBackedStore

    func encodedValue() -> [String: State] { states }
    func decodeValue(_ decoded: [String: State]) { states = decoded }
    static var emptyValue: Value { [:] }

    /// Switches to `storage`'s profile and reloads from it.
    public func activate(_ storage: ProfileStorage) {
        switchStorage(to: storage.defaults)
    }

    func afterPersist() {
        let value = states
        Task { await iCloudSyncManager.shared.push(.videoState, value) }
    }

    // MARK: - Persistence

    private func prune() {
        guard states.count > Self.maxEntries else { return }
        let sorted = states.sorted { $0.value.timestamp < $1.value.timestamp }
        sorted.prefix(states.count - Self.maxEntries).forEach { states.removeValue(forKey: $0.key) }
    }
}
