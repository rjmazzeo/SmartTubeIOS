import Foundation
import Observation
import os

private let blocklistLog = Logger(subsystem: appSubsystem, category: "ChannelBlocklist")

// MARK: - ChannelBlocklistParser
//
// Parses AdGuard-style channel lists as published by AiSList
// (https://github.com/Override92/AiSList):
//
//     ! comment lines start with "!"
//     UCxxxxxxxxxxxxxxxxxxxxxx      ← one YouTube channel ID per line
//
// The `*_channelids.txt` variants are used because `Video` only carries a
// `channelId` (never a handle), and channel IDs survive handle renames.
// Any line that is not a well-formed channel ID (e.g. an `@handle`) is skipped.

public enum ChannelBlocklistParser {

    public static func parseChannelIDs(_ text: String) -> Set<String> {
        var ids = Set<String>()
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("!"), !line.hasPrefix("#") else { continue }
            if isChannelID(line) { ids.insert(line) }
        }
        return ids
    }

    /// YouTube channel IDs are "UC" followed by 22 URL-safe base64 characters.
    public static func isChannelID(_ s: String) -> Bool {
        guard s.utf8.count == 24, s.hasPrefix("UC") else { return false }
        return s.utf8.allSatisfy { c in
            (c >= 0x30 && c <= 0x39)  // 0-9
                || (c >= 0x41 && c <= 0x5A)  // A-Z
                || (c >= 0x61 && c <= 0x7A)  // a-z
                || c == 0x2D || c == 0x5F  // - _
        }
    }
}

// MARK: - ChannelBlocklist
//
// Thread-safe, synchronous lookup of blocked channel IDs. Read from the
// `InnerTubeAPI` actor's parsers and from view models, written by
// `ChannelBlocklistService`. Each source (a downloaded list, or the user's
// manually blocked channels) is stored separately so it can be toggled
// independently without rebuilding the others.

public final class ChannelBlocklist: Sendable {

    public static let shared = ChannelBlocklist()

    private let sources = OSAllocatedUnfairLock<[String: Set<String>]>(initialState: [:])

    public init() {}

    public func setChannels(_ ids: Set<String>, forSource source: String) {
        sources.withLock { $0[source] = ids }
    }

    public func removeSource(_ source: String) {
        sources.withLock { $0[source] = nil }
    }

    public func channelCount(forSource source: String) -> Int {
        sources.withLock { $0[source]?.count ?? 0 }
    }

    public func isBlocked(channelId: String?) -> Bool {
        guard let channelId, !channelId.isEmpty else { return false }
        return sources.withLock { $0.values.contains { $0.contains(channelId) } }
    }

    /// Returns `videos` without those from blocked channels. Takes the lock once.
    public func filter(_ videos: [Video]) -> [Video] {
        sources.withLock { sources in
            guard sources.values.contains(where: { !$0.isEmpty }) else { return videos }
            return videos.filter { video in
                guard let id = video.channelId, !id.isEmpty else { return true }
                return !sources.values.contains { $0.contains(id) }
            }
        }
    }
}

// MARK: - ChannelBlocklistService
//
// Downloads, caches and periodically refreshes remote blocklists, and pushes
// their contents (plus the user's manually blocked channels) into a
// `ChannelBlocklist`. Lists are cached in the Caches directory so filtering
// works immediately on the next launch and offline.

@MainActor
@Observable
public final class ChannelBlocklistService {

    public static let shared = ChannelBlocklistService()

    /// Source key used for channels blocked via "Don't Recommend Channel".
    public static let manualSourceKey = "manual"

    /// Remote lists older than this are re-downloaded.
    public static let refreshInterval: TimeInterval = 24 * 60 * 60

    public enum RemoteList: String, CaseIterable, Sendable {
        /// AiSList high-confidence AI-slop channels.
        case aiSListBlocklist = "aislist_blocklist"
        /// AiSList medium-confidence AI-slop channels.
        case aiSListWarnlist = "aislist_warnlist"

        public var url: URL {
            switch self {
            case .aiSListBlocklist:
                URL(
                    string:
                        "https://raw.githubusercontent.com/Override92/AiSList/main/AiSList/aislist_blocklist_channelids.txt"
                )!
            case .aiSListWarnlist:
                URL(
                    string:
                        "https://raw.githubusercontent.com/Override92/AiSList/main/AiSList/aislist_warnlist_channelids.txt"
                )!
            }
        }
    }

    public struct ListStatus: Equatable, Sendable {
        public var channelCount = 0
        public var lastUpdated: Date?
        public var isUpdating = false
        public var lastError: String?

        public init() {}
    }

    public private(set) var status: [RemoteList: ListStatus] = [:]
    /// Incremented when a remote list starts or stops taking effect, so the UI
    /// can reload feeds that were fetched before the change. Routine refreshes of
    /// an already-active list and manual blocks (which have their own
    /// `.hideChannelFromFeed` notification) do not bump it.
    public private(set) var revision = 0

