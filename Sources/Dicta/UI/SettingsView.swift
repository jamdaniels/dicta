import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case dictation = "Dictation"
    case transcription = "Transcription"
    case history = "History"
    case permissions = "Permissions"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .dictation: return "mic"
        case .transcription: return "waveform"
        case .history: return "clock"
        case .permissions: return "checkmark.shield"
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        SettingsContent(state: state, permissions: state.permissions, history: state.historyStore, updater: state.updater)
    }
}

private struct SettingsContent: View {
    @ObservedObject var state: AppState
    @ObservedObject var permissions: PermissionsService
    @ObservedObject var history: HistoryStore
    @ObservedObject var updater: Updater
    @State private var confirmsHistoryDeletion = false
    @State private var historyError: String?
    @State private var showingAPIKeySheet = false
    @State private var showingCustomWords = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .sidebarPane(width: 200)
            GeometryReader { geometry in
                Form {
                    switch state.selectedSettingsPane {
                    case .general: generalSection
                    case .dictation:
                        dictationSection
                        audioSection
                    case .transcription: transcriptionSection
                    case .history: historySection
                    case .permissions: permissionsSection
                    }
                }
                .formStyle(.grouped)
                // Keeps labels close to their controls in a wide window. A
                // margin, not a frame, so the title bar effect spans the pane.
                .contentMargins(.trailing, max(0, geometry.size.width - 560), for: .scrollContent)
            }
        }
        .onAppear { state.refreshMicrophoneSelection() }
        .sheet(isPresented: $showingAPIKeySheet) {
            APIKeySheet(state: state, provider: state.transcriptionProvider)
        }
        .sheet(isPresented: $showingCustomWords) {
            CustomWordsSheet(state: state)
        }
    }

    private var sidebar: some View {
        List(selection: $state.selectedSettingsPane) {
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
                            .foregroundStyle(.orange)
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
                Label("Quit", systemImage: "power")
            }
            .buttonStyle(.hover)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private func summary(of pane: SettingsPane) -> String {
        switch pane {
        case .general:
            return updater.availableVersion.map { "\($0) available" } ?? "Version \(Updater.currentVersion)"
        case .dictation:
            if state.shortcutFailed { return "Shortcut failed" }
            if state.microphones.isEmpty { return "No microphone" }
            return state.hotkeySpecs.map(\.displayName).joined(separator: ", ")
        case .transcription:
            return state.transcriptionProvider.displayName
        case .history:
            return state.savesHistory ? "Last \(HistoryStore.retentionDays) days" : "Off"
        case .permissions:
            return permissions.allGranted ? "All granted" : "\(permissions.missingCount) missing"
        }
    }

    private func needsAttention(_ pane: SettingsPane) -> Bool {
        switch pane {
        case .general, .history:
            return false
        case .dictation:
            return state.shortcutFailed || state.microphones.isEmpty
        case .transcription:
            switch state.modelState {
            case .notDownloaded, .missingAPIKey, .failed: return true
            case .downloading, .preparing, .ready: return false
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
            if state.shortcutFailed {
                ErrorLabel("The shortcut isn't working. Quit and reopen Dicta.")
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
            MicrophonePicker(state: state)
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
                    .help("Play sound")
                    .accessibilityLabel("Play sound")
                }
            }
        }
    }

    private var historySection: some View {
        Section {
            Toggle("Save dictations", isOn: $state.savesHistory)
                .tint(Color.dictaLavender)
            LabeledContent {
                // Always enabled: files can remain on disk while the list is empty.
                Button("Delete All…", role: .destructive) { confirmsHistoryDeletion = true }
            } label: {
                Text("Saved dictations")
                if let historyError { ErrorLabel(historyError) }
            }
            .confirmationDialog("Delete all saved dictations?", isPresented: $confirmsHistoryDeletion) {
                Button("Delete All", role: .destructive) {
                    do {
                        historyError = nil
                        try state.deleteHistory()
                    } catch {
                        historyError = "Couldn't delete everything"
                        AppLog.history.error("deleting history failed: \(String(describing: error), privacy: .public)")
                    }
                }
            } message: {
                Text("This deletes all transcripts and recordings, and resets the Overview. You can't undo this.")
            }
        } header: {
            Text("History")
        } footer: {
            Text(state.savesHistory
                ? "Transcripts and recordings stay on this Mac, unencrypted, and are deleted after \(HistoryStore.retentionDays) days."
                : "New dictations aren't saved. Those already saved are deleted after \(HistoryStore.retentionDays) days.")
                .foregroundStyle(.secondary)
        }
    }

    private var permissionsSection: some View {
        Section {
            ForEach(permissions.needed) { permission in
                permissionRow(permission)
                if permission == .accessibility, Permission.accessibilityIsOverride,
                   permissions.states[permission] != .granted {
                    overrideSteps
                }
            }
        } header: {
            Text("Permissions")
        } footer: {
            Text("Dicta needs \(Permission.accessibilityIsOverride ? "these" : "all three") to record, observe the hotkey, and insert text.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var generalSection: some View {
        Section("General") {
            StartAtLoginToggle()
        }
        if updater.isAvailable {
            Section {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updater.checksAutomatically },
                    set: { updater.setChecksAutomatically($0) }
                ))
                .tint(Color.dictaLavender)
                LabeledContent("Version \(Updater.currentVersion)") {
                    UpdateButton(updater: updater)
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Asks GitHub for a new version once a day.")
                    .foregroundStyle(.secondary)
            }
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
                state.recordingCue = cue
                SoundPlayer.play(cue)
            }
        )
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
            Text(state.transcriptionProvider.privacyNote)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var providerDetails: some View {
        switch state.transcriptionProvider {
        case .localParakeet:
            modelRow
            customWordsRow()
        case .localCohere:
            modelRow
            LanguageRow(
                selection: $state.cohereLanguageCode,
                favorites: $state.favoriteLanguageCodes,
                languages: CohereTranscriber.languages
            )
            fillerWordsToggle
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
                    ErrorLabel(error)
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
        Picker(selection: $state.openRouterModel) {
            ForEach(OpenRouterModel.allCases) { model in
                Text(model.displayName).tag(model)
            }
        } label: {
            Text("Model")
            if !state.openRouterModel.supportsZeroDataRetention {
                Text("No zero data retention: the provider may keep recordings.")
            }
        }
        LanguageRow(
            selection: $state.openRouterLanguageCode,
            favorites: $state.favoriteLanguageCodes,
            languages: state.openRouterModel.languages
        )
        if state.openRouterModel == .grokSTT {
            numberFormatToggle(languageCode: state.openRouterLanguageCode)
        }
        fillerWordsToggle
        customWordsRow(note: state.openRouterModel.customWordsNote)
    }

    @ViewBuilder private var xaiRows: some View {
        apiKeyRow(for: .xai)
        LanguageRow(
            selection: $state.xaiLanguageCode,
            favorites: $state.favoriteLanguageCodes,
            languages: CloudLanguages.grok
        )
        numberFormatToggle(languageCode: state.xaiLanguageCode)
        Picker(selection: $state.xaiCleanupLevel) {
            ForEach(TranscriptionCleanupLevel.allCases) { level in
                Text(level.displayName).tag(level)
            }
        } label: {
            Text("Cleanup")
            Text(state.xaiCleanupLevel.description)
        }
        // Cleanup removes them anyway.
        if state.xaiCleanupLevel == .none { fillerWordsToggle }
        customWordsRow()
    }

    @ViewBuilder private func numberFormatToggle(languageCode: String) -> some View {
        if CloudLanguages.grokFormatsNumbers(in: languageCode) {
            Toggle("Format numbers and currencies", isOn: $state.grokFormatsNumbers)
                .tint(Color.dictaLavender)
        }
    }

    private var fillerWordsToggle: some View {
        Toggle("Remove filler words", isOn: $state.removesFillerWords)
            .tint(Color.dictaLavender)
    }

    private func customWordsRow(note: String? = nil) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if !state.customWords.isEmpty {
                    Text(state.customWords.count, format: .number)
                        .foregroundStyle(.secondary)
                }
                Button("Edit…") { showingCustomWords = true }
            }
        } label: {
            Text("Custom words")
            Text(note ?? "Names and terms to recognize better.")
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
            case .opening:
                Text("Opening…")
                    .foregroundStyle(.secondary)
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
                    Button("Test Again") { state.runMicTest() }
                }
            case let .failed(message):
                HStack(spacing: 10) {
                    ErrorLabel(message)
                    Button("Test Again") { state.runMicTest() }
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

    private var modelRow: some View {
        LabeledContent("Status") {
            switch state.modelState {
            // Only cloud providers need a key, and they have no model row.
            case .notDownloaded, .missingAPIKey:
                Button {
                    state.downloadModel()
                } label: {
                    Label("Download Model", systemImage: "arrow.down.circle.fill")
                }
            case let .downloading(progress):
                HStack(spacing: 10) {
                    // Always show a spinning indicator so the row keeps moving
                    // even while the download fraction sits flat between large
                    // model files — otherwise the UI looks stuck.
                    ProgressView()
                        .controlSize(.small)
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .frame(width: 120)
                        .animation(.easeInOut, value: progress)
                    // As wide as "100%" from the start, so the bar stays put.
                    Text(1.0, format: .percent.precision(.fractionLength(0)))
                        .hidden()
                        .overlay(alignment: .trailing) {
                            Text(progress, format: .percent.precision(.fractionLength(0)))
                                .fixedSize()
                        }
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            case .preparing:
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Preparing…")
                        .foregroundStyle(.secondary)
                }
            case .ready:
                Label("Ready", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case let .failed(message):
                HStack(spacing: 10) {
                    ErrorLabel(message)
                        .lineLimit(2)
                    Button("Retry") { state.downloadModel() }
                }
            }
        }
    }

    private var overrideSteps: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Dicta needs this for your shortcut and to insert text. macOS shows the same strong warning for every app that asks.")
            Text("1. Click **Request**, then **+** in System Settings, and choose **\(AppIdentity.name)**.")
            Text("2. Click **Override System Protections**, not Choose Apps.")
            Text("3. Click **OK** next to each item, then **Allow**.")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func permissionRow(_ permission: Permission) -> some View {
        LabeledContent(permission.title) {
            HStack(spacing: 8) {
                if permissions.states[permission] == .granted {
                    Label("Granted", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                } else {
                    Button("Request") { permissions.request(permission) }
                    Button("Open Settings…") { permissions.openSettings(for: permission) }
                }
            }
        }
    }
}

/// All providers at a glance, with where each one processes the audio.
private struct ProviderPicker: View {
    @Binding var selection: TranscriptionProvider
    @State private var hovered: TranscriptionProvider?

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
                    .strokeBorder(outline(isSelected: isSelected, isHovered: provider == hovered), lineWidth: isSelected ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hovered = provider
            } else if hovered == provider {
                hovered = nil
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func outline(isSelected: Bool, isHovered: Bool) -> AnyShapeStyle {
        if isSelected { return AnyShapeStyle(Color.dictaLavender) }
        return isHovered ? AnyShapeStyle(.primary.opacity(0.18)) : AnyShapeStyle(.separator)
    }
}

/// The user's own languages as one-click buttons; the menu adds or removes them.
private struct LanguageRow: View {
    @Binding var selection: String
    @Binding var favorites: [String]
    let languages: [SpeechLanguage]

    /// The selected language is always shown, even if it isn't a favorite.
    private var shown: [SpeechLanguage] {
        [(code: "", name: "Automatic")] + languages.filter { favorites.contains($0.code) || $0.code == selection }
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

    @ViewBuilder private func button(for language: SpeechLanguage) -> some View {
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
                    favorites.append(code)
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
            .buttonStyle(.hover)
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
                    onCapture: { state.addHotkey($0); addingNew = false },
                    onRemove: { addingNew = false }
                )
            }
        }
    }
}

/// Edits the custom words, one per line.
private struct CustomWordsSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var text: String

    init(state: AppState) {
        self.state = state
        _text = State(initialValue: state.customWords.joined(separator: "\n"))
    }

    var body: some View {
        let words = CustomWords.parse(text)
        let problem = CustomWords.problem(with: words)
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Custom Words")
                    .font(.headline)
                Text("One name or term per line, spelled as you want it written. Cloud providers receive the list with each recording.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            TextEditor(text: $text)
                .font(.body)
                .frame(height: 180)
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.separator) }
                .accessibilityLabel("Custom words")

            if let problem {
                ErrorLabel(problem)
                    .font(.caption)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    state.customWords = words
                    dismiss()
                }
                // Return starts a new line in the editor.
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(problem != nil)
            }
        }
        .padding(20)
        .frame(width: 380)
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

            SecureField(provider.apiKeyPlaceholder ?? "", text: $apiKey)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)

            if let errorMessage {
                ErrorLabel(errorMessage)
                    .font(.caption)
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
