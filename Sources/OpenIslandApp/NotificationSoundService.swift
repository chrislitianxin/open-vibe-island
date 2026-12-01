import AppKit

enum NotificationSoundCue {
    case attention
    case done

    fileprivate var islandResourceName: String {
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

    /// Plays a sound by name. The Island chime picks its variant from `cue`.
    static func play(_ name: String, cue: NotificationSoundCue = .attention) {
        let sound = name == islandSoundName
            ? islandSound(for: cue)
            : NSSound(named: NSSound.Name(name))
        guard let sound else {
            return
        }
        sound.stop()
        sound.play()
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
