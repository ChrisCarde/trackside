import AppKit

/// Quiet cues from the sounds macOS comes with. Off until turned on in Settings.
@MainActor
enum Sounds {
    static let setting = "playSounds"

    enum Cue {
        case started, passed, failed, allPassed

        fileprivate var sound: (name: String, volume: Float) {
            switch self {
            case .started: ("Tink", 0.25)
            case .passed: ("Glass", 0.25)
            case .failed: ("Basso", 0.3)
            case .allPassed: ("Hero", 0.3)
            }
        }
    }

    private static var lastPlayed = Date.distantPast

    static func play(_ cue: Cue) {
        guard Demo.settings.bool(forKey: setting) else { return }
        // Jobs come in bursts; one tick for several is enough. A failure is always heard.
        guard cue == .failed || cue == .allPassed || Date.now.timeIntervalSince(lastPlayed) > 0.8 else { return }
        lastPlayed = .now
        let (name, volume) = cue.sound
        guard let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = volume
        sound.play()
    }
}
