import SwiftUI

@main
struct DictaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            Button("Open") { state.openMainWindow(at: .overview) }
            Button("History") { state.openMainWindow(at: .history) }
            MicrophonePicker(state: state)
            Divider()
            UpdateButton(updater: state.updater)
            Button("Settings…") { state.openMainWindow(at: .settings) }
                .keyboardShortcut(",")
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            // The icon stays constant while recording — macOS already shows its
            // own microphone indicator in the menu bar.
            Image(nsImage: MenuBarIcon.buddy)
                .accessibilityLabel(AppIdentity.name)
                .onAppear {
                    // The menu-bar label is the app's only persistent view; use
                    // it to start lifetime services and bridge openWindow to
                    // AppState.
                    state.openMainWindowAction = { openWindow(id: "main") }
                    appDelegate.reopen = { state.openMainWindow() }
                    state.startServices()
                }
        }

        // A single-instance Window (not WindowGroup) so launch/scene
        // restoration can't spawn a second window behind the visible one.
        Window(AppIdentity.name, id: "main") {
            MainWindow()
                .environmentObject(state)
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 680, height: 600)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("About Dicta") { AboutPanel.show() }
                UpdateButton(updater: state.updater)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { state.openMainWindow(at: .settings) }
                    .keyboardShortcut(",")
            }
        }
    }
}
