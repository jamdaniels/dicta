import ServiceManagement
import SwiftUI

/// macOS keeps this setting, and System Settings can change it too.
struct StartAtLoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Toggle(isOn: Binding(get: { status == .enabled }, set: { set($0) })) {
            Text("Start at login")
            if let error { ErrorLabel(error) }
        }
        .tint(Color.dictaLavender)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = SMAppService.mainApp.status
            if status == .enabled { error = nil }
        }
        if status == .requiresApproval {
            LabeledContent {
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            } label: {
                Text("Turn on Dicta in System Settings.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func set(_ enabled: Bool) {
        error = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            status = SMAppService.mainApp.status
        } catch {
            status = SMAppService.mainApp.status
            // Waiting for approval has its own row.
            if status != .requiresApproval { self.error = "Couldn't change this" }
            AppLog.app.error("start at login failed: \(String(describing: error), privacy: .public)")
        }
    }
}
