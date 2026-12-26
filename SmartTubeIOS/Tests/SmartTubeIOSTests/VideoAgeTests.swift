import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Tile publish date
//
// Since late 2026 TVHTML5 tiles put the views and date on the *first* metadata line, after the
// channel name, as abbreviated text ("315K", "1d ago"). The full wording ("1 day ago") is only in
// the item's accessibility label. Shape copied from a live signed-in Home response.

private func lineItem(_ text: String, label: String? = nil) -> [String: Any] {
    var textObject: [String: Any] = ["simpleText": text]
    if let label { textObject["accessibility"] = ["accessibilityData": ["label": label]] }
    return ["lineItemRenderer": ["text": textObject]]
}

private func makeTile(lines: [[[String: Any]]]) -> [String: Any] {
    [
        "contentType": "TILE_CONTENT_TYPE_VIDEO",
        "onSelectCommand": ["watchEndpoint": ["videoId": "agetile0001"]],
        "header": ["tileHeaderRenderer": [:] as [String: Any]],
        "metadata": [
            "tileMetadataRenderer": [
                "title": ["simpleText": "Age Video"],
                "lines": lines.map { ["lineRenderer": ["items": $0]] },
            ]
        ],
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

@Suite("parseTileRenderer publish date")
struct TilePublishDateTests {

    @Test("reads the abbreviated date's accessibility label on the first line")
    func readsFirstLineAccessibilityLabel() async throws {
        let tile = makeTile(lines: [
            [
                lineItem("PBS NewsHour"),
                lineItem("   "),
                lineItem("315K", label: "315 thousand views"),
                lineItem("   "),
                lineItem("1d ago", label: "1 day ago"),
            ]
        ])
        let video = try await parse(tile)
        let publishedAt = try #require(video.publishedAt)
        #expect(abs(Date().timeIntervalSince(publishedAt) - 86_400) < 60)
        #expect(video.publishedTimeText == "1 day ago")
    }

    @Test("still reads a full date on a second line")
    func readsSecondLine() async throws {
        let tile = makeTile(lines: [[lineItem("Channel")], [lineItem("1.2M views"), lineItem("2 years ago")]])
        let video = try await parse(tile)
        #expect(video.publishedAt != nil)
        #expect(video.publishedTimeText == "2 years ago")
    }

    @Test("never reads a date from the channel name")
    func ignoresChannelName() async throws {
        let tile = makeTile(lines: [[lineItem("3 days ago")]])
        let video = try await parse(tile)
        #expect(video.publishedAt == nil)
    }
}

// MARK: - VideoAge

@Suite("VideoAge picks the largest whole unit")
struct VideoAgeTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let english = Locale(identifier: "en_US")

    private func label(secondsAgo: TimeInterval) -> String? {
        VideoAge.label(publishedAt: now.addingTimeInterval(-secondsAgo), now: now, locale: english)
    }

    @Test(
        "components",
        arguments: [
            (600, DateComponents(hour: 1)),
            (18_000, DateComponents(hour: 5)),
            (86_040, DateComponents(hour: 23)),
            (86_400, DateComponents(day: 1)),
            (1_209_600, DateComponents(day: 14)),
            (2_592_000, DateComponents(month: 1)),
            (31_449_600, DateComponents(month: 12)),
            (31_536_000, DateComponents(year: 1)),
            (94_608_000, DateComponents(year: 3)),
        ] as [(TimeInterval, DateComponents)])
    func components(secondsAgo: TimeInterval, expected: DateComponents) {
        #expect(VideoAge.components(publishedAt: now.addingTimeInterval(-secondsAgo), now: now) == expected)
    }

    @Test("a parsed \"1 year ago\" stays one year, not 11 months")
    func parsedYearStaysAYear() {
        #expect(VideoAge.components(publishedAt: now.addingTimeInterval(-365 * 86_400), now: now)?.year == 1)
    }

    @Test("future dates have no age")
    func futureIsNil() {
        #expect(label(secondsAgo: -3_600) == nil)
    }

    @Test("labels are abbreviated")
    func abbreviatedLabels() {
        #expect(label(secondsAgo: 5 * 3_600) == "5h")
        #expect(label(secondsAgo: 3 * 86_400) == "3d")
        #expect(label(secondsAgo: 60 * 86_400) == "2mo")
        #expect(label(secondsAgo: 2 * 365 * 86_400) == "2y")
    }
}
