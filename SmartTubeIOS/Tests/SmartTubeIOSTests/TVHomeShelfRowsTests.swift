import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("TV home shelves split into titled rows")
struct TVHomeShelfRowsTests {
    private func tile(_ id: String) -> [String: Any] {
        [
            "tileRenderer": [
                "contentType": "TILE_CONTENT_TYPE_VIDEO",
                "contentId": id,
                "onSelectCommand": ["watchEndpoint": ["videoId": id]],
                "metadata": ["tileMetadataRenderer": ["title": ["simpleText": "Video \(id)"]]],
            ] as [String: Any]
        ]
    }

    private func shelf(title: [String: Any], ids: [String], rowContinuation: String? = nil) -> [String: Any] {
        var list: [String: Any] = ["items": ids.map(tile)]
        if let rowContinuation {
            list["continuations"] = [["nextContinuationData": ["continuation": rowContinuation]]]
        }
        var renderer: [String: Any] = ["content": ["horizontalListRenderer": list]]
        renderer.merge(title) { _, new in new }
        return ["shelfRenderer": renderer]
    }

    private func response(_ shelves: [[String: Any]], continuation: String? = nil) -> [String: Any] {
        var list: [String: Any] = ["contents": shelves]
        if let continuation {
            list["continuations"] = [["nextContinuationData": ["continuation": continuation]]]
        }
        return [
            "contents": [
                "tvBrowseRenderer": [
                    "content": ["tvSurfaceContentRenderer": ["content": ["sectionListRenderer": list]]]
                ]
            ]
        ]
    }

    @Test("each shelfRenderer becomes its own row with its title, in order")
    func splitsShelvesWithTitles() async {
        let json = response(
            [
                shelf(title: ["title": ["simpleText": "Continue watching"]], ids: ["a1", "a2"]),
                shelf(
                    title: ["headerRenderer": ["shelfHeaderRenderer": ["title": ["runs": [["text": "Music"]]]]]],
                    ids: ["b1", "b2", "b3"]),
                shelf(
                    title: [
                        "headerRenderer": [
                            "shelfHeaderRenderer": [
                                "avatarLockup": ["avatarLockupRenderer": ["title": ["simpleText": "Channel X"]]]
                            ]
                        ]
                    ],
                    ids: ["c1"]),
            ], continuation: "next-page")

        let rows = await InnerTubeAPI().parseVideoGroupRowsForTesting(json)

        #expect(rows.map(\.title) == ["Continue watching", "Music", "Channel X"])
        #expect(rows.map { $0.videos.map(\.id) } == [["a1", "a2"], ["b1", "b2", "b3"], ["c1"]])
        #expect(rows.allSatisfy { $0.layout == .row })
        #expect(rows.last?.nextPageToken == "next-page")
        #expect(rows.dropLast().allSatisfy { $0.nextPageToken == nil })
    }

    @Test("the page token is the shelf list's, not the last shelf's sideways continuation")
    func pageTokenIgnoresRowContinuations() async {
        let json = response(
            [
                shelf(title: ["title": ["simpleText": "Recommended"]], ids: ["a1"], rowContinuation: "row-a"),
                shelf(title: ["title": ["simpleText": "Dogs"]], ids: ["b1"], rowContinuation: "row-b"),
            ], continuation: "more-shelves")

        let rows = await InnerTubeAPI().parseVideoGroupRowsForTesting(json)

        #expect(rows.last?.nextPageToken == "more-shelves")
    }

    @Test("a sectionListContinuation page splits into rows and carries the next shelf-list token")
    func continuationPageSplitsIntoRows() async {
        let json: [String: Any] = [
            "continuationContents": [
                "sectionListContinuation": [
                    "contents": [
                        shelf(
                            title: ["title": ["simpleText": "Science"]], ids: ["s1", "s2"], rowContinuation: "row-s"),
                        shelf(title: ["title": ["simpleText": "Baking"]], ids: ["k1"], rowContinuation: "row-k"),
                    ],
                    "continuations": [["nextContinuationData": ["continuation": "page-3"]]],
                ]
            ]
        ]

        let rows = await InnerTubeAPI().parseVideoGroupRowsForTesting(json)

        #expect(rows.map(\.title) == ["Science", "Baking"])
        #expect(rows.last?.nextPageToken == "page-3")
    }
}
