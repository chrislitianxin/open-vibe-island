import Foundation
import Testing
@testable import OpenIslandApp

@MainActor
struct NotificationSoundServiceTests {
    @Test
    func islandChimesShipInTheResourceBundle() {
        for name in ["island-attention", "island-done"] {
            #expect(Bundle.appResources.url(forResource: name, withExtension: "wav") != nil)
        }
    }

    @Test
    func islandChimeIsListedFirst() {
        #expect(NotificationSoundService.availableSounds().first == NotificationSoundService.islandSoundName)
    }
}
