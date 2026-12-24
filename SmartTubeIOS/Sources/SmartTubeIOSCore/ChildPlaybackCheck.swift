import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Child playback check
//
// YouTube enforces a child account's restrictions on its servers, and only on requests made
// with that account's credentials. Most of the playback pipeline fetches streams without
// them (the primary iOS client and every fallback), so for a child profile the player first
// asks YouTube, as the child, whether the video may be played. If the answer isn't a clear
// yes (blocked, signed out, network error), the video doesn't play. Fail closed.

/// YouTube's answer to "may the signed-in account play this video?".
public enum PlaybackPermission: Sendable, Equatable {
    case allowed
    /// `reason` is YouTube's message when it gave one.
    case blocked(reason: String?)

    /// Reads `playabilityStatus` from a `/player` response. Only `OK` allows playback;
    /// a missing or unknown status blocks it.
    public init(playerResponse json: [String: Any]) {
        let status = json["playabilityStatus"] as? [String: Any]
        if status?["status"] as? String == "OK" {
            self = .allowed
        } else {
            self = .blocked(reason: status?["reason"] as? String)
        }
    }
}

extension InnerTubeAPI {

    /// Asks YouTube, with the signed-in account's token, whether that account may play
    /// `videoId`. Unlike `fetchPlayerInfoAuthenticated`, it doesn't send `racyCheckOk` or
    /// `contentCheckOk`, so YouTube applies every content check to the account.
    /// Throws `APIError.notAuthenticated` without a token, and on network errors.
    public func checkAccountPlaybackPermission(videoId: String) async throws -> PlaybackPermission {
        guard authToken != nil else { throw APIError.notAuthenticated }
        var client = (tvClientContext["client"] as? [String: Any]) ?? [:]
        if let visitorData { client["visitorData"] = visitorData }
        var playback: [String: Any] = ["html5Preference": "HTML5_PREF_WANTS"]
        if let sts = await fetchSignatureTimestampIfNeeded() { playback["signatureTimestamp"] = sts }
        var body = makeBody(client: ["client": client])
        body["videoId"] = videoId
        body["playbackContext"] = ["contentPlaybackContext": playback]
        let json = try await postTV(endpoint: "player", body: body, useAuth: true)
        let permission = PlaybackPermission(playerResponse: json)
        let verdict = permission == .allowed ? "allowed" : "blocked"
        tubeLog.notice("checkAccountPlaybackPermission \(videoId, privacy: .public): \(verdict, privacy: .public)")
        return permission
    }
}

// MARK: - Detecting child accounts

extension AccountKind {

    /// Marks in an `accounts_list` account item that the account is a Family Link child.
    /// Seen on child accounts listed under a parent (spike, 2026-12-23).
    static let childGaiaService = "REGISTERED_GAIA_SERVICES_IS_UNICORN_CHILD_ACCOUNT"
    static let childAccessPrefix = "KIDS_ALLOWED_ACCESS"

    /// Whether an `accounts_list` account item describes a supervised (Family Link) child.
    public static func isSupervised(accountItem item: [String: Any]) -> Bool {
        if let accesses = item["allowedAccesses"] as? [String],
            accesses.contains(where: { $0.hasPrefix(childAccessPrefix) })
        {
            return true
        }
        let endpoint = (item["serviceEndpoint"] as? [String: Any])?["selectActiveIdentityEndpoint"] as? [String: Any]
        let tokens = endpoint?["supportedTokens"] as? [[String: Any]] ?? []
        return tokens.contains { token in
            let services = (token["accountStateToken"] as? [String: Any])?["registeredGaiaServices"] as? [String]
            return services?.contains(childGaiaService) == true
        }
    }
}
