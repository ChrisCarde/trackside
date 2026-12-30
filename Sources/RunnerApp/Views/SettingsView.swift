import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage("showInMenuBar") private var showInMenuBar = false
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: setOpenAtLogin))
            if let loginError { Text(loginError).font(.callout).foregroundStyle(.secondary) }
            Toggle("Show in menu bar", isOn: $showInMenuBar)
        }
        .formStyle(.grouped)
        .frame(width: 360)
        .fixedSize()
        .onAppear { openAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setOpenAtLogin(_ on: Bool) {
        loginError = nil
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { loginError = "macOS didn't allow this. Check Login Items in System Settings." }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }
}
