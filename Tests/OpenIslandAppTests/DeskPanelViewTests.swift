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
