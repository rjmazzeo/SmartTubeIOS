#if os(tvOS)
import Foundation
import SmartTubeIOSCore

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - tvOS: visionOS client first

extension PlaybackViewModel {

    /// Starts playback on tvOS with the visionOS client, skipping the iOS → TV → Android chain.
    ///
    /// YouTube returns cipher-protected URLs (and no HLS) to the iOS, TV and Android clients,
    /// so on tvOS those requests always failed before `exhaustiveRetry` reached the visionOS
    /// client, which still returns plain H.264 HLS. Going straight to visionOS saves about a
    /// second and three `/player` calls per tap.
    ///
    /// The stream plays through `tryAllStreams` with the "VisionOS" label, which selects
    /// `HLSPlaybackPolicy`'s visionOS settings (UA, H.264 only, height cap). If it fails for
    /// any reason other than an IP block, the frozen cascade takes over as before. The cascade
    /// fetches visionOS once more before its legacy steps.
    ///
    /// - Returns: `false` when a UI test forces a single stream method; the caller then runs
    ///   the legacy primary path so the probe behaves as it always has. `true` otherwise.
    /// - Throws: `APIError.ipBlocked`, so `loadAsync` shows the VPN message without retries.
    func loadVisionOSFirst(video: Video) async throws -> Bool {
        guard StreamMethodProbeSupport.forcedStreamMethod == nil else { return false }

        let info: PlayerInfo
        do {
            info = try await api.fetchPlayerInfoVisionOS(videoId: video.id)
        } catch APIError.ipBlocked(let reason) {
            // Every extra /player call from a blocked IP can extend the block: stop here
            // and pause background prefetching too.
            playerLog.error("⚠️ [VisionOS-first] IP block — reason: \(reason)")
            await VideoPreloadCache.shared.noteIPBlocked()
            throw APIError.ipBlocked(reason)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard !Task.isCancelled, currentVideo?.id == video.id else { return true }
            playerLog.notice("[VisionOS-first] player request failed: \(error) — running exhaustiveRetry")
            startExhaustiveRetry(video: video, originalError: error)
            return true
        }

        // Rapid navigation: a newer load owns the player now.
        guard !Task.isCancelled, currentVideo?.id == video.id else {
            playerLog.notice("[VisionOS-first] superseded: discarding playerInfo for \(video.id)")
            return true
        }
        if await tryAllStreams(video: video, info: info, label: "VisionOS", skipMuxed: true) {
            playerLog.notice("[VisionOS-first] ✅ native HLS playback")
            return true
        }
        guard !Task.isCancelled, currentVideo?.id == video.id else { return true }
        playerLog.notice("[VisionOS-first] HLS/adaptive playback failed — running exhaustiveRetry")
        startExhaustiveRetry(video: video, originalError: nil)
        return true
    }

    /// Runs the fallback cascade in `exhaustiveRetryTask`, as `loadAsync`'s error path does,
    /// so `stop()` and the next `load()` cancel it.
    private func startExhaustiveRetry(video: Video, originalError: Error?) {
        exhaustiveRetryTask?.cancel()
        exhaustiveRetryTask = Task { [weak self] in
            await self?.exhaustiveRetry(video: video, originalError: originalError)
        }
    }
}
#endif
