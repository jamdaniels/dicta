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
        case running(level: Float)
        case passed
        case failed(String)
    }

    struct APIKeyStatus: Equatable {
        var isSaved = false
        var error: String?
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
    @Published var selectedSettingsPane: SettingsPane = .dictation
    @Published var selectedTranscriptID: Int64?
    @Published var modelState: ModelState = .notDownloaded
    @Published var micTestState: MicTestState = .idle
    @Published private(set) var apiKeyStatus: [TranscriptionProvider: APIKeyStatus] = [:]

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
    @Published private var microphoneSelection = MicrophoneSelectionPolicy.current()
    @AppStorage("playStartSound") var playStartSound: Bool = true
    @AppStorage("recordingCue") var recordingCueID: String = RecordingCue.defaultCue.rawValue
    @AppStorage("transcriptionProvider") private var transcriptionProviderRaw: String = TranscriptionProvider.localParakeet.rawValue
    /// ISO-639-1 code; empty means automatic detection.
    @AppStorage("cohereLanguageCode") var cohereLanguageCode: String = "en"
    @AppStorage("xaiLanguageCode") var xaiLanguageCode: String = "en"
    /// Languages offered as one-click buttons, comma-separated ISO-639-1 codes.
    @AppStorage("favoriteLanguageCodes") private var favoriteLanguageCodesRaw: String = "en"
    @AppStorage("xaiFormatText") var xaiFormatText: Bool = true
    @AppStorage("xaiCleanupLevel") private var xaiCleanupLevelRaw: String = TranscriptionCleanupLevel.none.rawValue
    @AppStorage("openRouterModel") var openRouterModel: OpenRouterModel = .maiTranscribe
    /// ISO-639-1 code; empty means automatic detection.
    @AppStorage("openRouterLanguageCode") var openRouterLanguageCode: String = "en"

    var recordingCue: RecordingCue {
        RecordingCue(rawValue: recordingCueID) ?? .defaultCue
    }

    var transcriptionProvider: TranscriptionProvider {
        get {
            TranscriptionProvider(rawValue: transcriptionProviderRaw) ?? .localParakeet
        }
        set {
            transcriptionProviderRaw = newValue.rawValue
            refreshSelectedProviderState()
        }
    }

    var favoriteLanguageCodes: [String] {
        get { favoriteLanguageCodesRaw.split(separator: ",").map(String.init) }
        set { favoriteLanguageCodesRaw = newValue.joined(separator: ",") }
    }

    var xaiCleanupLevel: TranscriptionCleanupLevel {
        get {
            TranscriptionCleanupLevel(rawValue: xaiCleanupLevelRaw) ?? .none
        }
        set {
            xaiCleanupLevelRaw = newValue.rawValue
        }
    }

    /// Set by DictaApp so non-view code can open the main window.
    var openMainWindowAction: (() -> Void)?

    let permissions = PermissionsService()
    private(set) var recorder = AudioRecorder()
    let pasteService = PasteService()
    let historyStore: HistoryStore
    let recordingPlayer = RecordingPlayer()
    /// The default local model, and the fallback when a cloud provider fails.
    private let parakeetTranscriber: any Transcriber
    private let cohereTranscriber = CohereTranscriber()
    let eventTap = EventTapMonitor()
    let pillWindow = RecordingPillWindow()

    private var hotkeyEngine = HotkeyEngine()
    private var modelDownloadTasks: [TranscriptionProvider: Task<Void, Never>] = [:]
    private var micTestTask: Task<Void, Never>?
    private var tapTimer: Timer?
    private var pruneTimer: Timer?
    /// Identifies the current dictation. Recorder callbacks arrive later, so
    /// they compare against this to ignore a dictation that already ended.
    private var recordingSession = 0
    private var permissionsObserver: AnyCancellable?
    /// The displays when the main window was last opened.
    private var screenFrames = NSScreen.screens.map(\.frame)

    init(localTranscriber: any Transcriber = FluidAudioTranscriber()) {
        parakeetTranscriber = localTranscriber
        historyStore = HistoryStore.openWithRecovery()
        do {
            try historyStore.prune()
            try historyStore.loadRecent()
        } catch {
            AppLog.history.error("history prune/load failed: \(String(describing: error), privacy: .public)")
        }
        refreshMicrophoneSelection()
        MicrophoneDevice.onDevicesChanged { [weak self] in
            self?.microphoneSelection = .current()
        }
        migrateLegacyHotkeyIfNeeded()
        configureHotkey()
        configureRecorder()
        configureTimers()
        AppNotification.requestAuthorization()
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
        guard specs.indices.contains(index) else { return }
        guard !specs.enumerated().contains(where: { $0.offset != index && $0.element == spec }) else { return }
        specs[index] = spec
        hotkeySpecs = specs
    }

    /// Adds an additional hotkey, ignoring one already bound.
    func addHotkey(_ spec: HotkeySpec) {
        var specs = hotkeySpecs
        guard !specs.contains(spec) else { return }
        specs.append(spec)
        hotkeySpecs = specs
    }

    func removeHotkey(at index: Int) {
        var specs = hotkeySpecs
        guard specs.indices.contains(index) else { return }
        specs.remove(at: index)
        hotkeySpecs = specs
    }

    /// One-time move from the old single-hotkey key to the array form, so an
    /// existing user keeps the shortcut they had configured.
    private func migrateLegacyHotkeyIfNeeded() {
        let defaults = UserDefaults.standard
        guard defaults.data(forKey: "hotkeySpecsData") == nil,
              let legacy = defaults.data(forKey: "hotkeySpecData"),
              let spec = try? JSONDecoder().decode(HotkeySpec.self, from: legacy) else { return }
        hotkeySpecs = [spec]
        defaults.removeObject(forKey: "hotkeySpecData")
    }

    var isRecording: Bool {
        if case .recording = recordingState { return true }
        return false
    }

    func startServices() {
        refreshMicrophoneSelection()
        pillWindow.prepare()
        eventTap.start()
        // The tap can't be created until both permissions are granted, so try
        // again when a refresh finds them. start() does nothing if it's running.
        permissionsObserver = permissions.$accessibility
            .combineLatest(permissions.$inputMonitoring)
            .sink { [weak self] accessibility, inputMonitoring in
                guard accessibility == .granted, inputMonitoring == .granted else { return }
                MainActor.assumeIsolated { self?.eventTap.start() }
            }
        refreshSelectedProviderState()
    }

    private func localTranscriber(for provider: TranscriptionProvider) -> any Transcriber {
        provider == .localCohere ? cohereTranscriber : parakeetTranscriber
    }

    /// Local model work can outlive a switch to another provider, whose own
    /// state it must not overwrite.
    private func setLocalModelState(_ newState: ModelState, for provider: TranscriptionProvider) {
        guard transcriptionProvider == provider else { return }
        modelState = newState
    }

    /// Warm-loads a cached model so the first dictation is instant.
    private func prepareLocalModel(_ provider: TranscriptionProvider) async {
        let transcriber = localTranscriber(for: provider)
        let isDownloaded = await transcriber.isModelDownloaded()
        let isDownloading = modelDownloadTasks[provider] != nil
        setLocalModelState(isDownloaded || isDownloading ? .downloading(progress: nil) : .notDownloaded, for: provider)
        guard isDownloaded, !isDownloading else { return }
        await transcriber.prepare()
        setLocalModelState(await transcriber.isModelDownloaded() ? .ready : .notDownloaded, for: provider)
    }

    /// Downloads (or finishes loading) the ASR model, reporting progress via
    /// `modelState`. Safe to call repeatedly; concurrent calls share one task.
    @discardableResult
    func downloadModel() -> Task<Void, Never> {
        guard transcriptionProvider.isLocal else {
            refreshSelectedProviderState()
            return Task {}
        }
        return startLocalModelDownload(transcriptionProvider)
    }

    @discardableResult
    private func startLocalModelDownload(_ provider: TranscriptionProvider) -> Task<Void, Never> {
        if let task = modelDownloadTasks[provider] { return task }
        let transcriber = localTranscriber(for: provider)
        setLocalModelState(.downloading(progress: nil), for: provider)
        let task = Task {
            do {
                try await transcriber.downloadModel { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = self.modelState else { return }
                        self.setLocalModelState(.downloading(progress: fraction), for: provider)
                    }
                }
                setLocalModelState(.ready, for: provider)
            } catch {
                setLocalModelState(.failed(Self.friendlyMessage(for: error)), for: provider)
            }
            modelDownloadTasks[provider] = nil
        }
        modelDownloadTasks[provider] = task
        return task
    }

    func saveAPIKey(_ apiKey: String, for provider: TranscriptionProvider) {
        do {
            try provider.apiKeyStore?.save(apiKey)
            apiKeyStatus[provider] = APIKeyStatus(isSaved: true)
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

    func stopServices() {
        eventTap.stop()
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
        guard let transcript = try? historyStore.loadLatest(on: day) else { return }
        selectedTranscriptID = transcript.id
        selectedSection = .history
    }

    var microphones: [MicrophoneDevice] { microphoneSelection.devices }

    /// The microphone the next dictation uses: the selected one, or the default
    /// while that is disconnected.
    var activeMicrophoneUID: String {
        get { microphoneSelection.repairedSelection(from: selectedMicrophoneUID) }
        set { selectedMicrophoneUID = newValue }
    }

    func refreshMicrophoneSelection() {
        microphoneSelection = .current()
        selectedMicrophoneUID = activeMicrophoneUID
    }

    func cancelRecording() {
        recordingSession += 1
        recorder.cancel()
        recordingState = .idle
        AppLog.recording.info("recording canceled")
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
            guard let self, self.recorder === recorder, self.isRecording else { return }
            // The engine still thinks the hotkey session is active; reset
            // it so the next press starts a new dictation.
            self.hotkeyEngine.reset()
            self.pillWindow.showNotice("Maximum length reached", systemImage: "timer")
            self.stopAndTranscribe()
            // The user may be talking without watching the screen.
            NSSound.beep()
        }
        recorder.onInterrupted = { [weak self, weak recorder] in
            guard let self, self.recorder === recorder, self.isRecording else { return }
            self.hotkeyEngine.reset()
            self.pillWindow.showNotice("Microphone stopped", systemImage: "mic.slash")
            self.stopAndTranscribe()
            NSSound.beep()
        }
    }

    private func configureTimers() {
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in try? self?.historyStore.prune() }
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
        micTestState = .running(level: 0)
        micTestTask = Task { [weak self] in
            // Canceled at any await: a dictation took over and reset the state.
            guard let self, !Task.isCancelled else { return }
            let startResult = await withCheckedContinuation { continuation in
                self.recorder.start(preferredUID: self.selectedMicrophoneUID) { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            switch startResult {
            case let .success(uid):
                self.selectedMicrophoneUID = uid
            case let .failure(error):
                AppLog.recording.error("mic test start failed: \(String(describing: error), privacy: .public)")
                if case AudioRecorder.RecorderError.noInputDevice = error {
                    self.micTestState = .failed("No microphone selected")
                } else {
                    self.micTestState = .failed("Could not start the microphone")
                }
                self.micTestTask = nil
                return
            }
            let started = Date()
            while Date().timeIntervalSince(started) < 3 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled else { return }
                self.micTestState = .running(level: self.recorder.rmsLevel)
            }
            let samples = await withCheckedContinuation { continuation in
                self.recorder.stop { continuation.resume(returning: $0) }
            }
            guard !Task.isCancelled else { return }
            let peak = AudioRecorder.peakMagnitude(samples)
            AppLog.recording.notice("mic test samples=\(samples.count, privacy: .public) peak=\(peak, privacy: .public)")
            self.micTestState = peak >= 0.001 ? .passed : .failed("No audio detected from this input")
            self.micTestTask = nil
        }
    }

    private func cancelMicTest() {
        guard micTestTask != nil else { return }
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
            case let .success(uid):
                if uid != self.selectedMicrophoneUID { self.selectedMicrophoneUID = uid }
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
            openSettings(.audio)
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

    /// Replaces the recorder unless canceled once it has started or stopped.
    /// Long enough for a slow Bluetooth microphone that is still opening.
    private func recorderTimeout(session: Int) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, session == self.recordingSession else { return }
            self.replaceStuckRecorder()
        }
    }

    /// CoreAudio calls can block forever, and everything queued on that
    /// recorder with them. Continue with a new one instead of staying stuck.
    private func replaceStuckRecorder() {
        AppLog.recording.fault("recorder did not respond in time; replacing it")
        recordingSession += 1
        hotkeyEngine.reset()
        recorder = AudioRecorder()
        configureRecorder()
        fail(withMessage: "Microphone not responding. Try again.")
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
        // A dictation whose loudest moment is this quiet contains no speech;
        // tell the user the microphone is dead instead of silently inserting
        // nothing.
        let peak = AudioRecorder.peakMagnitude(samples)
        AppLog.recording.notice("recording stats samples=\(samples.count, privacy: .public) peak=\(peak, privacy: .public)")
        guard peak >= 0.001 else {
            fail(withMessage: Self.noAudioMessage)
            return
        }

        Task {
            do {
                let started = ContinuousClock.now
                let source = transcriptionSourceName
                let result = try await transcribeWithSelectedProvider(samples: samples)
                let elapsedMs = Int((ContinuousClock.now - started) / .milliseconds(1))
                AppLog.transcription.notice("transcription length=\(result.text.count, privacy: .public) selected=\(source, privacy: .public) ms=\(elapsedMs, privacy: .public)")
                if !result.text.isEmpty { pasteService.insert(result.text) }
                recordingState = .idle
                AppLog.transcription.info("transcription succeeded")
                if !result.text.isEmpty {
                    let audioFileName = await saveRecording(samples)
                    _ = try? historyStore.insert(
                        text: result.text,
                        rawText: result.rawText?.isEmpty == false ? result.rawText : nil,
                        durationSec: duration,
                        audioFileName: audioFileName
                    )
                }
            } catch {
                await MainActor.run {
                    fail(with: error)
                    AppLog.transcription.error("transcription failed: \(String(describing: error), privacy: .public)")
                }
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
        switch transcriptionProvider {
        case .localParakeet, .localCohere, .xai:
            return transcriptionProvider.rawValue
        case .openRouter:
            return openRouterModel.rawValue
        }
    }

    private func transcribeWithSelectedProvider(samples: [Float]) async throws -> TranscriptionResult {
        let provider = transcriptionProvider
        switch provider {
        case .localParakeet, .localCohere:
            return try await transcribeWithLocalModel(provider, samples: samples)
        case .xai, .openRouter:
            do {
                return try await currentTranscriber()
                    .transcribeResult(samples: samples)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                let cloudError = error as? any CloudTranscriberError
                let isDownloaded = await parakeetTranscriber.isModelDownloaded()
                switch TranscriptionFallbackPolicy().decision(
                    isAuthFailure: cloudError?.isAuthFailure ?? false,
                    isLocalModelDownloaded: isDownloaded
                ) {
                case let .fallbackToLocal(surfaceKeyIssue):
                    AppLog.transcription.error("\(provider.displayName, privacy: .public) transcription failed, falling back to local Parakeet: \(String(describing: error), privacy: .public)")
                    if surfaceKeyIssue, let cloudError {
                        AppNotification.cloudKeyFailedFellBackToLocal(reason: cloudError.userMessage)
                    }
                    return try await parakeetTranscriber.transcribeResult(samples: samples)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                case .fail:
                    AppLog.transcription.error("\(provider.displayName, privacy: .public) transcription failed and local model is not downloaded; surfacing error: \(String(describing: error), privacy: .public)")
                    throw error
                }
            }
        }
    }

    private func transcribeWithLocalModel(
        _ provider: TranscriptionProvider,
        samples: [Float]
    ) async throws -> TranscriptionResult {
        if provider == .localCohere { await cohereTranscriber.setLanguage(code: cohereLanguageCode) }
        let transcriber = localTranscriber(for: provider)
        let isModelDownloaded = await transcriber.isModelDownloaded()
        if modelState != .ready || !isModelDownloaded {
            // Route a missing model through the shared download task so Settings
            // shows progress instead of the app silently stalling.
            await startLocalModelDownload(provider).value
        }
        return try await transcriber.transcribeResult(samples: samples)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func fail(with error: Error) {
        fail(withMessage: Self.friendlyMessage(for: error))
    }

    private func fail(withMessage message: String) {
        recordingState = .failed(message)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, case .failed = self.recordingState else { return }
            self.recordingState = .idle
        }
    }

    private func refreshAPIKeyStatus(for provider: TranscriptionProvider) {
        do {
            let isSaved = try provider.apiKeyStore?.load()?.isEmpty == false
            apiKeyStatus[provider] = APIKeyStatus(isSaved: isSaved)
        } catch {
            apiKeyStatus[provider] = APIKeyStatus(error: "Could not read saved API key")
            AppLog.transcription.error("\(provider.displayName, privacy: .public) API key load failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func refreshSelectedProviderState() {
        let provider = transcriptionProvider
        if provider.isLocal {
            Task { [weak self] in await self?.prepareLocalModel(provider) }
        } else {
            refreshAPIKeyStatus(for: provider)
            modelState = apiKeyStatus[provider]?.isSaved == true ? .ready : .notDownloaded
        }
    }

    private func currentTranscriber() throws -> any Transcriber {
        switch transcriptionProvider {
        case .localParakeet, .localCohere:
            return localTranscriber(for: transcriptionProvider)
        case .xai:
            guard let apiKey = try APIKeyStore.xai.load(), !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw XAITranscriberError.missingAPIKey
            }
            return XAITranscriber(
                apiKey: apiKey,
                config: XAITranscriptionConfig(
                    languageCode: xaiLanguageCode,
                    formatText: xaiFormatText,
                    cleanupLevel: xaiCleanupLevel
                )
            )
        case .openRouter:
            guard let apiKey = try APIKeyStore.openRouter.load() else {
                throw OpenRouterTranscriberError.missingAPIKey
            }
            return OpenRouterTranscriber(
                apiKey: apiKey,
                config: OpenRouterTranscriptionConfig(
                    model: openRouterModel,
                    languageCode: openRouterLanguageCode.isEmpty ? nil : openRouterLanguageCode
                )
            )
        }
    }

    nonisolated static func friendlyMessage(for error: Error) -> String {
        if let cloudError = error as? any CloudTranscriberError {
            return cloudError.userMessage
        }
        let description = String(describing: error)
        if description.localizedCaseInsensitiveContains("invalidAudioData") {
            return "Recording was too short to transcribe"
        }
        if description.localizedCaseInsensitiveContains("download") || (error as NSError).domain == NSURLErrorDomain {
            return "Model download failed — check your connection"
        }
        return "Transcription failed"
    }
}
