import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        SettingsForm(state: state, permissions: state.permissions)
    }
}

private struct SettingsForm: View {
    @ObservedObject var state: AppState
    @ObservedObject var permissions: PermissionsService
    @State private var microphones = MicrophoneDevice.allInputDevices()

    var body: some View {
        Form {
            Section {
                LabeledContent("Shortcut") {
                    HotkeyRecorderField()
                }
                if state.hotkeySpec == .fn {
                    LabeledContent {
                        Button("Open Keyboard Settings…") {
                            permissions.openKeyboardSettings()
                        }
                    } label: {
                        Text("Fn / Globe can conflict with the macOS Globe key setting. Set it to \u{201C}Do Nothing\u{201D} in Keyboard Settings.")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Hotkey")
            } footer: {
                Text("Hold the shortcut to dictate, or double-press for hands-free.")
                    .foregroundStyle(.secondary)
            }

            Section("Microphone") {
                Picker("Input device", selection: $state.selectedMicrophoneUID) {
                    Text("System Default").tag("")
                    ForEach(microphones) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                .onAppear { microphones = MicrophoneDevice.allInputDevices() }
                micTestRow
            }

            Section("Sound") {
                Toggle("Play sound when recording starts", isOn: $state.playStartSound)
                    .tint(Color.dictaLavender)
                LabeledContent("Recording cue") {
                    HStack(spacing: 8) {
                        Picker("Recording cue", selection: cueSelection) {
                            ForEach(RecordingCue.allCases) { cue in
                                Text(cue.displayName).tag(cue)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Button {
                            SoundPlayer.play(state.recordingCue)
                        } label: {
                            Image(systemName: "play.fill")
                        }
                        .accessibilityLabel("Play sound")
                    }
                }
                .disabled(!state.playStartSound)
            }

            Section {
                modelRow
            } header: {
                Text("Model")
            } footer: {
                Text("Transcribes with parakeet-tdt-0.6b-v3 (CoreML), fully locally after a one-time download (~600 MB). No restart needed.")
                    .foregroundStyle(.secondary)
            }

            permissionsSection
        }
        .formStyle(.grouped)
    }

    private var allPermissionsGranted: Bool {
        permissions.microphone == .granted
            && permissions.accessibility == .granted
            && permissions.inputMonitoring == .granted
    }

    @ViewBuilder private var permissionsSection: some View {
        if allPermissionsGranted {
            Section("Permissions") {
                Label("All permissions granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        } else {
            Section {
                permissionRow(
                    "Microphone",
                    status: permissions.microphone,
                    request: { Task { await permissions.requestMicrophone() } },
                    open: { permissions.openMicrophoneSettings() }
                )
                permissionRow(
                    "Accessibility",
                    status: permissions.accessibility,
                    request: { permissions.requestAccessibility() },
                    open: { permissions.openAccessibilitySettings() }
                )
                permissionRow(
                    "Input Monitoring",
                    status: permissions.inputMonitoring,
                    request: { permissions.requestInputMonitoring() },
                    open: { permissions.openInputMonitoringSettings() }
                )
            } header: {
                Text("Permissions")
            } footer: {
                Text("Dicta needs all three to record, observe the hotkey, and insert text.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Writes through AppState and auditions the cue, so picking from the
    /// menu doubles as a preview.
    private var cueSelection: Binding<RecordingCue> {
        Binding(
            get: { state.recordingCue },
            set: { cue in
                state.recordingCueID = cue.rawValue
                SoundPlayer.play(cue)
            }
        )
    }

    @ViewBuilder private var micTestRow: some View {
        LabeledContent("Test") {
            switch state.micTestState {
            case .idle:
                Button {
                    state.runMicTest()
                } label: {
                    Label("Test Microphone", systemImage: "mic.fill")
                }
            case let .running(level):
                HStack(spacing: 10) {
                    Text("Speak now…")
                        .foregroundStyle(.secondary)
                    levelMeter(level)
                }
            case .passed:
                HStack(spacing: 10) {
                    Label("Audio detected", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Button("Test Again") { state.micTestState = .idle }
                }
            case let .failed(message):
                HStack(spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Button("Test Again") { state.micTestState = .idle }
                }
            }
        }
    }

    private func levelMeter(_ level: Float) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(.green)
                    .frame(width: geo.size.width * CGFloat(min(1, level * 8)))
                    .animation(.linear(duration: 0.05), value: level)
            }
        }
        .frame(width: 140, height: 8)
    }

    @ViewBuilder private var modelRow: some View {
        switch state.modelState {
        case .notDownloaded:
            LabeledContent("Status") {
                Button {
                    state.downloadModel()
                } label: {
                    Label("Download Model", systemImage: "arrow.down.circle.fill")
                }
            }
        case let .downloading(progress):
            LabeledContent("Status") {
                HStack(spacing: 10) {
                    if let progress {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .frame(width: 140)
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                        Text("Preparing…")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        case .ready:
            LabeledContent("Status") {
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case let .failed(message):
            LabeledContent("Status") {
                HStack(spacing: 10) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                        .lineLimit(2)
                    Button("Retry") {
                        state.downloadModel()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func permissionRow(
        _ title: String,
        status: PermissionsService.PermissionState,
        request: @escaping () -> Void,
        open: @escaping () -> Void
    ) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if status == .granted {
                    Label("Granted", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                } else {
                    Button("Request", action: request)
                    Button("Open Settings…", action: open)
                }
            }
        } label: {
            Text(title)
        }
    }
}
