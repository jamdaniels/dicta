import AppKit
import AudioToolbox
import Combine
import Foundation
import SwiftUI

@MainActor
final class AppState: ObservableObject {
    enum RecordingState: Equatable {
        case idle
        case recording(startedAt: Date)
        case transcribing
        case failed(String)
    }

    enum MicTestState: Equatable {
        case idle
        case opening
        case running(level: Float)
        case passed
        case failed(String)
    }

    struct APIKeyStatus: Equatable {
        var isSaved = false
        var error: String?

        /// An unreadable key is not a missing one.
        var modelState: ModelState {
            if isSaved { return .ready }
            return error.map(ModelState.failed) ?? .missingAPIKey
        }
    }

    /// The pill always mirrors this state.
    @Published private(set) var recordingState: RecordingState = .idle {
        didSet {
            switch recordingState {
            case .idle:
                pillWindow.hide()
            case .recording:
                pillWindow.showRecording(bandsProvider: { [weak self] in self?.recorder.bandLevels ?? [] })
            case .transcribing:
                pillWindow.showTranscribing()
            case let .failed(message):
                pillWindow.showMessage(message)
            }
        }
    }
    @Published var selectedSection: MainSection = .overview
    @Published var selectedSettingsPane: SettingsPane = .general
    @Published var selectedTranscriptID: Int64?
    @Published var modelState: ModelState = .notDownloaded
    @Published var micTestState: MicTestState = .idle
    @Published private(set) var apiKeyStatus: [TranscriptionProvider: APIKeyStatus] = [:]

    /// macOS refused to let Dicta listen for the shortcut despite the permissions.
    @Published private(set) var shortcutFailed = false

    /// True while the Settings hotkey recorder is capturing a new shortcut;
    /// suspends the global hotkey so pressing keys doesn't start a dictation.
    @Published var isCapturingHotkey = false {
        didSet { eventTap.isSuspended = isCapturingHotkey }
    }
    @AppStorage("hotkeySpecsData") private var hotkeySpecsData: Data = try! JSONEncoder().encode([HotkeySpec.defaultHotkey])
    // Stored by UID, not AudioDeviceID: device IDs are transient and change
    // across reboots/replugs, which silently rebinds to the wrong device.
    @AppStorage("selectedMicrophoneUID") var selectedMicrophoneUID: String = ""
    /// The connected microphones, kept current as they come and go.
    @Published private var microphoneSelection = MicrophoneSelectionPolicy(devices: [], defaultDevice: nil)
    @AppStorage("playStartSound") var playStartSound: Bool = true
    @AppStorage("recordingCue") var recordingCue: RecordingCue = .defaultCue
    /// Keeps the transcript and recording of each dictation.
    @AppStorage("savesHistory") var savesHistory: Bool = true
    @AppStorage("transcriptionProvider") var transcriptionProvider: TranscriptionProvider = .defaultLocal {
        didSet { refreshSelectedProviderState() }
    }
    /// ISO-639-1 code; empty means automatic detection.
    @AppStorage("cohereLanguageCode") var cohereLanguageCode: String = "en"
    /// ISO-639-1 code; empty means automatic detection.
    @AppStorage("xaiLanguageCode") var xaiLanguageCode: String = "en"
    /// Languages offered as one-click buttons, comma-separated ISO-639-1 codes.
    @AppStorage("favoriteLanguageCodes") private var favoriteLanguageCodesRaw: String = "en"
    @AppStorage("xaiFormatText") var grokFormatsNumbers: Bool = true
    @AppStorage("xaiCleanupLevel") var xaiCleanupLevel: TranscriptionCleanupLevel = .none
    @AppStorage("openRouterModel") var openRouterModel: OpenRouterModel = .maiTranscribe
    @AppStorage("openRouterLanguageCode") private var openRouterLanguageCodeRaw: String = "en"
    /// For all models that can do it.
    @AppStorage("removesFillerWords") var removesFillerWords: Bool = true
    /// One term per line.
    @AppStorage("customWords") private var customWordsRaw: String = ""

    /// ISO-639-1 code; empty means automatic detection, also for a language
    /// that the selected model doesn't support.
    var openRouterLanguageCode: String {
        get {
            openRouterModel.languages.contains { $0.code == openRouterLanguageCodeRaw } ? openRouterLanguageCodeRaw : ""
        }
        set { openRouterLanguageCodeRaw = newValue }
    }

