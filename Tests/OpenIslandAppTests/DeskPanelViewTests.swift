import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
struct DeskPanelViewTests {
    @Test
    func compactAgeCoversEveryRange() {
        #expect(DeskPanelView.compactAge(hours: 0) == "<1m")
        #expect(DeskPanelView.compactAge(hours: -1) == "<1m")
        #expect(DeskPanelView.compactAge(hours: 0.5) == "30m")
        #expect(DeskPanelView.compactAge(hours: 2.5) == "2.5h")
        #expect(DeskPanelView.compactAge(hours: 26.9) == "26h")
        #expect(DeskPanelView.compactAge(hours: 72) == "3d")
        #expect(DeskPanelView.compactAge(hours: 1e300).hasSuffix("d"))
        #expect(DeskPanelView.compactAge(hours: .infinity) == "?")
    }

    @Test
    func pullRequestBarSplitsMergedAndNeedsYouOverMergedPlusOpen() {
        let split = DeskPanelView.pullRequestBarFractions(.init(merged: 3, open: 13, needsYou: 4))
        #expect(split.merged == 3.0 / 16.0)
        #expect(split.needsYou == 4.0 / 16.0)

        let empty = DeskPanelView.pullRequestBarFractions(.init(merged: 0, open: 0, needsYou: 0))
        #expect(empty.merged == 0 && empty.needsYou == 0)

        let overCounted = DeskPanelView.pullRequestBarFractions(.init(merged: 1, open: 1, needsYou: 5))
        #expect(overCounted.merged + overCounted.needsYou <= 1)
    }

    @Test
    func reviewButtonStartsANewSessionWithPrReview() throws {
        let review = try JSONDecoder().decode(
            DeskFile.Review.self,
            from: Data(#"{"ref": "web#7", "url": "https://github.com/example/web/pull/7", "title": "T", "author": "a", "age": 0.5}"#.utf8)
        )
        let url = try #require(DeskPanelView.reviewSessionURL(for: review))
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "claude")
        #expect(components.host == "code")
        #expect(components.path == "/new")
        #expect(components.queryItems == [URLQueryItem(name: "q", value: "/pr-review https://github.com/example/web/pull/7")])

        let notHTTPS = try JSONDecoder().decode(
            DeskFile.Review.self,
            from: Data(#"{"ref": "x#1", "url": "javascript:alert(1)", "title": "T"}"#.utf8)
        )
        #expect(DeskPanelView.reviewSessionURL(for: notHTTPS) == nil)
    }

    @Test
    func producerErrorAddsHeightInEveryState() {
        let loaded = DeskFileLoader.decode(Data(#"{"schema": 1, "at": "2026-12-01T05:18:06Z"}"#.utf8))
        for result in [DeskLoadResult.missing, .unreadable("bad"), .unsupportedSchema(2), loaded] {
            #expect(
                DeskPanelView.estimatedHeight(for: result, producerError: "desk.py exited 1")
                    > DeskPanelView.estimatedHeight(for: result, producerError: nil)
            )
        }
    }
}