    @ObservationIgnored private let blocklist: ChannelBlocklist
    @ObservationIgnored private let cacheDirectory: URL
    @ObservationIgnored private let fetch: @Sendable (URL) async throws -> Data
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var enabledLists: Set<RemoteList> = []
    @ObservationIgnored private var manualChannelIDs: Set<String> = []

    public init(
        blocklist: ChannelBlocklist = .shared,
        cacheDirectory: URL? = nil,
        fetch: (@Sendable (URL) async throws -> Data)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.blocklist = blocklist
        self.cacheDirectory =
            cacheDirectory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ChannelBlocklists", isDirectory: true)
        self.fetch = fetch ?? Self.defaultFetch
        self.now = now
    }

    /// Applies the user's configuration: which remote lists are on, and which
    /// channels they blocked by hand. Loads cached lists immediately, then
    /// downloads any that are missing or stale.
    public func configure(enabledLists: Set<RemoteList>, manualChannelIDs: Set<String>) async {
        if manualChannelIDs != self.manualChannelIDs {
            self.manualChannelIDs = manualChannelIDs
            blocklist.setChannels(manualChannelIDs, forSource: Self.manualSourceKey)
        }

        let disabled = self.enabledLists.subtracting(enabledLists)
        self.enabledLists = enabledLists
        for list in disabled {
            blocklist.removeSource(list.rawValue)
            status[list]?.channelCount = 0
            revision += 1
        }

        for list in RemoteList.allCases where enabledLists.contains(list) {
            if blocklist.channelCount(forSource: list.rawValue) == 0 {
                await loadFromCache(list)
            }
        }
        await refresh(force: false)
    }

    /// Re-downloads enabled lists. With `force == false` only stale or missing lists are fetched.
    public func refresh(force: Bool) async {
        await withTaskGroup(of: Void.self) { group in
            for list in RemoteList.allCases where enabledLists.contains(list) {
                let current = status[list] ?? ListStatus()
                guard !current.isUpdating else { continue }
                let isStale = current.lastUpdated.map { now().timeIntervalSince($0) > Self.refreshInterval } ?? true
                guard force || isStale || current.channelCount == 0 else { continue }
                group.addTask { await self.download(list) }
            }
        }
    }

    // MARK: Private

    private func download(_ list: RemoteList) async {
        status[list, default: ListStatus()].isUpdating = true
        defer { status[list]?.isUpdating = false }
        do {
            let data = try await fetch(list.url)
            let ids = await Self.parse(data)
            // An empty result means the file format changed or the download was
            // truncated — keep the previous list rather than unblocking everything.
            guard !ids.isEmpty else { throw URLError(.cannotParseResponse) }
            try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? data.write(to: cacheURL(for: list), options: .atomic)
            guard enabledLists.contains(list) else { return }  // toggled off mid-download
            apply(ids, to: list, updated: now())
            status[list]?.lastError = nil
            blocklistLog.notice("downloaded \(list.rawValue, privacy: .public): \(ids.count) channels")
        } catch {
            status[list, default: ListStatus()].lastError = error.localizedDescription
            blocklistLog.error(
                "download \(list.rawValue, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func loadFromCache(_ list: RemoteList) async {
        let url = cacheURL(for: list)
        guard let data = try? Data(contentsOf: url) else { return }
        let ids = await Self.parse(data)
        guard !ids.isEmpty, enabledLists.contains(list) else { return }
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        apply(ids, to: list, updated: modified)
        blocklistLog.notice("loaded cached \(list.rawValue, privacy: .public): \(ids.count) channels")
    }

    private func apply(_ ids: Set<String>, to list: RemoteList, updated: Date?) {
        let wasActive = blocklist.channelCount(forSource: list.rawValue) > 0
        blocklist.setChannels(ids, forSource: list.rawValue)
        status[list, default: ListStatus()].channelCount = ids.count
        status[list]?.lastUpdated = updated
        if !wasActive { revision += 1 }
    }

    private func cacheURL(for list: RemoteList) -> URL {
        cacheDirectory.appendingPathComponent("\(list.rawValue).txt")
    }

    /// Parses ~90k lines off the main actor.
    private nonisolated static func parse(_ data: Data) async -> Set<String> {
        await Task.detached(priority: .utility) {
            ChannelBlocklistParser.parseChannelIDs(String(decoding: data, as: UTF8.self))
        }.value
    }

    private nonisolated static let defaultFetch: @Sendable (URL) async throws -> Data = { url in
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

// MARK: - AppSettings convenience

extension AppSettings {
    /// The remote blocklists the user has switched on.
    public var enabledRemoteBlocklists: Set<ChannelBlocklistService.RemoteList> {
        var lists: Set<ChannelBlocklistService.RemoteList> = []
        if aiSListBlocklistEnabled { lists.insert(.aiSListBlocklist) }
        if aiSListWarnlistEnabled { lists.insert(.aiSListWarnlist) }
        return lists
    }
}
