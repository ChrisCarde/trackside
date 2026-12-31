import AppKit
import RunnerCore
import ServiceManagement
import SwiftUI

/// The app's own switches, and what applies to every runner.
struct AppPanel: View {
    let model: SettingsModel
    let store: RunnerStore
    let updates: Updates?
    @AppStorage("showInMenuBar", store: Demo.settings) private var showInMenuBar = false
    @AppStorage(Sounds.setting, store: Demo.settings) private var playSounds = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Picker(selection: Binding(get: { store.policy ?? .always }, set: { store.choose($0) })) {
                    Text("Only while Trackside is open").tag(RunPolicy.whileOpen)
                    Text("Always on").tag(RunPolicy.always)
                } label: {
                    Text("Run GitLab Runner")
                }
                Toggle(isOn: Binding(get: { openAtLogin }, set: { setOpenAtLogin($0) })) {
                    Text("Open at login")
                    Text(loginError ?? loginNote)
                }
                if let updates {
                    Toggle("Check for updates automatically", isOn: Bindable(updates).checksAutomatically)
                }
                Toggle("Show in menu bar", isOn: $showInMenuBar)
                Toggle(isOn: $playSounds) {
                    Text("Play sounds")
                    Text("When jobs start, pass or fail, even with the window closed.")
                }
            }
            Section {
                Picker("Ask GitLab for jobs", selection: Binding(
                    get: { model.settings.checkInterval }, set: { seconds in model.change { $0.checkInterval = seconds } })
                ) {
                    ForEach(intervals, id: \.self) { Text($0 == 1 ? "Every second" : "Every \($0) seconds").tag($0) }
                }
                LabeledContent {
                    Button("Open") { open() }
                    Button("Show in Finder") { if !isDemo { NSWorkspace.shared.activateFileViewerSelecting([model.url]) } }
                } label: {
                    Text("Everything else is in config.toml")
                    Text("It holds your runners' tokens, so don't share it.")
                }
                .disabled(!model.hasConfig)
            }
            if store.recommendsAmphetamine {
                Section { AmphetamineTip().environment(\.openURL, OpenURLAction { _ in .systemAction }) }
            }
        }
        .formStyle(.grouped)
        .tint(Theme.amber)
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .contentMargins(.all, 0, for: .scrollContent)
        .onChange(of: playSounds) { if playSounds { Sounds.play(.passed) } }
        .onAppear { openAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private var loginNote: String {
        if store.policy != .whileOpen { return "GitLab Runner starts at login either way." }
        return openAtLogin ? "GitLab Runner starts with it." : "GitLab Runner stays off after a restart until you open Trackside."
    }

    private var isDemo: Bool { Demo.current != nil }

    private var intervals: [Int] { Set([1, 3, 5, 10, 30, 60] + [model.settings.checkInterval]).sorted() }

    /// Not every Mac has an app for .toml files, but every Mac has TextEdit.
    private func open() {
        guard !isDemo else { return }
        if NSWorkspace.shared.urlForApplication(toOpen: model.url) != nil, NSWorkspace.shared.open(model.url) { return }
        NSWorkspace.shared.open([model.url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"), configuration: NSWorkspace.OpenConfiguration())
    }

    private func setOpenAtLogin(_ on: Bool) {
        loginError = nil
        guard !isDemo else { openAtLogin = on; return }
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { loginError = "macOS didn't allow this. Check Login Items in System Settings." }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}
