import AppKit
import RunnerCore
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        // Used by scripts/build-app.sh so the icon has a single source.
        if let flag = CommandLine.arguments.firstIndex(of: "--export-icon"),
           CommandLine.arguments.indices.contains(flag + 1) {
            exportIcon(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
        } else if let flag = CommandLine.arguments.firstIndex(of: Watcher.flag),
                  CommandLine.arguments.indices.contains(flag + 1), let app = pid_t(CommandLine.arguments[flag + 1]) {
            // The helper: never becomes an app, so it has no window and no place in the Dock.
            Task {
                await Watcher.watch(app: app)
                exit(0)
            }
            RunLoop.main.run()
        } else {
            TracksideApp.main()
        }
    }

    @MainActor private static func exportIcon(to folder: URL) {
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
                try? IconArt().png(pixels: points * scale)?.write(to: folder.appending(path: name))
            }
        }
    }
}

struct TracksideApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @AppStorage("showInMenuBar", store: Demo.settings) private var showInMenuBar = false

    var body: some Scene {
        Window("Trackside", id: JobsWindow.id) {
            JobsWindow(store: delegate.store)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 640, height: 560)
        .commands {
            CommandGroup(after: .appInfo) {
                if let updates = delegate.updates { CheckForUpdates(updates: updates) }
            }
        }

        Settings { SettingsWindow(model: delegate.settings, store: delegate.store, updates: delegate.updates) }

        MenuBarExtra(isInserted: $showInMenuBar) {
            MenuBarMenu(store: delegate.store)
        } label: {
            MenuBarLabel(status: delegate.store.status)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = RunnerStore()
    let settings = SettingsModel()
    let updates = Installation.needsMoving ? nil : Updates()
    private lazy var quitter = Quitter(store: store)

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard Installation.needsMoving else { return }
        Installation.askToMove()
        // Nothing has started yet, so there is nothing to wind down.
        exit(0)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.start()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [store] _ in MainActor.assumeIsolated { store.wake() } }
        // Opened at login: stay in the Dock instead of putting a window in the way.
        let event = NSAppleEventManager.shared().currentAppleEvent
        if event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            DispatchQueue.main.async { NSApp.windows.filter(\.canBecomeMain).forEach { $0.close() } }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? { DockStatus.menu(for: store) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { quitter.shouldTerminate() }
}

private struct CheckForUpdates: View {
    let updates: Updates

    var body: some View {
        Button("Check for Updates…") { updates.check() }
            .disabled(!updates.canCheck)
    }
}

private struct MenuBarLabel: View {
    let status: RunnerStatus

    var body: some View {
        Image(systemName: symbol)
        if case .running(let jobs) = status { Text("\(jobs)") }
    }

    private var symbol: String {
        switch status {
        case .off: "pause.circle"
        case .problem: "exclamationmark.triangle"
        case .running: "play.circle.fill"
        case .finishing, .finishingThenQuitting, .finishingThenOn, .stoppingNow, .waitingForDocker, .sleeping: "hourglass"
        default: "play.circle"
        }
    }
}

private struct MenuBarMenu: View {
    let store: RunnerStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(store.status.sentence)
        if let hint = store.conditions.hint { Text(hint) }
        ForEach(StatusAction.available(for: store.status)) { action in
            Button(action.title) { action.perform(on: store) }
        }
        Divider()
        Button("Open Trackside") {
            openWindow(id: JobsWindow.id)
            NSApp.activate()
        }
        SettingsLink()
        Button("Quit Trackside") { NSApp.terminate(nil) }
    }
}
