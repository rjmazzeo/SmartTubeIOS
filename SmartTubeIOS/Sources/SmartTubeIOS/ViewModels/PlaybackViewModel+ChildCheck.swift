import Foundation
import SmartTubeIOSCore

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - Child accounts
//
// The pipeline after this point fetches streams without the account's credentials (the
// primary iOS client and every fallback), and YouTube applies a child's restrictions only
// to requests made as the child. So for a child profile, YouTube must first approve the
// video for the account; anything other than a clear yes stops playback (fail closed).
// See ChildPlaybackCheck.swift and plan Phase 8.

extension PlaybackViewModel {

    /// Returns true when playback may continue. For a child profile it asks YouTube first
    /// and, on refusal or failure, shows an error and returns false.
    func childAccountMayPlay(_ video: Video) async -> Bool {
        guard ActiveProfile.shared.kind.isChild else { return true }
        let message: String
        do {
            switch try await api.checkAccountPlaybackPermission(videoId: video.id) {
            case .allowed:
                return true
            case .blocked(let reason):
                playerLog.notice("[childCheck] YouTube blocked \(video.id) for this account")
                message = reason ?? String(localized: "This video isn't available for this account.", bundle: .module)
            }
        } catch is CancellationError {
            isLoading = false
            return false
        } catch {
            playerLog.error("[childCheck] check failed for \(video.id): \(String(describing: error))")
            message = String(
                localized: "Couldn't check that this video is allowed for this account. Try again.",
                bundle: .module)
        }
        // The user may have moved on to another video while the check ran.
        guard currentVideo?.id == video.id else { return false }
        isLoading = false
        error = APIError.unavailable(message)
        return false
    }
}