    var customWords: [String] {
        get { CustomWords.parse(customWordsRaw) }
        set { customWordsRaw = newValue.joined(separator: "\n") }
    }

    var favoriteLanguageCodes: [String] {
        get { favoriteLanguageCodesRaw.split(separator: ",").map(String.init) }
        set { favoriteLanguageCodesRaw = newValue.joined(separator: ",") }
    }

    /// Set by DictaApp so non-view code can open the main window.
    var openMainWindowAction: (() -> Void)?

    let permissions = PermissionsService()
    private(set) var recorder = AudioRecorder()
    let pasteService = PasteService()
    let historyStore: HistoryStore
    let recordingPlayer = RecordingPlayer()
    let updater = Updater()
    private let cohereTranscriber: CohereTranscriber
    private let parakeetTranscriber: FluidAudioTranscriber
    private let localModels: LocalModels
    let eventTap = EventTapMonitor()
    let pillWindow = RecordingPillWindow()

    private var hotkeyEngine = HotkeyEngine()
    private var modelDownloadTasks: [TranscriptionProvider: Task<Void, Error>] = [:]
    /// Set once the user knows the selected local model was replaced.
    private var announcedLocalFallback: TranscriptionProvider?
    private var fallbackPolicy = TranscriptionFallbackPolicy()
    private var transcriptionTask: Task<Void, Never>?
    private var failureDismissTask: Task<Void, Never>?
    private var micTestTask: Task<Void, Never>?
    private var micTestTimeout: Task<Void, Never>?
    private var tapTimer: Timer?
    /// Identifies the current dictation. Recorder callbacks arrive later, so
    /// they compare against this to ignore a dictation that already ended.
    private var recordingSession = 0
    private var permissionsObserver: AnyCancellable?
    /// The displays when the main window was last opened.
    private var screenFrames = NSScreen.screens.map(\.frame)

    init() {
        ModelFiles.pinVersions()
        let cohereTranscriber = CohereTranscriber()
        self.cohereTranscriber = cohereTranscriber
        let parakeetTranscriber = FluidAudioTranscriber()
        self.parakeetTranscriber = parakeetTranscriber
        localModels = LocalModels([.localParakeet: parakeetTranscriber, .localCohere: cohereTranscriber])
        #if DEBUG
        let mockHistory = MockHistory.isEnabled ? try? MockHistory.makeStore() : nil
        historyStore = mockHistory ?? HistoryStore.openWithRecovery()
        #else
        historyStore = HistoryStore.openWithRecovery()
        #endif
        MicrophoneDevice.onDevicesChanged { [weak self] in
            self?.refreshMicrophoneSelection()
        }
        refreshMicrophoneSelection()
        configureHotkey()
        configureRecorder()
        pruneHistory()
        schedulePruning()
    }

    /// All bound hotkeys. Always non-empty: clearing the last one falls back to
    /// the default so dictation can never become unreachable.
    var hotkeySpecs: [HotkeySpec] {
        get {
            HotkeySpec.normalized(
                (try? JSONDecoder().decode([HotkeySpec].self, from: hotkeySpecsData)) ?? []
            )
        }
        set {
            let specs = HotkeySpec.normalized(newValue)
            guard let encoded = try? JSONEncoder().encode(specs) else { return }
            hotkeySpecsData = encoded
            eventTap.update(specs: specs)
            objectWillChange.send()
        }
    }

    /// Replaces the hotkey at `index`, ignoring duplicates of an existing one.
    func setHotkey(_ spec: HotkeySpec, at index: Int) {
        var specs = hotkeySpecs
        guard specs.indices.contains(index), !specs.contains(spec) else { return }
        specs[index] = spec
        hotkeySpecs = specs
    }

    /// Adds an additional hotkey, ignoring one already bound.
    func addHotkey(_ spec: HotkeySpec) {
        guard !hotkeySpecs.contains(spec) else { return }
        hotkeySpecs.append(spec)
    }

    func removeHotkey(at index: Int) {
        var specs = hotkeySpecs
        guard specs.indices.contains(index) else { return }
        specs.remove(at: index)
        hotkeySpecs = specs
    }

    var isRecording: Bool {
        if case .recording = recordingState { return true }
        return false
    }

