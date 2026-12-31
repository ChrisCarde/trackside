import AppKit
import Observation
import Sparkle

/// Offers new versions. Installing one quits the app the usual way, so jobs finish first.
@MainActor @Observable
final class Updates {
    private(set) var canCheck = false
    /// Off until you allow it; Sparkle asks the second time the app is opened.
    var checksAutomatically = false {
        didSet {
            guard updater.automaticallyChecksForUpdates != checksAutomatically else { return }
            updater.automaticallyChecksForUpdates = checksAutomatically
        }
    }

    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    private var updater: SPUUpdater { controller.updater }

    /// nil in a demo, and in an app you built yourself: only releases know where updates are.
    init?() {
        guard Demo.current == nil, Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return nil }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        observations = [
            updater.observe(\.canCheckForUpdates, options: .initial) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
            updater.observe(\.automaticallyChecksForUpdates, options: .initial) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            },
        ]
    }

    func check() { updater.checkForUpdates() }

    private func refresh() {
        canCheck = updater.canCheckForUpdates
        checksAutomatically = updater.automaticallyChecksForUpdates
    }
}

/// On the disk image, or where macOS puts a download that was never moved, the app can't update itself.
@MainActor
enum Installation {
    static var needsMoving: Bool {
        let app = Bundle.main.bundleURL
        if app.path.contains("/AppTranslocation/") { return true }
        return (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    static func askToMove() {
        let alert = NSAlert()
        alert.messageText = "Move Trackside to Applications"
        alert.informativeText = "Drag Trackside to your Applications folder, then open it from there. Otherwise it can't update itself."
        alert.addButton(withTitle: "Quit")
        NSApp.activate()
        alert.runModal()
    }
}
