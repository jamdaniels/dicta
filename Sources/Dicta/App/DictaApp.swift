import SwiftUI

@main
struct DictaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra("Dicta", systemImage: state.isRecording ? "waveform.badge.mic" : "waveform") {
            Button("Open") {
                state.selectedSection = .overview
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button("Settings") {
                state.selectedSection = .settings
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
        }

        WindowGroup("Dicta", id: "main") {
            MainWindow()
                .environmentObject(state)
                .onAppear { state.startServices() }
                .onDisappear { state.stopServices() }
        }
        .defaultSize(width: 980, height: 640)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}
