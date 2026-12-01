import AppKit
import OpenIslandCore
import os

private let soundLog = Logger(subsystem: "app.openisland", category: "sound")

enum NotificationSoundCue: Equatable {
    case attention
    case done

    init(phase: SessionPhase?) {
        self = phase == .completed ? .done : .attention
    }

    var islandResourceName: String {
        switch self {
        case .attention: "island-attention"
        case .done: "island-done"
        }
    }
}

/// Manages notification sound playback: the bundled Island chimes, which
/// differ for prompts and completions, or a macOS system sound.
@MainActor
struct NotificationSoundService {
    private static let soundsDirectory = "/System/Library/Sounds"
    private static let defaultsKey = "notification.sound.name"
    static let islandSoundName = "Island"
    static let defaultSoundName = islandSoundName

    private static var islandSounds: [NotificationSoundCue: NSSound] = [:]

    /// The Island chimes first, then the system sound names (without file extension).
    static func availableSounds() -> [String] {
        let fm = FileManager.default
        let systemSounds = (try? fm.contentsOfDirectory(atPath: soundsDirectory)) ?? []
        return [islandSoundName] + systemSounds
            .filter { $0.hasSuffix(".aiff") }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted()
    }

    /// The currently selected sound name, persisted in UserDefaults.
    static var selectedSoundName: String {
        get {
            UserDefaults.standard.string(forKey: defaultsKey) ?? defaultSoundName
        }
        set {
            UserDefaults.standard.set(newValue, forKey: defaultsKey)
        }
    }

    /// The sound for a name. The Island chime picks its variant from `cue` and
    /// falls back to Bottle if the chime cannot load, so the default never goes silent.
    static func sound(named name: String, cue: NotificationSoundCue) -> NSSound? {
        guard name == islandSoundName else {
            return NSSound(named: NSSound.Name(name))
        }
        if let sound = islandSound(for: cue) {
            return sound
        }
        soundLog.error("Island chime \(cue.islandResourceName, privacy: .public) failed to load; playing Bottle")
        return NSSound(named: NSSound.Name("Bottle"))
    }

    static func play(_ name: String, cue: NotificationSoundCue) {
        guard let sound = sound(named: name, cue: cue) else {
            return
        }
        sound.stop()
        sound.play()
    }

    /// Plays a sound picked in Settings. Island plays both chimes in turn.
    static func preview(_ name: String) {
        play(name, cue: .attention)
        guard name == islandSoundName else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            play(name, cue: .done)
        }
    }

    /// Plays the user-selected notification sound, respecting the mute setting.
    static func playNotification(isMuted: Bool, cue: NotificationSoundCue) {
        guard !isMuted else { return }
        play(selectedSoundName, cue: cue)
    }

    private static func islandSound(for cue: NotificationSoundCue) -> NSSound? {
        if let sound = islandSounds[cue] {
            return sound
        }
        guard let url = Bundle.appResources.url(forResource: cue.islandResourceName, withExtension: "wav"),
              let sound = NSSound(contentsOf: url, byReference: true) else {
            return nil
        }
        islandSounds[cue] = sound
        return sound
    }
}
