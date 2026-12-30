import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage("showInMenuBar", store: Demo.settings) private var showInMenuBar = false
    @AppStorage(Sounds.setting, store: Demo.settings) private var playSounds = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: setOpenAtLogin))
            if let loginError { Text(loginError).font(.callout).foregroundStyle(.secondary) }
            Toggle("Show in menu bar", isOn: $showInMenuBar)
            Toggle(isOn: $playSounds) {
                Text("Play sounds")
                Text("When jobs start, pass or fail, even with the window closed.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 360)
        .fixedSize()
        .onChange(of: playSounds) { if playSounds { Sounds.play(.passed) } }
        .onAppear { openAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setOpenAtLogin(_ on: Bool) {
        loginError = nil
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { loginError = "macOS didn't allow this. Check Login Items in System Settings." }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}
