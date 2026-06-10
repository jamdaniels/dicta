import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var microphones = MicrophoneDevice.allInputDevices()
    @State private var customKeyCode = "49"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text("Settings")
                    .font(.largeTitle.weight(.semibold))

                settingsGroup("Hotkey", systemImage: "keyboard") {
                    hotkey
                }
                Divider()

                settingsGroup("Microphone", systemImage: "mic") {
                    microphone
                }
                Divider()

                settingsGroup("Permissions", systemImage: "lock") {
                    permissions
                }
                Divider()

                settingsGroup("Model", systemImage: "cpu") {
                    model
                }
                Divider()

                settingsGroup("Sound", systemImage: "speaker.wave.2") {
                    sound
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var hotkey: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsRow("Current") {
                Text(state.hotkeySpec.displayName)
                    .foregroundStyle(.secondary)
            }

            settingsRow("Preset") {
                Picker("", selection: Binding(
                    get: { state.hotkeySpec == .fn ? "fn" : "custom" },
                    set: { if $0 == "fn" { state.hotkeySpec = .fn } }
                )) {
                    Text("Fn / Globe").tag("fn")
                    Text("Custom").tag("custom")
                }
                .labelsHidden()
                .frame(width: 180)
            }

            settingsRow("Custom shortcut") {
                TextField("Key code", text: $customKeyCode)
                    .frame(width: 86)
                Button("Use Command + Key") {
                    if let code = UInt16(customKeyCode), let spec = try? HotkeySpec(modifiers: [.command], keyCode: code) {
                        state.hotkeySpec = spec
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Fn / Globe can conflict with the macOS Keyboard setting for the Globe key.")
                    .foregroundStyle(.secondary)
                Button("Open Keyboard Settings") {
                    state.permissions.openKeyboardSettings()
                }
            }
            .padding(.top, 4)
        }
    }

    private var microphone: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsRow("Input") {
                Picker("", selection: Binding(
                    get: { state.selectedMicrophoneID },
                    set: { state.selectedMicrophoneID = $0 }
                )) {
                    Text("System Default").tag(0)
                    ForEach(microphones) { device in
                        Text(device.name).tag(Int(device.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 320)
            }
            Button("Refresh") {
                microphones = MicrophoneDevice.allInputDevices()
            }
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            permissionRow("Microphone", state.permissions.microphone) {
                Task { await state.permissions.requestMicrophone() }
            }
            permissionRow("Accessibility", state.permissions.accessibility) {
                state.permissions.requestAccessibility()
            }
            permissionRow("Input Monitoring", state.permissions.inputMonitoring) {
                state.permissions.requestInputMonitoring()
            }
            Button("Refresh") { state.permissions.refresh() }
        }
    }

    private var model: some View {
        VStack(alignment: .leading, spacing: 8) {
            settingsRow("ASR model") {
                Text("FluidInference/parakeet-tdt-0.6b-v3-coreml")
                    .foregroundStyle(.secondary)
            }
            Text("Downloaded on first transcription and used locally afterward.")
                .foregroundStyle(.secondary)
        }
    }

    private var sound: some View {
        VStack(alignment: .leading, spacing: 12) {
            settingsRow("Start sound") {
                Toggle("Play", isOn: .constant(true))
            }
            settingsRow("Preview") {
                Button {
                    NSSound(named: "blip.wav")?.play()
                } label: {
                    Image(systemName: "play.fill")
                }
                .help("Play sound")
                .accessibilityLabel("Play sound")
            }
        }
    }

    private func settingsGroup<Content: View>(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingsRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
                .frame(width: 150, alignment: .leading)
                .foregroundStyle(.secondary)
            content()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func permissionRow(_ title: String, _ status: PermissionsService.PermissionState, action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Label(title, systemImage: status == .granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(status == .granted ? .green : .orange)
            Spacer()
            Text(status.rawValue)
                .foregroundStyle(.secondary)
            Button(status == .granted ? "Open" : "Request", action: action)
        }
    }
}
