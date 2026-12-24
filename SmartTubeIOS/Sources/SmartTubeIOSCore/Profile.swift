import Foundation
import os

// MARK: - Profiles
//
// A profile is everything that belongs to one person using the app: their YouTube session
// (tokens, cookies, selected Brand Account) and their local data (settings, history,
// subscriptions, downloads, iCloud keys). Switching profiles swaps all of it.
//
// See docs/superpowers/plans/2026-12-23-multi-account-profiles.md and ADR-0010.

// MARK: - ProfileID

/// Stable identity of a profile: the Google account's Gaia ID for a signed-in account,
/// `<parentGaia>.kid.<kidId>` for a kid profile, or `signedOut` when no account is used.
public struct ProfileID: Hashable, Codable, Sendable, RawRepresentable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// The profile used when no Google account is signed in. It keeps today's
    /// pre-multi-account storage locations, so signed-out users need no migration.
    public static let signedOut = ProfileID(rawValue: "signed-out")

    /// Identity of a kid profile reached through `parent`'s session.
    public static func kid(_ kidId: String, parent: ProfileID) -> ProfileID {
        ProfileID(rawValue: "\(parent.rawValue).kid.\(kidId)")
    }

    public var isSignedOut: Bool { self == .signedOut }

    public var description: String { rawValue }

    // Encode as a bare string so persisted JSON stays readable and stable.
    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

// MARK: - AccountKind

/// What sort of account a saved profile is. `.supervised` is detected from `accounts_list`
/// (`AccountKind.isSupervised(accountItem:)`). `.kidProfile` isn't produced yet: a child
/// listed under a parent can't be used through the parent's token (plan, Phase 9 spike).
public enum AccountKind: Codable, Sendable, Hashable {
    case standard
    /// A Family Link child signed in with their own Google account.
    case supervised
    /// A kid profile reached through a parent's session; shares the parent's tokens.
    case kidProfile(parent: ProfileID)

    /// Child profiles must never fall back to unauthenticated requests, because YouTube
    /// only enforces the child's restrictions on authenticated ones.
    public var isChild: Bool {
        switch self {
        case .standard: false
        case .supervised, .kidProfile: true
        }
    }

    /// The parent profile whose tokens this profile uses, or nil if it has its own tokens.
    public var parent: ProfileID? {
        if case .kidProfile(let parent) = self { return parent }
        return nil
    }
}

// MARK: - SavedAccount

/// Non-secret metadata for one saved profile. Tokens live in the Keychain via `TokenManager`.
public struct SavedAccount: Codable, Sendable, Identifiable, Hashable {
    public let id: ProfileID
    public var name: String
    public var avatarURL: URL?
    public var email: String?
    /// Brand Account last used in this account; nil = the primary channel.
    public var lastPageId: String?
    public var kind: AccountKind
    public var addedAt: Date

    public init(
        id: ProfileID,
        name: String,
        avatarURL: URL? = nil,
        email: String? = nil,
        lastPageId: String? = nil,
        kind: AccountKind = .standard,
        addedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.avatarURL = avatarURL
        self.email = email
        self.lastPageId = lastPageId
        self.kind = kind
        self.addedAt = addedAt
    }
}

// MARK: - ProfileStorage

/// Where one profile keeps its data. The single source of truth for per-profile locations:
/// stores never build these paths or names themselves.
///
/// The signed-out profile uses the legacy app-wide locations (`UserDefaults.standard`,
/// `Documents/SmartTubeDownloads`, un-namespaced iCloud keys) so a signed-out install behaves
/// exactly as before multi-account support.
public struct ProfileStorage: Sendable, Hashable {
    public let profile: ProfileID

    public init(profile: ProfileID) {
        self.profile = profile
    }

    /// UserDefaults suite for this profile; nil means `UserDefaults.standard`.
    public var defaultsSuiteName: String? {
        profile.isSignedOut ? nil : "smarttube.profile.\(profile.rawValue)"
    }

    /// The UserDefaults instance that holds this profile's user data.
    public var defaults: UserDefaults {
        defaultsSuiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// Directory holding this profile's downloaded videos and their manifest.
    public func downloadsDirectory(documents: URL) -> URL {
        let downloads = "SmartTubeDownloads"
        if profile.isSignedOut { return documents.appendingPathComponent(downloads) }
        return
            documents
            .appendingPathComponent("Profiles")
            .appendingPathComponent(profile.rawValue)
            .appendingPathComponent(downloads)
    }

    /// `downloadsDirectory(documents:)` under the app's Documents directory.
    public var downloadsDirectory: URL {
        downloadsDirectory(documents: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    /// Every UserDefaults key that holds a profile's user data. Profile migration moves
    /// exactly these out of `UserDefaults.standard`; anything else (crash diagnostics,
    /// Spotlight bookkeeping, the SponsorBlock anonymous ID, the account registry) stays app-wide.
    public static let userDataKeys: [String] = [
        AppSettings.defaultsKey,
        LocalSubscriptionStore.defaultsKey,
        SearchHistoryStore.defaultsKey,
        VideoStateStore.defaultsKey,
        CurrentQueueStore.defaultsKey,
        RSSFeedStore.udKey,
        LocalWatchHistoryStore.defaultsKey,
        WatchLaterMembershipStore.defaultsKey,
    ]

    /// Prefix for this profile's iCloud key-value keys. Account profiles are namespaced by
    /// Gaia ID, so a profile syncs between devices signed in to the same Google account.
    public var iCloudKeyPrefix: String {
        profile.isSignedOut ? "smarttube_" : "smarttube_\(profile.rawValue)_"
    }

    /// Prefix for this profile's Keychain item names; empty for the legacy (pre-multi-account)
    /// items, which only the migration reads.
    public var keychainKeyPrefix: String {
        profile.isSignedOut ? "" : "\(profile.rawValue)."
    }
}

// MARK: - ActiveProfile

public extension Notification.Name {
    /// Posted by `ActiveProfile` after the app switches to another profile, so feeds and
    /// stores reload under the new identity. Supersedes `activeChannelDidChange` for
    /// account switches; Brand Account switches within an account still post that one.
    static let activeProfileDidChange = Notification.Name("com.smarttube.activeProfileDidChange")
}

/// The profile the app is currently running as. Process-wide (like `ActiveChannel`) so code
/// that builds requests or paths can read it synchronously. Stores do not read it themselves;
/// they are handed a `ProfileStorage` by the switch coordinator, which keeps them testable.
public final class ActiveProfile: Sendable {
    public static let shared = ActiveProfile()

    private let state: OSAllocatedUnfairLock<ProfileStorage>

    public init(initial: ProfileStorage = ProfileStorage(profile: .signedOut)) {
        state = OSAllocatedUnfairLock(initialState: initial)
    }

    public var current: ProfileStorage { state.withLock { $0 } }

    private let kindState = OSAllocatedUnfairLock(initialState: AccountKind.standard)

    /// The active profile's kind. The player reads it to decide whether YouTube must approve
    /// each video for the account first (`AccountKind.isChild`).
    public var kind: AccountKind { kindState.withLock { $0 } }

    public func setKind(_ kind: AccountKind) {
        kindState.withLock { $0 = kind }
    }

    /// Makes `storage` the active profile and posts `activeProfileDidChange` if it changed.
    public func activate(_ storage: ProfileStorage, notificationCenter: NotificationCenter = .default) {
        let changed = state.withLock { current -> Bool in
            guard current != storage else { return false }
            current = storage
            return true
        }
        if changed {
            notificationCenter.post(name: .activeProfileDidChange, object: nil)
        }
    }
}
