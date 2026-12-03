import Foundation
import OpenIslandCore
import Testing
@testable import OpenIslandApp

@MainActor
struct NotificationSoundServiceTests {
    @Test
    func completedSessionsGetTheDoneChimeAndPromptsTheAttentionChime() {
        #expect(NotificationSoundCue(phase: .completed) == .done)
        #expect(NotificationSoundCue(phase: .waitingForApproval) == .attention)
        #expect(NotificationSoundCue(phase: .waitingForAnswer) == .attention)
        #expect(NotificationSoundCue(phase: nil) == .attention)
    }

    @Test
    func eachCueHasItsOwnBundledChime() {
        let attention = Bundle.appResources.url(forResource: NotificationSoundCue.attention.islandResourceName, withExtension: "wav")
        let done = Bundle.appResources.url(forResource: NotificationSoundCue.done.islandResourceName, withExtension: "wav")
        #expect(attention != nil)
        #expect(done != nil)
        #expect(attention != done)
        #expect(NotificationSoundCue.attention.islandResourceName == "island-attention")
        #expect(NotificationSoundCue.done.islandResourceName == "island-done")
    }

    @Test
    func islandIsTheDefaultAndFirstListedSound() {
        #expect(NotificationSoundService.defaultSoundName == NotificationSoundService.islandSoundName)
        #expect(NotificationSoundService.availableSounds().first == NotificationSoundService.islandSoundName)
    }

    @Test
    func islandResolvesToAPlayableSoundForBothCues() {
        let name = NotificationSoundService.islandSoundName
        #expect(NotificationSoundService.sound(named: name, cue: .attention) != nil)
        #expect(NotificationSoundService.sound(named: name, cue: .done) != nil)
    }

    @Test
    func rabbitChimesAreListedAfterIslandAndResolveToPlayableSounds() {
        let names = NotificationSoundService.rabbitSoundResources.map(\.key)
        #expect(names == ["Rabbit Hop", "Rabbit Kalimba", "Rabbit Boing", "Rabbit Squeak"])
        #expect(Array(NotificationSoundService.availableSounds().dropFirst().prefix(names.count)) == names)
        for name in names {
            #expect(NotificationSoundService.sound(named: name, cue: .attention) != nil)
            #expect(NotificationSoundService.sound(named: name, cue: .done) != nil)
        }
    }
}
