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
    @State private var microphones: [MicrophoneDevice] = []
    @State private var showingAPIKeySheet = false

    var body: some View {
        Form {
            Section {
                // A plain centered HStack instead of LabeledContent: the latter
                // aligns its label to the content's first text baseline, which
                // the keycap's vertical padding pushes down, leaving "Shortcut"
                // visually un-centered against the controls.
                HStack {
                    Text("Shortcut")
                    Spacer(minLength: 12)
                    HotkeyListEditor(state: state)
                }
                if state.hotkeySpecs.contains(.fn) {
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
                Text("Hold a shortcut to dictate, or double-press for hands-free. Use + to add another, for example for an external keyboard.")
                    .foregroundStyle(.secondary)
            }

            Section("Microphone") {
                Picker("Input device", selection: $state.selectedMicrophoneUID) {
                    if microphones.isEmpty {
                        Text("No microphones available").tag("")
                    } else {
                        ForEach(microphones) { device in
                            Text(device.name).tag(device.uid)
                        }
                    }
                }
                .disabled(microphones.isEmpty)
                .onAppear { refreshMicrophones() }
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

            transcriptionSection

            permissionsSection

            Section {
                Button("Quit Dicta") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingAPIKeySheet) {
            APIKeySheet(state: state, provider: state.transcriptionProvider)
        }
    }

    @ViewBuilder private var permissionsSection: some View {
        if permissions.allGranted {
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

    private var providerSelection: Binding<TranscriptionProvider> {
        Binding(
            get: { state.transcriptionProvider },
            set: { state.transcriptionProvider = $0 }
        )
    }

    private var cleanupSelection: Binding<TranscriptionCleanupLevel> {
        Binding(
            get: { state.xaiCleanupLevel },
            set: { state.xaiCleanupLevel = $0 }
        )
    }

    private func refreshMicrophones() {
        state.refreshMicrophoneSelection()
        microphones = MicrophoneDevice.allInputDevices()
    }

    @ViewBuilder private var transcriptionSection: some View {
        Section {
            Picker("Provider", selection: providerSelection) {
                ForEach(TranscriptionProvider.allCases) { provider in
                    Text(provider.displayName).tag(provider)
                }
            }
            providerDetails
        } header: {
            Text("Transcription")
        } footer: {
            switch state.transcriptionProvider {
            case .localParakeet:
                Text("Parakeet runs locally after a one-time download. Audio stays on this Mac.")
                    .foregroundStyle(.secondary)
            case .localCohere:
                Text("Cohere Transcribe 2 Nano runs locally after a one-time download. Audio stays on this Mac.")
                    .foregroundStyle(.secondary)
            case .xai:
                Text("xAI sends each completed recording to the xAI Speech to Text API for transcription and formatting.")
                    .foregroundStyle(.secondary)
            case .openRouter:
                Text("OpenRouter sends each completed recording to the selected model's provider.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var providerDetails: some View {
        switch state.transcriptionProvider {
        case .localParakeet:
            modelRow
        case .localCohere:
            modelRow
            Picker("Language", selection: $state.cohereLanguageCode) {
                Text("Automatic").tag("")
                ForEach(CohereTranscriber.languages, id: \.code) { language in
                    Text(language.name).tag(language.code)
                }
            }
        case .xai:
            xaiRows
        case .openRouter:
            openRouterRows
        }
    }

    @ViewBuilder private func apiKeyRows(for provider: TranscriptionProvider) -> some View {
        let status = state.apiKeyStatus[provider] ?? AppState.APIKeyStatus()
        LabeledContent("API key") {
            HStack(spacing: 8) {
                if status.isSaved {
                    Button("Change…") { showingAPIKeySheet = true }
                    Button("Remove") { state.removeAPIKey(for: provider) }
                } else {
                    Button("Set Key…") { showingAPIKeySheet = true }
                }
            }
        }
        LabeledContent("Status") {
            if let error = status.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
            } else if status.isSaved {
                Label("API key saved", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Label("API key required", systemImage: "key.fill")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var openRouterRows: some View {
        apiKeyRows(for: .openRouter)
        Picker("Model", selection: $state.openRouterModel) {
            ForEach(OpenRouterModel.allCases) { model in
                Text(model.displayName).tag(model)
            }
        }
        Picker("Language", selection: $state.openRouterLanguageCode) {
            Text("English").tag("en")
            Text("Automatic").tag("")
        }
    }

    @ViewBuilder private var xaiRows: some View {
        apiKeyRows(for: .xai)
        Picker("Language", selection: $state.xaiLanguageCode) {
            ForEach(XAILanguages.supported) { language in
                Text(language.name).tag(language.code)
            }
        }
        Toggle("Format numbers and currencies", isOn: $state.xaiFormatText)
            .tint(Color.dictaLavender)
        Picker(selection: cleanupSelection) {
            ForEach(TranscriptionCleanupLevel.allCases) { level in
                Text(level.displayName).tag(level)
            }
        } label: {
            Text("Cleanup")
            Text(state.xaiCleanupLevel.description)
        }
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
                    // Always show a spinning indicator so the row keeps moving
                    // even while the download fraction sits flat between large
                    // model files or during the final load phase (which reports
                    // no progress) — otherwise the UI looks stuck.
                    ProgressView()
                        .controlSize(.small)
                    if let progress, progress < 1 {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .frame(width: 120)
                            .animation(.easeInOut, value: progress)
                        Text(progress, format: .percent.precision(.fractionLength(0)))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text(progress == nil ? "Preparing…" : "Finishing setup…")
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

/// The "+ keycap keycap…" row for binding one or more hotkeys. The plus button
/// appends a new slot that captures immediately; each bound hotkey can be
/// re-recorded by clicking it or removed once more than one is set.
private struct HotkeyListEditor: View {
    @ObservedObject var state: AppState
    @State private var addingNew = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                addingNew = true
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .disabled(addingNew || state.isCapturingHotkey || state.hotkeySpecs.count >= HotkeySpec.maximumCount)
            .help("Add another hotkey")
            .accessibilityLabel("Add another hotkey")

            ForEach(Array(state.hotkeySpecs.enumerated()), id: \.element) { index, spec in
                HotkeyRecorderField(
                    spec: spec,
                    canRemove: state.hotkeySpecs.count > 1 && !addingNew,
                    onCapture: { state.setHotkey($0, at: index) },
                    onRemove: { state.removeHotkey(at: index) }
                )
            }

            if addingNew {
                HotkeyRecorderField(
                    spec: nil,
                    autoStart: true,
                    onCapture: { state.addHotkey($0); addingNew = false },
                    onRemove: { addingNew = false }
                )
            }
        }
    }
}

/// A focused modal for entering a cloud provider's API key. The key is masked
/// while typing and persisted to the Keychain through AppState on save.
private struct APIKeySheet: View {
    @ObservedObject var state: AppState
    let provider: TranscriptionProvider
    @Environment(\.dismiss) private var dismiss
    @State private var apiKey = ""
    @State private var errorMessage: String?

    private var trimmedKey: String {
        apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(state.apiKeyStatus[provider]?.isSaved == true ? "Change" : "Set") \(provider.displayName) API Key")
                    .font(.headline)
                Text("Stored securely in your macOS Keychain. It never leaves this Mac except to call the \(provider.displayName) API.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SecureField(provider == .xai ? "xai-..." : "sk-or-...", text: $apiKey)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedKey.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func save() {
        guard !trimmedKey.isEmpty else { return }
        state.saveAPIKey(trimmedKey, for: provider)
        if let error = state.apiKeyStatus[provider]?.error {
            errorMessage = error
        } else {
            dismiss()
        }
    }
}
