import SwiftUI

/// Chooses the microphone, in Settings and as a submenu of the menu bar menu.
struct MicrophonePicker: View {
    @ObservedObject var state: AppState

    var body: some View {
        Picker("Microphone", selection: $state.activeMicrophoneUID) {
            if state.microphones.isEmpty {
                Text("No microphones available").tag("")
            } else {
                ForEach(state.microphones) { device in
                    Text(device.name).tag(device.uid)
                }
            }
        }
        .disabled(state.microphones.isEmpty)
    }
}
