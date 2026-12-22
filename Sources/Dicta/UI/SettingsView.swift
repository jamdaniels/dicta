import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case dictation = "Dictation"
    case audio = "Audio"
    case transcription = "Transcription"
    case permissions = "Permissions"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .dictation: return "keyboard"
        case .audio: return "mic"
        case .transcription: return "waveform"
        case .permissions: return "checkmark.shield"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        SettingsContent(state: state, permissions: state.permissions)
    }
}

private struct SettingsContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var permissions: PermissionsService
    @State private var microphones: [MicrophoneDevice] = []
    @State private var showingAPIKeySheet = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .sidebarPane(width: 200)
            GeometryReader { geometry in
                Form {
                    switch state.selectedSettingsPane {
                    case .dictation: dictationSection
                    case .audio: audioSection
                    case .transcription: transcriptionSection
                    case .permissions: permissionsSection
                    }
                }
                .formStyle(.grouped)
                // Keeps labels close to their controls in a wide window. A
                // margin, not a frame, so the title bar effect spans the pane.
                .contentMargins(.trailing, max(0, geometry.size.width - 560), for: .scrollContent)
            }
        }
        .onAppear { refreshMicrophones() }
        .sheet(isPresented: $showingAPIKeySheet) {
            APIKeySheet(state: state, provider: state.transcriptionProvider)
        }
    }

    private var sidebar: some View {
        List(selection: Binding<SettingsPane?>(
            get: { state.selectedSettingsPane },
            set: { if let pane = $0 { state.selectedSettingsPane = pane } }
        )) {
            ForEach(SettingsPane.allCases) { pane in
                // Not a Label: that lines the icon up with the first line of text.
                HStack(spacing: 8) {
                    Image(systemName: pane.systemImage)
                        .imageScale(.large)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pane.rawValue)
                        Text(summary(of: pane))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if needsAttention(pane) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.yellow)
                            .accessibilityLabel("Needs attention")
                    }
                }
                .padding(.vertical, 4)
                .tag(pane)
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                NSApp.terminate(nil)
            } label: {
                Label("Quit Dicta", systemImage: "power")
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func summary(of pane: SettingsPane) -> String {
        switch pane {
        case .dictation:
            return state.hotkeySpecs.map(\.displayName).joined(separator: ", ")
        case .audio:
            return microphones.first { $0.uid == state.selectedMicrophoneUID }?.name ?? "No microphone"
        case .transcription:
            return state.transcriptionProvider.displayName
        case .permissions:
            let missing = [permissions.microphone, permissions.accessibility, permissions.inputMonitoring]
                .filter { $0 != .granted }.count
            return missing == 0 ? "All granted" : "\(missing) missing"
        }
    }

    private func needsAttention(_ pane: SettingsPane) -> Bool {
        switch pane {
        case .dictation:
            return false
        case .audio:
            return microphones.isEmpty
        case .transcription:
            switch state.modelState {
            case .notDownloaded, .failed: return true
            case .downloading, .ready: return false
            }
        case .permissions:
            return !permissions.allGranted
        }
    }

    private var dictationSection: some View {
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
                    Text("Set the macOS Globe key to \u{201C}Do Nothing\u{201D} to avoid conflicts.")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Dictation")
        } footer: {
            Text("Hold to dictate, or double-press for hands-free. Press Esc to cancel.")
                .foregroundStyle(.secondary)
        }
    }

    private var audioSection: some View {
        Section("Audio") {
            Picker("Microphone", selection: $state.selectedMicrophoneUID) {
                if microphones.isEmpty {
                    Text("No microphones available").tag("")
                } else {
                    ForEach(microphones) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
            }
            .disabled(microphones.isEmpty)
            micTestRow
            LabeledContent("Start sound") {
                HStack(spacing: 8) {
                    Picker("Start sound", selection: cueSelection) {
                        Text("None").tag(RecordingCue?.none)
                        Divider()
                        ForEach(RecordingCue.allCases) { cue in
                            Text(cue.displayName).tag(RecordingCue?.some(cue))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button {
                        SoundPlayer.play(state.recordingCue)
                    } label: {
                        Image(systemName: "play.fill")
                    }
                    .disabled(!state.playStartSound)
                    .accessibilityLabel("Play sound")
                }
            }
        }
    }

    private var permissionsSection: some View {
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

    /// Writes through AppState and auditions the cue, so picking from the
    /// menu doubles as a preview. `nil` turns the sound off.
    private var cueSelection: Binding<RecordingCue?> {
        Binding(
            get: { state.playStartSound ? state.recordingCue : nil },
            set: { cue in
                state.playStartSound = cue != nil
                guard let cue else { return }
                state.recordingCueID = cue.rawValue
                SoundPlayer.play(cue)
            }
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
            providerDetails
        } header: {
            VStack(alignment: .leading, spacing: 12) {
                Text("Transcription")
                ProviderPicker(selection: $state.transcriptionProvider)
            }
            .padding(.bottom, 6)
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
            LanguageRow(
                selection: $state.cohereLanguageCode,
                favorites: $state.favoriteLanguageCodes,
                languages: CohereTranscriber.languages,
                allowsAutomatic: true
            )
        case .xai:
            xaiRows
        case .openRouter:
            openRouterRows
        }
    }

    private func apiKeyRow(for provider: TranscriptionProvider) -> some View {
        let status = state.apiKeyStatus[provider] ?? AppState.APIKeyStatus()
        return LabeledContent("API key") {
            HStack(spacing: 8) {
                if let error = status.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                } else if status.isSaved {
                    Label("Saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                if status.isSaved {
                    Button("Change…") { showingAPIKeySheet = true }
                    Button("Remove") { state.removeAPIKey(for: provider) }
                } else {
                    Button("Set Key…") { showingAPIKeySheet = true }
                }
            }
        }
    }

    @ViewBuilder private var openRouterRows: some View {
        apiKeyRow(for: .openRouter)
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
        apiKeyRow(for: .xai)
        LanguageRow(
            selection: $state.xaiLanguageCode,
            favorites: $state.favoriteLanguageCodes,
            languages: XAILanguages.supported.map { (code: $0.code, name: $0.name) }
        )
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

/// All providers at a glance, with where each one processes the audio.
private struct ProviderPicker: View {
    @Binding var selection: TranscriptionProvider

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
            ForEach(TranscriptionProvider.allCases) { provider in
                card(for: provider)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Provider")
    }

    private func card(for provider: TranscriptionProvider) -> some View {
        let isSelected = provider == selection
        return Button {
            selection = provider
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(provider.displayName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Label(
                    provider.isLocal ? "On this Mac" : "Cloud, needs a key",
                    systemImage: provider.isLocal ? "laptopcomputer" : "cloud"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isSelected ? AnyShapeStyle(Color.dictaLavender) : AnyShapeStyle(.separator),
                        lineWidth: isSelected ? 2 : 1
                    )
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The user's own languages as one-click buttons; the menu adds or removes them.
private struct LanguageRow: View {
    @Binding var selection: String
    @Binding var favorites: [String]
    let languages: [(code: String, name: String)]
    var allowsAutomatic = false

    /// The selected language is always shown, even if it isn't a favorite.
    private var shown: [(code: String, name: String)] {
        let automatic = allowsAutomatic ? [(code: "", name: "Automatic")] : []
        return automatic + languages.filter { favorites.contains($0.code) || $0.code == selection }
    }

    var body: some View {
        LabeledContent("Language") {
            HStack(spacing: 6) {
                if shown.count <= 4 {
                    ForEach(shown, id: \.code) { language in
                        button(for: language)
                    }
                } else {
                    // Too many to fit next to each other.
                    Picker("Language", selection: $selection) {
                        ForEach(shown, id: \.code) { language in
                            Text(language.name).tag(language.code)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                Menu {
                    ForEach(languages, id: \.code) { language in
                        Toggle(language.name, isOn: isFavorite(language.code))
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Add or remove languages")
                .accessibilityLabel("Add or remove languages")
            }
        }
    }

    @ViewBuilder private func button(for language: (code: String, name: String)) -> some View {
        let button = Button(language.name) { selection = language.code }
            .buttonBorderShape(.capsule)
            .fixedSize()
        if language.code == selection {
            button.buttonStyle(.borderedProminent)
                .accessibilityAddTraits(.isSelected)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    /// Adding a language also switches to it. Removing the selected one falls
    /// back to the first that is left.
    private func isFavorite(_ code: String) -> Binding<Bool> {
        Binding(
            get: { shown.contains { $0.code == code } },
            set: { isOn in
                if isOn {
                    if !favorites.contains(code) { favorites.append(code) }
                    selection = code
                } else if let next = shown.first(where: { $0.code != code }) {
                    favorites.removeAll { $0 == code }
                    if selection == code { selection = next.code }
                }
            }
        )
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