    func startServices() {
        updater.start()
        pillWindow.prepare()
        _ = eventTap.start()
        // The tap can't be created until both permissions are granted, so try
        // again when a refresh finds them. start() does nothing if it's running.
        permissionsObserver = permissions.$states.sink { [weak self] states in
            guard states[.accessibility] == .granted, states[.inputMonitoring] == .granted else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.shortcutFailed = !self.eventTap.start()
            }
        }
        refreshSelectedProviderState()
        // Without them the hotkey does nothing, and only the menu bar icon shows.
        if !permissions.allGranted {
            openSettings(.permissions)
            openMainWindow()
        }
    }

    /// Local model work can outlive a switch to another provider, whose own
    /// state it must not overwrite.
    private func setLocalModelState(_ newState: ModelState, for provider: TranscriptionProvider) {
        guard transcriptionProvider == provider else { return }
        modelState = newState
    }

    /// Warm-loads a downloaded model so the first dictation is instant.
    private func prepareLocalModel(_ provider: TranscriptionProvider) async {
        let isDownloaded = await localModels.isDownloaded(provider)
        let isDownloading = modelDownloadTasks[provider] != nil
        setLocalModelState(isDownloaded || isDownloading ? .preparing : .notDownloaded, for: provider)
        guard isDownloaded, !isDownloading else { return }
        do {
            try await localModels.prepare(provider) { [weak self] in self?.transcriptionProvider == provider }
            setLocalModelState(.ready, for: provider)
        } catch {
            setLocalModelState(.failed(Self.friendlyMessage(for: error)), for: provider)
        }
    }

    /// Downloads and loads the selected model, reporting progress via
    /// `modelState`. Only for the buttons in Settings: nothing downloads a
    /// model by itself.
    func downloadModel() {
        let provider = transcriptionProvider
        guard modelDownloadTasks[provider] == nil else { return }
        setLocalModelState(.preparing, for: provider)
        let task = Task {
            defer { modelDownloadTasks[provider] = nil }
            do {
                try await downloadAndLoad(provider)
                setLocalModelState(.ready, for: provider)
            } catch {
                AppLog.model.error("model download failed: \(String(describing: error), privacy: .public)")
                let error = error as? LocalModels.ModelError ?? .downloadFailed
                setLocalModelState(.failed(Self.friendlyMessage(for: error)), for: provider)
                throw error
            }
        }
        modelDownloadTasks[provider] = task
    }

    private func downloadAndLoad(_ provider: TranscriptionProvider) async throws {
        try await localModels.downloadAndLoad(provider) { [weak self] in
            self?.transcriptionProvider == provider
        } progress: { [weak self] fraction in
            Task { @MainActor in
                guard let self else { return }
                switch self.modelState {
                case let .downloading(shown) where fraction < 1 && abs(fraction - shown) < 0.002:
                    // Too small to see, and every change updates all windows.
                    break
                case .preparing, .downloading:
                    self.setLocalModelState(fraction < 1 ? .downloading(progress: fraction) : .preparing, for: provider)
                case .notDownloaded, .missingAPIKey, .ready, .failed:
                    break
                }
            }
        }
    }

    func saveAPIKey(_ apiKey: String, for provider: TranscriptionProvider) {
        do {
            try provider.apiKeyStore?.save(apiKey)
            apiKeyStatus[provider] = APIKeyStatus(isSaved: true)
            fallbackPolicy.reset(provider)
            refreshSelectedProviderState()
        } catch {
            apiKeyStatus[provider, default: APIKeyStatus()].error = "Could not save API key"
            AppLog.transcription.error("\(provider.displayName, privacy: .public) API key save failed: \(String(describing: error), privacy: .public)")
        }
    }

    func removeAPIKey(for provider: TranscriptionProvider) {
        do {
            try provider.apiKeyStore?.delete()
            apiKeyStatus[provider] = APIKeyStatus()
            refreshSelectedProviderState()
        } catch {
            apiKeyStatus[provider, default: APIKeyStatus()].error = "Could not remove API key"
            AppLog.transcription.error("\(provider.displayName, privacy: .public) API key remove failed: \(String(describing: error), privacy: .public)")
        }
    }

    func openMainWindow(at section: MainSection) {
        selectedSection = section
        openMainWindow()
    }

    func openMainWindow() {
        // Before activating, or the menu bar keeps showing the previous app's menus.
        NSApp.setActivationPolicy(.regular)
        centerMainWindowIfScreensChanged()
        openMainWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// macOS adapts the saved window position to a different display only at
    /// launch. A closed window keeps its old position while Dicta runs, which
    /// can end up in a corner after unplugging a monitor.
    private func centerMainWindowIfScreensChanged() {
        let current = NSScreen.screens.map(\.frame)
        guard current != screenFrames else { return }
        screenFrames = current
        NSApp.windows.first { $0.identifier?.rawValue == "main" }?.center()
    }

    func openSettings(_ pane: SettingsPane) {
        selectedSettingsPane = pane
        selectedSection = .settings
    }

    /// Opens History at the latest dictation of `day`.
    func openHistory(on day: Date) {
        do {
            guard let transcript = try historyStore.loadLatest(on: day) else { return }
            selectedTranscriptID = transcript.id
            selectedSection = .history
        } catch {
            AppLog.history.error("opening history for day failed: \(String(describing: error), privacy: .public)")
        }
    }

    var microphones: [MicrophoneDevice] { microphoneSelection.devices }

    /// The microphone the next dictation uses: the selected one, or the default
    /// while that is disconnected.
    var activeMicrophoneUID: String {
        get { microphoneSelection.device(for: selectedMicrophoneUID)?.uid ?? "" }
        set { changeMicrophone { selectedMicrophoneUID = newValue } }
    }

    func refreshMicrophoneSelection() {
        changeMicrophone { microphoneSelection = .current() }
    }

    /// A test result only counts for the microphone it was made with.
    private func changeMicrophone(_ change: () -> Void) {
        let previousUID = activeMicrophoneUID
        change()
        guard activeMicrophoneUID != previousUID else { return }
        cancelMicTest()
        micTestState = .idle
    }

    func deleteHistory() throws {
        recordingPlayer.stop()
        selectedTranscriptID = nil
        try historyStore.deleteAll()
        AppLog.history.info("history deleted")
    }

    func cancelRecording() {
        recordingSession += 1
        recorder.cancel()
        recordingState = .idle
        AppLog.recording.info("recording canceled")
    }

    private func cancelTranscription() {
        // Also drops samples the recorder is still about to hand over.
        recordingSession += 1
        transcriptionTask?.cancel()
        recordingState = .idle
        AppLog.transcription.info("transcription canceled")
    }

    private func configureHotkey() {
        eventTap.update(specs: hotkeySpecs)
        eventTap.onHotkeyDown = { [weak self] in Task { @MainActor in self?.handleKeyDown() } }
        eventTap.onHotkeyUp = { [weak self] in Task { @MainActor in self?.handleKeyUp() } }
        eventTap.onOtherKeyDown = { [weak self] in Task { @MainActor in self?.handleOtherKeyDown() } }
        // The tap callback runs on the main run loop (EventTapMonitor adds its
        // source to CFRunLoopGetMain()), so hopping via assumeIsolated is safe and
        // lets the tap know synchronously whether Esc was consumed.
        eventTap.onEscape = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleEscape()
            }
        }
        // Synchronous for the same reason: the clipboard must be back before the
        // paste reaches the frontmost app.
        eventTap.onUserPaste = { [weak self] in
            MainActor.assumeIsolated { self?.pasteService.restorePendingContents() }
        }
    }

    private func configureRecorder() {
        // A replaced recorder can still report late; ignore it.
        recorder.onAutoStop = { [weak self, weak recorder] in
            guard let self, self.recorder === recorder else { return }
            self.recordingDidEndEarly(notice: "Maximum length reached", systemImage: "timer")
        }
        recorder.onInterrupted = { [weak self, weak recorder] in
            guard let self, self.recorder === recorder else { return }
            self.recordingDidEndEarly(notice: "Microphone stopped", systemImage: "mic.slash")
        }
    }

    private func recordingDidEndEarly(notice: String, systemImage: String) {
        guard isRecording else { return }
        // The engine still thinks the hotkey session is active; reset
        // it so the next press starts a new dictation.
        hotkeyEngine.reset()
        pillWindow.showNotice(notice, systemImage: systemImage)
        stopAndTranscribe()
        // The user may be talking without watching the screen.
        NSSound.beep()
    }

    private func pruneHistory() {
        do {
            try historyStore.prune()
        } catch {
            AppLog.history.error("history prune/load failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func schedulePruning() {
        Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pruneHistory() }
        }
    }

    private func handleKeyDown() {
        tapTimer?.invalidate()
        apply(hotkeyEngine.keyDown(now: Date()))
    }

    private func handleKeyUp() {
        apply(hotkeyEngine.keyUp(now: Date()))
        if hotkeyEngine.isAwaitingSecondPress { scheduleTapTimer() }
    }

    private func handleOtherKeyDown() {
        apply(hotkeyEngine.otherKeyDown(now: Date()))
    }

    /// Returns true when Esc canceled an active dictation (the keystroke must
    /// then be swallowed rather than delivered to the frontmost app).
    private func handleEscape() -> Bool {
        if case .transcribing = recordingState {
            cancelTranscription()
            return true
        }
        let outputs = hotkeyEngine.escPressed()
        apply(outputs)
        return outputs.contains(.cancelRecording)
    }

    private func scheduleTapTimer() {
        tapTimer?.invalidate()
        let timer = Timer(timeInterval: hotkeyEngine.doublePressWindow, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.apply(self.hotkeyEngine.timeout())
            }
        }
        // .common so an open menu can't hold up discarding a stray tap.
        RunLoop.main.add(timer, forMode: .common)
        tapTimer = timer
    }

    private func apply(_ outputs: [HotkeyEngine.Output]) {
        for output in outputs {
            switch output {
            case .startRecording:
                startRecording()
            case .stopAndTranscribe:
                stopAndTranscribe()
            case .cancelRecording:
                cancelRecording()
            }
        }
    }

    /// Records ~3 seconds from the selected microphone and reports whether
    /// any audio actually reached the app — the in-app way to verify the
    /// whole capture path without involving the model.
    func runMicTest() {
        guard !isRecording, micTestTask == nil else { return }
        if permissions.states[.microphone] != .granted { permissions.refresh() }
        guard permissions.states[.microphone] == .granted else {
            micTestState = .failed("Microphone permission required")
            return
        }
        micTestState = .opening
        let expectedUID = activeMicrophoneUID
        micTestTask = Task { [weak self] in
            // Canceled at any await: a dictation took over and reset the state.
            guard let self, !Task.isCancelled else { return }
            self.startMicTestTimeout()
            let startResult = await withCheckedContinuation { continuation in
                self.recorder.start(preferredUID: self.selectedMicrophoneUID) { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            self.micTestTimeout?.cancel()
            if let problem = Self.micTestProblem(startResult, expectedUID: expectedUID) {
                AppLog.recording.error("mic test start failed: \(String(describing: startResult), privacy: .public)")
                self.recorder.cancel()
                self.micTestState = .failed(problem)
                self.micTestTask = nil
                return
            }
            let started = Date()
            while Date().timeIntervalSince(started) < 3 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                self.micTestState = .running(level: self.recorder.rmsLevel)
            }
            self.startMicTestTimeout()
            let samples = await withCheckedContinuation { continuation in
                self.recorder.stop { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            self.micTestTimeout?.cancel()
            let peak = AudioRecorder.peakMagnitude(samples)
            AppLog.recording.notice("mic test samples=\(samples.count, privacy: .public) peak=\(peak, privacy: .public)")
            self.micTestState = peak >= AudioRecorder.silencePeak ? .passed : .failed("No audio detected from this input")
            self.micTestTask = nil
        }
    }

    /// The recorder falls back to the default microphone, which would make the
    /// test pass for the wrong one.
    nonisolated static func micTestProblem(_ result: Result<String, any Error>, expectedUID: String) -> String? {
        switch result {
        case .success(expectedUID):
            return nil
        case .success:
            return "Could not open this microphone"
        case .failure(AudioRecorder.RecorderError.noInputDevice):
            return "No microphone selected"
        case .failure:
            return "Could not start the microphone"
        }
    }

    /// Ends the test if the recorder hasn't started or stopped in time.
    private func startMicTestTimeout() {
        micTestTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.recorderTimeLimit)
            guard !Task.isCancelled, let self else { return }
            self.micTestTask?.cancel()
            self.micTestTask = nil
            self.replaceRecorder()
            self.micTestState = .failed("Microphone not responding")
        }
    }

    private func cancelMicTest() {
        guard micTestTask != nil else { return }
        micTestTimeout?.cancel()
        micTestTask?.cancel()
        micTestTask = nil
        recorder.cancel()
        micTestState = .idle
    }

    private func startRecording() {
        // The engine already counts this as an active session. If recording
        // didn't start, reset it so the next press or Esc isn't misread.
        defer { if !isRecording { hotkeyEngine.reset() } }
        // Never let a new recording overlap the completion handler of the
        // previous transcription: that handler hides the pill and returns the
        // shared state to idle when it finishes.
        guard !isRecording else { return }
        if case .transcribing = recordingState { return }
        cancelMicTest()
        // Keep the microphone from picking up a recording being played back.
        recordingPlayer.stop()
        // Checking takes ~12 ms, so only do it when something was missing last
        // time; the state also refreshes whenever the app becomes active.
        if !permissions.allGranted { permissions.refresh() }
        guard permissions.allGranted else {
            openSettings(.permissions)
            openMainWindow()
            return
        }
        // Before recording something that nothing can transcribe.
        // An API key that couldn't be read may be readable by now.
        if !transcriptionProvider.isLocal, modelState.needsUserAction { refreshSelectedProviderState() }
        if modelState.needsUserAction, !ModelFiles.isAnyModelDownloaded {
            openSettings(.transcription)
            openMainWindow()
            return
        }
        // Show the indicator right away; the microphone opens in the background
        // and the cue plays once it is actually capturing.
        recordingSession += 1
        let session = recordingSession
        let pressedAt = Date()
        recordingState = .recording(startedAt: pressedAt)
        let timeout = recorderTimeout(session: session)
        recorder.start(preferredUID: selectedMicrophoneUID) { [weak self] result in
            timeout.cancel()
            guard let self, session == self.recordingSession else { return }
            switch result {
            case .success:
                if self.playStartSound, self.isRecording { SoundPlayer.play(self.recordingCue) }
                let elapsedMs = Int(Date().timeIntervalSince(pressedAt) * 1000)
                AppLog.recording.info("recording started ms=\(elapsedMs, privacy: .public)")
            case let .failure(error):
                self.recordingDidFailToStart(error)
            }
        }
    }

    private func recordingDidFailToStart(_ error: any Error) {
        recordingSession += 1
        hotkeyEngine.reset()
        AppLog.recording.error("recording start failed: \(String(describing: error), privacy: .public)")
        if case AudioRecorder.RecorderError.noInputDevice = error {
            openSettings(.dictation)
            openMainWindow()
            fail(withMessage: "No mic selected")
        } else {
            fail(withMessage: "Could not start the microphone")
        }
    }

    private func stopAndTranscribe() {
        guard case let .recording(startedAt) = recordingState else { return }
        let duration = Date().timeIntervalSince(startedAt)
        let session = recordingSession
        recordingState = .transcribing
        let timeout = recorderTimeout(session: session)
        recorder.stop { [weak self] samples in
            timeout.cancel()
            guard let self, session == self.recordingSession else { return }
            self.transcribe(samples: samples, duration: duration)
        }
    }

    /// Long enough for a slow Bluetooth microphone that is still opening.
    private static let recorderTimeLimit: Duration = .seconds(5)

    /// Replaces the recorder unless canceled once it has started or stopped.
    private func recorderTimeout(session: Int) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: Self.recorderTimeLimit)
            guard !Task.isCancelled, let self, session == self.recordingSession else { return }
            self.replaceStuckRecorder()
        }
    }

    private func replaceStuckRecorder() {
        recordingSession += 1
        hotkeyEngine.reset()
        replaceRecorder()
        fail(withMessage: "Microphone not responding. Try again.")
    }

    /// CoreAudio calls can block forever, and everything queued on that
    /// recorder with them. Continue with a new one instead of staying stuck.
    private func replaceRecorder() {
        AppLog.recording.fault("recorder did not respond in time; replacing it")
        recorder = AudioRecorder()
        configureRecorder()
    }

    private static let noAudioMessage = "No audio detected — test your microphone in Settings"

    private func transcribe(samples: [Float], duration: TimeInterval) {
        AppLog.recording.info("recording stopped samples=\(samples.count, privacy: .public)")

        // Under ~0.1s of audio can't contain speech; don't bother the model.
        guard samples.count >= 1600 else {
            // Unless it was just a short press, the microphone delivered nothing.
            if duration >= 1 {
                fail(withMessage: Self.noAudioMessage)
            } else {
                recordingState = .idle
            }
            return
        }
        // Tell the user the microphone is dead instead of silently inserting
        // nothing.
        let peak = AudioRecorder.peakMagnitude(samples)
        AppLog.recording.notice("recording stats samples=\(samples.count, privacy: .public) peak=\(peak, privacy: .public)")
        guard peak >= AudioRecorder.silencePeak else {
            fail(withMessage: Self.noAudioMessage)
            return
        }

        let session = recordingSession
        transcriptionTask = Task {
            do {
                let started = ContinuousClock.now
                let source = transcriptionSourceName
                let result = try await transcribeWithSelectedProvider(samples: samples)
                guard session == recordingSession else { return }
                let elapsedMs = Int((ContinuousClock.now - started) / .milliseconds(1))
                AppLog.transcription.notice("transcription length=\(result.text.count, privacy: .public) selected=\(source, privacy: .public) ms=\(elapsedMs, privacy: .public)")
                var notices = [result.notice].compactMap { $0 }
                if !result.text.isEmpty, !pasteService.insert(result.text) {
                    notices.insert("Not inserted, copied to clipboard", at: 0)
                }
                // Hiding the pill waits until the notice has been readable.
                if !notices.isEmpty {
                    pillWindow.showNotice(notices.joined(separator: ". "), systemImage: "exclamationmark.triangle.fill")
                }
                recordingState = .idle
                AppLog.transcription.info("transcription succeeded")
                if savesHistory, !result.text.isEmpty {
                    let audioFileName = await saveRecording(samples)
                    do {
                        try historyStore.insert(
                            text: result.text,
                            rawText: result.rawText,
                            durationSec: duration,
                            audioFileName: audioFileName
                        )
                    } catch {
                        AppLog.history.error("saving transcript failed: \(String(describing: error), privacy: .public)")
                        if recordingState == .idle {
                            pillWindow.showNotice("Could not save to history", systemImage: "exclamationmark.triangle.fill")
                            pillWindow.hide()
                        }
                    }
                }
            } catch {
                guard session == recordingSession else { return }
                fail(withMessage: Self.friendlyMessage(for: error))
                AppLog.transcription.error("transcription failed: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// Encodes off the main thread. A failure only costs the playback button.
    private func saveRecording(_ samples: [Float]) async -> String? {
        let directory = historyStore.recordingsDirectory
        return await Task.detached(priority: .utility) {
            do {
                return try RecordingFile.write(samples: samples, to: directory)
            } catch {
                AppLog.history.error("saving recording failed: \(String(describing: error), privacy: .public)")
                return nil
            }
        }.value
    }

    /// The selected provider and model, for logs.
    private var transcriptionSourceName: String {
        transcriptionProvider == .openRouter ? openRouterModel.rawValue : transcriptionProvider.rawValue
    }

    private func transcribeWithSelectedProvider(samples: [Float]) async throws -> TranscriptionResult {
        switch transcriptionProvider {
        case .localParakeet, .localCohere:
            return try await transcribeLocally(transcriptionProvider, samples: samples)
        case .xai:
            return try await transcribeInCloud(.xai, samples: samples) {
                XAITranscriber(
                    apiKey: try APIKeyStore.xai.load() ?? "",
                    config: XAITranscriptionConfig(
                        languageCode: xaiLanguageCode.isEmpty ? nil : xaiLanguageCode,
                        formatText: grokFormatsNumbers,
                        removesFillerWords: removesFillerWords,
                        customWords: customWords,
                        cleanupLevel: xaiCleanupLevel
                    )
                )
            }
        case .openRouter:
            return try await transcribeInCloud(.openRouter, samples: samples) {
                OpenRouterTranscriber(
                    apiKey: try APIKeyStore.openRouter.load() ?? "",
                    config: OpenRouterTranscriptionConfig(
                        model: openRouterModel,
                        languageCode: openRouterLanguageCode.isEmpty ? nil : openRouterLanguageCode,
                        formatText: grokFormatsNumbers,
                        removesFillerWords: removesFillerWords,
                        customWords: customWords
                    )
                )
            }
        }
    }

    /// Falls back to a local model when the cloud fails, including when `makeTranscriber`
    /// can't read the API key.
    private func transcribeInCloud(
        _ provider: TranscriptionProvider,
        samples: [Float],
        makeTranscriber: () throws -> any Transcriber
    ) async throws -> TranscriptionResult {
        do {
            let result = try await makeTranscriber().transcribe(samples: samples)
            fallbackPolicy.reset(provider)
            return result
        } catch {
            try Task.checkCancellation()
            switch fallbackPolicy.decision(for: error, from: provider, isLocalModelDownloaded: ModelFiles.isAnyModelDownloaded) {
            case let .fallbackToLocal(notice):
                AppLog.transcription.error("\(provider.displayName, privacy: .public) transcription failed, falling back to a local model: \(String(describing: error), privacy: .public)")
                if let notice { AppNotification.cloudFailedFellBackToLocal(reason: notice) }
                await configureLocalModels()
                return try await localModels.transcribe(samples, with: .defaultLocal).result
            case .fail:
                AppLog.transcription.error("\(provider.displayName, privacy: .public) transcription failed and local model is not downloaded; surfacing error: \(String(describing: error), privacy: .public)")
                throw error
            }
        }
    }

    /// Both, because either may step in for the other or for a cloud provider.
    private func configureLocalModels() async {
        await cohereTranscriber.configure(languageCode: cohereLanguageCode, removesFillerWords: removesFillerWords)
        await parakeetTranscriber.setCustomWords(customWords)
    }

    private func transcribeLocally(
        _ provider: TranscriptionProvider,
        samples: [Float]
    ) async throws -> TranscriptionResult {
        // Settings shows a running download. Only wait for it if there is
        // no other model to use meanwhile.
        if !ModelFiles.isAnyModelDownloaded {
            guard let download = modelDownloadTasks[provider] else { throw LocalModels.ModelError.notDownloaded }
            try await download.value
        }
        await configureLocalModels()
        let (result, used) = try await localModels.transcribe(samples, with: provider)
        if used == provider {
            setLocalModelState(.ready, for: provider)
            announcedLocalFallback = nil
        } else if modelDownloadTasks[provider] == nil {
            // Otherwise Settings already shows that it isn't downloaded.
            if await localModels.isDownloaded(provider) {
                setLocalModelState(.failed(Self.friendlyMessage(for: LocalModels.ModelError.loadFailed)), for: provider)
            }
            if announcedLocalFallback != provider {
                announcedLocalFallback = provider
                AppNotification.usedOtherLocalModel(selected: provider, used: used)
            }
        }
        return result
    }

    private func fail(withMessage message: String) {
        recordingState = .failed(message)
        failureDismissTask?.cancel()
        failureDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, !Task.isCancelled, case .failed = self.recordingState else { return }
            self.recordingState = .idle
        }
    }

    private func refreshAPIKeyStatus(for provider: TranscriptionProvider) {
        do {
            let isSaved = try provider.apiKeyStore?.load()?.isEmpty == false
            apiKeyStatus[provider] = APIKeyStatus(isSaved: isSaved)
        } catch {
            apiKeyStatus[provider] = APIKeyStatus(error: APIKeyStore.unreadableMessage)
            AppLog.transcription.error("\(provider.displayName, privacy: .public) API key load failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func refreshSelectedProviderState() {
        let provider = transcriptionProvider
        if provider.isLocal {
            Task { [weak self] in await self?.prepareLocalModel(provider) }
        } else {
            refreshAPIKeyStatus(for: provider)
            modelState = (apiKeyStatus[provider] ?? APIKeyStatus()).modelState
        }
    }

    nonisolated static func friendlyMessage(for error: Error) -> String {
        if let cloudError = error as? any CloudTranscriberError {
            return cloudError.userMessage
        }
        if error is APIKeyStore.StoreError { return APIKeyStore.unreadableMessage }
        if let modelError = error as? LocalModels.ModelError {
            switch modelError {
            case .loadFailed, .filesDamaged: return "The transcription model couldn't be loaded"
            case .notDownloaded: return "Download the model in Settings first"
            case .downloadFailed: return "Model download failed — check your connection"
            }
        }
        return "Transcription failed"
    }
}
