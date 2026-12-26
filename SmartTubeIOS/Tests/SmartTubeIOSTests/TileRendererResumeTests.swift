import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - TileRendererResumeTests
//
// TV tiles for partly watched videos carry both a resume overlay (whole-percent
// `percentDurationWatched`) and the exact resume point in
// `onSelectCommand.watchEndpoint.startTimeSeconds`. Verified against a live
// signed-in TVHTML5 /next response (48% ↔ startTimeSeconds 560).

private func makeTile(startTimeSeconds: Any?, percent: Double?) -> [String: Any] {
    var watchEndpoint: [String: Any] = ["videoId": "resumetile1"]
    if let startTimeSeconds { watchEndpoint["startTimeSeconds"] = startTimeSeconds }
    var header: [String: Any] = [:]
    if let percent {
        header["thumbnailOverlays"] = [
            ["thumbnailOverlayResumePlaybackRenderer": ["percentDurationWatched": percent]]
        ]
    }
    return [
        "contentType": "TILE_CONTENT_TYPE_VIDEO",
        "onSelectCommand": ["watchEndpoint": watchEndpoint],
        "header": ["tileHeaderRenderer": header],
        "metadata": ["tileMetadataRenderer": ["title": ["simpleText": "Resume Video"]]],
    ]
}

private func parse(_ tile: [String: Any]) async throws -> Video {
    let response: [String: Any] = [
        "contents": [
            "sectionListRenderer": ["contents": [["itemSectionRenderer": ["contents": [["tileRenderer": tile]]]]]]
        ]
    ]
    let group = try await InnerTubeAPI().parseVideoGroupForTesting(response, title: nil)
    return try #require(group.videos.first)
}

@Suite("parseTileRenderer resume point")
struct TileRendererResumeTests {

    @Test("reads startTimeSeconds when the tile has a resume overlay")
    func readsResumeSeconds() async throws {
        let video = try await parse(makeTile(startTimeSeconds: 560, percent: 48))
        #expect(video.watchProgress == 0.48)
        #expect(video.resumeSeconds == 560)
    }

    @Test("ignores startTimeSeconds without a resume overlay")
    func ignoresWithoutOverlay() async throws {
        let video = try await parse(makeTile(startTimeSeconds: 90, percent: nil))
        #expect(video.resumeSeconds == nil)
    }

    @Test("nil when the tile has an overlay but no start time")
    func nilWithoutStartTime() async throws {
        let video = try await parse(makeTile(startTimeSeconds: nil, percent: 30))
        #expect(video.watchProgress == 0.3)
        #expect(video.resumeSeconds == nil)
    }
}

@Suite("Related videos watch-progress enrichment")
struct RelatedWatchProgressTests {

    @Test("copies progress from TV tiles onto matching WEB related videos, keeping order")
    func enrichesMatchingVideos() {
        let web = [
            Video(id: "a", title: "A", channelTitle: "c"),
            Video(id: "b", title: "B", channelTitle: "c"),
        ]
        let tv = [
            Video(id: "b", title: "B", channelTitle: "c", watchProgress: 0.48, resumeSeconds: 560),
            Video(id: "z", title: "Z", channelTitle: "c", watchProgress: 0.2),
        ]
        let result = InnerTubeAPI.applyingWatchProgress(from: tv, to: web)
        #expect(result.map(\.id) == ["a", "b"])
        #expect(result[0].watchProgress == nil)
        #expect(result[1].watchProgress == 0.48)
        #expect(result[1].resumeSeconds == 560)
    }
}
