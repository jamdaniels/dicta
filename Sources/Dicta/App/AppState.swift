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

    @Published var recordingState: RecordingState = .idle
    @Published var selectedSection: MainSection = .overview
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
    @AppStorage("playStartSound") var playStartSound: Bool = true
    @AppStorage("recordingCue") var recordingCueID: String = RecordingCue.defaultCue.rawValue
    @AppStorage("transcriptionProvider") private var transcriptionProviderRaw: String = TranscriptionProvider.localParakeet.rawValue
    @AppStorage("xaiLanguageCode") var xaiLanguageCode: String = "en"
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
    let recorder = AudioRecorder()
    let pasteService = PasteService()
    let historyStore: HistoryStore
    let localTranscriber: any Transcriber
    let eventTap = EventTapMonitor()
    let pillWindow = RecordingPillWindow()

    private var hotkeyEngine = HotkeyEngine()
    private var modelDownloadTask: Task<Void, Never>?
    private var micTestTask: Task<Void, Never>?
    private var holdTimer: Timer?
    private var tapTimer: Timer?
    private var pruneTimer: Timer?
    private var startDate: Date?
    private var permissionsObserver: AnyCancellable?

    init(localTranscriber: any Transcriber = FluidAudioTranscriber()) {
        self.localTranscriber = localTranscriber
        historyStore = HistoryStore.openWithRecovery()
        do {
            try historyStore.prune()
            try historyStore.loadRecent()
        } catch {
            AppLog.history.error("history prune/load failed: \(String(describing: error), privacy: .public)")
        }
        refreshMicrophoneSelection()
        migrateLegacyHotkeyIfNeeded()
        configureHotkey()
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
        eventTap.start()
        // The tap can't be created until both permissions are granted, so try
        // again when a refresh finds them. start() does nothing if it's running.
        permissionsObserver = permissions.$accessibility
            .combineLatest(permissions.$inputMonitoring)
            .sink { [weak self] accessibility, inputMonitoring in
                guard accessibility == .granted, inputMonitoring == .granted else { return }
                MainActor.assumeIsolated { self?.eventTap.start() }
            }
        Task {
            guard transcriptionProvider == .localParakeet else {
                refreshSelectedProviderState()
                return
            }
            if await localTranscriber.isModelDownloaded() {
                // Warm-load the cached model so the first dictation is instant.
                setLocalModelState(.downloading(progress: nil))
                await localTranscriber.prepare()
                setLocalModelState(await localTranscriber.isModelDownloaded() ? .ready : .notDownloaded)
            } else {
                setLocalModelState(.notDownloaded)
            }
        }
    }

    /// Local model work can outlive a switch to a cloud provider, whose own
    /// state it must not overwrite.
    private func setLocalModelState(_ newState: ModelState) {
        guard transcriptionProvider == .localParakeet else { return }
        modelState = newState
    }

    /// Downloads (or finishes loading) the ASR model, reporting progress via
    /// `modelState`. Safe to call repeatedly; concurrent calls share one task.
    @discardableResult
    func downloadModel() -> Task<Void, Never> {
        guard transcriptionProvider == .localParakeet else {
            refreshSelectedProviderState()
            return Task {}
        }
        return startLocalModelDownload()
    }

    @discardableResult
    private func startLocalModelDownload() -> Task<Void, Never> {
        if let modelDownloadTask { return modelDownloadTask }
        setLocalModelState(.downloading(progress: nil))
        let task = Task {
            do {
                try await localTranscriber.downloadModel { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = self.modelState else { return }
                        self.modelState = .downloading(progress: fraction)
                    }
                }
                setLocalModelState(.ready)
            } catch {
                setLocalModelState(.failed(Self.friendlyMessage(for: error)))
            }
            modelDownloadTask = nil
        }
        modelDownloadTask = task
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
        openMainWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func refreshMicrophoneSelection() {
        let devices = MicrophoneDevice.allInputDevices()
        let policy = MicrophoneSelectionPolicy(
            devices: devices,
            defaultDevice: MicrophoneDevice.defaultInputDevice()
        )
        selectedMicrophoneUID = policy.repairedSelection(from: selectedMicrophoneUID)
    }

    func cancelRecording() {
        recorder.cancel()
        recordingState = .idle
        pillWindow.hide()
        AppLog.recording.info("recording canceled")
    }

    private func configureHotkey() {
        eventTap.update(specs: hotkeySpecs)
        eventTap.onHotkeyDown = { [weak self] in Task { @MainActor in self?.handleKeyDown() } }
        eventTap.onHotkeyUp = { [weak self] in Task { @MainActor in self?.handleKeyUp() } }
        // The tap callback runs on the main run loop (EventTapMonitor adds its
        // source to CFRunLoopGetMain()), so hopping via assumeIsolated is safe and
        // lets the tap know synchronously whether Esc was consumed.
        eventTap.onEscape = { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return false }
                return self.handleEscape()
            }
        }
        recorder.onAutoStop = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // The engine still thinks the hotkey session is active; reset
                // it so the next press starts a new dictation.
                self.hotkeyEngine.reset()
                self.stopAndTranscribe()
            }
        }
    }

    private func configureTimers() {
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 24 * 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in try? self?.historyStore.prune() }
        }
    }

    private func handleKeyDown() {
        for output in hotkeyEngine.keyDown(now: Date()) { apply(output) }
        scheduleHoldTimer()
    }

    private func handleKeyUp() {
        holdTimer?.invalidate()
        for output in hotkeyEngine.keyUp(now: Date()) { apply(output) }
        scheduleTapTimer()
    }

    /// Returns true when Esc canceled an active dictation (the keystroke must
    /// then be swallowed rather than delivered to the frontmost app).
    private func handleEscape() -> Bool {
        let outputs = hotkeyEngine.escPressed(now: Date())
        for output in outputs { apply(output) }
        return outputs.contains(.cancelRecording)
    }

    private func scheduleHoldTimer() {
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.350, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for output in self.hotkeyEngine.timeout(now: Date()) { self.apply(output) }
            }
        }
    }

    private func scheduleTapTimer() {
        tapTimer?.invalidate()
        tapTimer = Timer.scheduledTimer(withTimeInterval: 0.360, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                for output in self.hotkeyEngine.timeout(now: Date()) { self.apply(output) }
            }
        }
    }

    private func apply(_ output: HotkeyEngine.Output) {
        switch output {
        case .startRecording:
            startRecording()
        case .stopAndTranscribe:
            stopAndTranscribe()
        case .cancelRecording:
            cancelRecording()
        }
    }

    /// Records ~3 seconds from the selected microphone and reports whether
    /// any audio actually reached the app — the in-app way to verify the
    /// whole capture path without involving the model.
    func runMicTest() {
        guard !isRecording, micTestTask == nil else { return }
        guard let deviceID = resolveInputDeviceID() else {
            micTestState = .failed("No microphone selected")
            AppLog.recording.error("mic test blocked: no selected microphone")
            return
        }
        do {
            try recorder.start(deviceID: deviceID)
        } catch {
            micTestState = .failed("Could not start the microphone")
            AppLog.recording.error("mic test start failed: \(String(describing: error), privacy: .public)")
            return
        }
        micTestState = .running(level: 0)
        micTestTask = Task { [weak self] in
            let started = Date()
            while Date().timeIntervalSince(started) < 3, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                // Canceled mid-sleep: a dictation took over and reset the state.
                guard let self, !Task.isCancelled else { return }
                self.micTestState = .running(level: self.recorder.rmsLevel)
            }
            guard let self, !Task.isCancelled else { return }
            let samples = self.recorder.stop()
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
        _ = recorder.stop()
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
        permissions.refresh()
        guard permissions.microphone == .granted, permissions.accessibility == .granted, permissions.inputMonitoring == .granted else {
            selectedSection = .settings
            openMainWindow()
            return
        }
        do {
            startDate = Date()
            guard let deviceID = resolveInputDeviceID() else {
                showMissingMicrophone()
                return
            }
            do {
                try recorder.start(deviceID: deviceID)
            } catch AudioRecorder.RecorderError.deviceSelectionFailed {
                guard let fallback = MicrophoneDevice.defaultInputDevice() else {
                    showMissingMicrophone()
                    return
                }
                selectedMicrophoneUID = fallback.uid
                try recorder.start(deviceID: fallback.id)
            }
            recordingState = .recording(startedAt: startDate ?? Date())
            pillWindow.showRecording(bandsProvider: { [weak self] in self?.recorder.bandLevels ?? [] })
            if playStartSound {
                SoundPlayer.play(recordingCue)
            }
            AppLog.recording.info("recording started")
        } catch {
            AppLog.recording.error("recording start failed: \(String(describing: error), privacy: .public)")
            fail(withMessage: "Could not start the microphone")
        }
    }

    private func stopAndTranscribe() {
        guard isRecording else { return }
        let duration = Date().timeIntervalSince(startDate ?? Date())
        let samples = recorder.stop()
        AppLog.recording.info("recording stopped samples=\(samples.count, privacy: .public)")

        // Under ~0.1s of audio can't contain speech; don't bother the model.
        guard samples.count >= 1600 else {
            recordingState = .idle
            pillWindow.hide()
            return
        }
        // A dictation whose loudest moment is this quiet contains no speech;
        // tell the user the microphone is dead instead of silently inserting
        // nothing.
        let peak = AudioRecorder.peakMagnitude(samples)
        AppLog.recording.notice("recording stats samples=\(samples.count, privacy: .public) peak=\(peak, privacy: .public)")
        guard peak >= 0.001 else {
            fail(withMessage: "No audio detected — test your microphone in Settings")
            return
        }

        recordingState = .transcribing
        pillWindow.showTranscribing()

        Task {
            do {
                let started = ContinuousClock.now
                let source = transcriptionSourceName
                let result = try await transcribeWithSelectedProvider(samples: samples)
                let elapsedMs = Int((ContinuousClock.now - started) / .milliseconds(1))
                AppLog.transcription.notice("transcription length=\(result.text.count, privacy: .public) selected=\(source, privacy: .public) ms=\(elapsedMs, privacy: .public)")
                await MainActor.run {
                    if !result.text.isEmpty {
                        pasteService.insert(result.text)
                        _ = try? historyStore.insert(
                            text: result.text,
                            rawText: result.rawText?.isEmpty == false ? result.rawText : nil,
                            durationSec: duration
                        )
                    }
                    recordingState = .idle
                    pillWindow.hide()
                    AppLog.transcription.info("transcription succeeded")
                }
            } catch {
                await MainActor.run {
                    fail(with: error)
                    AppLog.transcription.error("transcription failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }

    /// The selected provider and model, for logs.
    private var transcriptionSourceName: String {
        switch transcriptionProvider {
        case .localParakeet, .xai:
            return transcriptionProvider.rawValue
        case .openRouter:
            return openRouterModel.rawValue
        }
    }

    private func transcribeWithSelectedProvider(samples: [Float]) async throws -> TranscriptionResult {
        let provider = transcriptionProvider
        switch provider {
        case .localParakeet:
            return try await transcribeWithLocalParakeet(samples: samples)
        case .xai, .openRouter:
            do {
                return try await currentTranscriber()
                    .transcribeResult(samples: samples)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                let cloudError = error as? any CloudTranscriberError
                let isDownloaded = await localTranscriber.isModelDownloaded()
                switch TranscriptionFallbackPolicy().decision(
                    isAuthFailure: cloudError?.isAuthFailure ?? false,
                    isLocalModelDownloaded: isDownloaded
                ) {
                case let .fallbackToLocal(surfaceKeyIssue):
                    AppLog.transcription.error("\(provider.displayName, privacy: .public) transcription failed, falling back to local Parakeet: \(String(describing: error), privacy: .public)")
                    if surfaceKeyIssue, let cloudError {
                        AppNotification.cloudKeyFailedFellBackToLocal(reason: cloudError.userMessage)
                    }
                    return try await localTranscriber.transcribeResult(samples: samples)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                case .fail:
                    AppLog.transcription.error("\(provider.displayName, privacy: .public) transcription failed and local model is not downloaded; surfacing error: \(String(describing: error), privacy: .public)")
                    throw error
                }
            }
        }
    }

    private func transcribeWithLocalParakeet(samples: [Float]) async throws -> TranscriptionResult {
        let isModelDownloaded = await localTranscriber.isModelDownloaded()
        if modelState != .ready || !isModelDownloaded {
            // Route a missing model through the shared download task so Settings
            // shows progress instead of the app silently stalling.
            await startLocalModelDownload().value
        }
        return try await localTranscriber.transcribeResult(samples: samples)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func fail(with error: Error) {
        fail(withMessage: Self.friendlyMessage(for: error))
    }

    private func fail(withMessage message: String) {
        recordingState = .failed(message)
        pillWindow.showMessage(message)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, case .failed = self.recordingState else { return }
            self.recordingState = .idle
            self.pillWindow.hide()
        }
    }

    private func showMissingMicrophone() {
        selectedSection = .settings
        AppLog.recording.error("recording blocked: no selected microphone")
        fail(withMessage: "No mic selected")
    }

    /// Resolves the stored microphone UID to a current device ID. If the
    /// selected UID is empty or gone, repair it to the default device when one
    /// is available; otherwise return nil so recording can be blocked clearly.
    private func resolveInputDeviceID() -> AudioDeviceID? {
        let devices = MicrophoneDevice.allInputDevices()
        let policy = MicrophoneSelectionPolicy(
            devices: devices,
            defaultDevice: MicrophoneDevice.defaultInputDevice()
        )
        selectedMicrophoneUID = policy.repairedSelection(from: selectedMicrophoneUID)
        guard !selectedMicrophoneUID.isEmpty else { return nil }
        return policy.selectedDeviceID(for: selectedMicrophoneUID)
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
        switch transcriptionProvider {
        case .localParakeet:
            Task { [weak self] in
                guard let self else { return }
                let isDownloaded = await self.localTranscriber.isModelDownloaded()
                if self.modelDownloadTask != nil {
                    self.setLocalModelState(.downloading(progress: nil))
                } else {
                    self.setLocalModelState(isDownloaded ? .ready : .notDownloaded)
                }
            }
        case .xai, .openRouter:
            let provider = transcriptionProvider
            refreshAPIKeyStatus(for: provider)
            modelState = apiKeyStatus[provider]?.isSaved == true ? .ready : .notDownloaded
        }
    }

    private func currentTranscriber() throws -> any Transcriber {
        switch transcriptionProvider {
        case .localParakeet:
            return localTranscriber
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
