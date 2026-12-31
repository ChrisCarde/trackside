import Foundation
import RunnerCore

/// The settings on screen, and their way into `config.toml`.
@MainActor @Observable
final class SettingsModel {
    enum Message: Equatable { case saved, failed(String) }

    /// What the window shows; ahead of the file while you drag or type.
    private(set) var settings = RunnerSettings()
    private(set) var hasConfig = true
    private(set) var capacity: Docker.Capacity?
    private(set) var message: Message?

    @ObservationIgnored weak var undoManager: UndoManager?
    let url: URL
    private let saver: ConfigSaver
    /// The settings last handed over for saving.
    private var committed = RunnerSettings()
    private var settling: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var unsaved = 0
    private var fading: Task<Void, Never>?

    init() {
        url = Demo.current == nil ? RunnerConfig.defaultURL : Demo.configURL
        saver = Demo.current == nil ? ConfigSaver(url: url) : ConfigSaver(url: url) { _ in nil }
        reload()
    }

    /// While the window is open: notices changes made elsewhere.
    func follow() async {
        await saver.startOver()
        capacity = Demo.current == nil ? await Docker.capacity() : Docker.Capacity(cores: 18, memory: 94 * 1_073_741_824)
        while !Task.isCancelled {
            reload()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func reload() {
        guard settling == nil, unsaved == 0, settings == committed else { return }
        guard let file = try? ConfigFile(contentsOf: url) else { hasConfig = false; return }
        let fresh = RunnerSettings(file)
        hasConfig = true
        if fresh != committed { (settings, committed) = (fresh, fresh) }
    }

    /// Changes what is on screen. It is saved once you pause, or when `settle()` is called.
    func change(whileDragging: Bool = false, _ edit: (inout RunnerSettings) -> Void) {
        var new = settings
        edit(&new)
        guard new != settings else { return }
        settings = new
        settling?.cancel()
        settling = nil
        guard !whileDragging else { return }
        settling = Task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { settle() }
        }
    }

    func change(_ runner: String, whileDragging: Bool = false, _ edit: (inout RunnerSettings.Runner) -> Void) {
        change(whileDragging: whileDragging) { settings in
            if let index = settings.runners.firstIndex(where: { $0.id == runner }) { edit(&settings.runners[index]) }
        }
    }

    func settle() {
        settling?.cancel()
        settling = nil
        let old = committed, new = settings
        guard old != new else { return }
        committed = new
        rememberForUndo(old)
        unsaved += 1
        saving = Task { [previous = saving] in
            await previous?.value
            defer { unsaved -= 1 }
            do {
                try await saver.save(new, changedFrom: old)
                show(.saved)
            } catch {
                // Back to what the file says; nothing in it has changed.
                if let file = try? ConfigFile(contentsOf: url) { committed = RunnerSettings(file) }
                settings = committed
                undoManager?.removeAllActions(withTarget: self)
                show(.failed(error.localizedDescription))
            }
        }
    }

    private func rememberForUndo(_ old: RunnerSettings) {
        guard let undoManager else { return }
        // macOS groups undo steps by input event, and this can run well after the event. In a group
        // of its own, one ⌘Z takes back exactly one change. While undoing, macOS does the grouping.
        let isOwnStep = !undoManager.isUndoing && !undoManager.isRedoing && undoManager.groupingLevel == 0
        let groupsByEvent = undoManager.groupsByEvent
        if isOwnStep {
            undoManager.groupsByEvent = false
            undoManager.beginUndoGrouping()
        }
        undoManager.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated {
                model.settings = old
                model.settle()
            }
        }
        undoManager.setActionName("Change Setting")
        if isOwnStep {
            undoManager.endUndoGrouping()
            undoManager.groupsByEvent = groupsByEvent
        }
    }

    private func show(_ new: Message) {
        message = new
        fading?.cancel()
        guard new == .saved else { return }
        fading = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { message = nil }
        }
    }
}
