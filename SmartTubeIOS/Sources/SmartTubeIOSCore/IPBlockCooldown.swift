import Foundation

/// Pause window after YouTube flags this IP ("Sign in to confirm you’re not a bot").
///
/// Every `/player` call from a flagged IP can extend the block, and the Home feed's prefetch
/// sends about 20 per load. `VideoPreloadCache` records a block here and skips prefetches
/// until the window ends. A live load still tries (the user asked for it) and records again
/// if it's still blocked.
public struct IPBlockCooldown: Sendable {
    /// How long background prefetching stays paused after a block.
    public static let duration: TimeInterval = 10 * 60

    public private(set) var blockedUntil: Date?

    public init(blockedUntil: Date? = nil) {
        self.blockedUntil = blockedUntil
    }

    /// Starts (or restarts) the pause window at `now`.
    public mutating func record(at now: Date) {
        blockedUntil = now.addingTimeInterval(Self.duration)
    }

    /// Whether prefetching is paused at `now`.
    public func isActive(at now: Date) -> Bool {
        guard let blockedUntil else { return false }
        return now < blockedUntil
    }
}
