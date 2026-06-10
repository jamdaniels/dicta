import AppKit
import AudioToolbox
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

    @Published var recordingState: RecordingState = .idle
    @Published var selectedSection: MainSection = .overview
    @Published var modelState: ModelState = .notDownloaded
    @Published var micTestState: MicTestState = .idle

    /// True while the Settings hotkey recorder is capturing a new shortcut;
    /// suspends the global hotkey so pressing keys doesn't start a dictation.
    @Published var isCapturingHotkey = false {
        didSet { eventTap.isSuspended = isCapturingHotkey }
    }
    @AppStorage("hotkeySpecData") private var hotkeySpecData: Data = try! JSONEncoder().encode(HotkeySpec.defaultHotkey)
    // Stored by UID, not AudioDeviceID: device IDs are transient and change
    // across reboots/replugs, which silently rebinds to the wrong device.
    @AppStorage("selectedMicrophoneUID") var selectedMicrophoneUID: String = ""
    @AppStorage("playStartSound") var playStartSound: Bool = true
    @AppStorage("recordingCue") var recordingCueID: String = RecordingCue.defaultCue.rawValue

    var recordingCue: RecordingCue {
        RecordingCue(rawValue: recordingCueID) ?? .defaultCue
    }

    /// Set by DictaApp so non-view code can open the main window.
    var openMainWindowAction: (() -> Void)?

    let permissions = PermissionsService()
    let recorder = AudioRecorder()
    let pasteService = PasteService()
    let historyStore: HistoryStore
    let transcriber: any Transcriber
    let eventTap = EventTapMonitor()
    let pillWindow = RecordingPillWindow()

    private var hotkeyEngine = HotkeyEngine()
    private var modelDownloadTask: Task<Void, Never>?
    private var micTestTask: Task<Void, Never>?
    private var holdTimer: Timer?
    private var tapTimer: Timer?
    private var pruneTimer: Timer?
    private var startDate: Date?

    init(transcriber: any Transcriber = FluidAudioTranscriber()) {
        self.transcriber = transcriber
        do {
            historyStore = try HistoryStore()
            try historyStore.prune()
            try historyStore.loadRecent()
        } catch {
            fatalError("Failed to open history store: \(error)")
        }
        configureHotkey()
        configureTimers()
        AppNotification.requestAuthorization()
    }

    var hotkeySpec: HotkeySpec {
        get {
            (try? JSONDecoder().decode(HotkeySpec.self, from: hotkeySpecData)) ?? .defaultHotkey
        }
        set {
            hotkeySpecData = (try? JSONEncoder().encode(newValue)) ?? hotkeySpecData
            eventTap.update(spec: newValue)
        }
    }

    var isRecording: Bool {
        if case .recording = recordingState { return true }
        return false
    }

    func startServices() {
        eventTap.start()
        Task {
            if await transcriber.isModelDownloaded() {
                // Warm-load the cached model so the first dictation is instant.
                modelState = .downloading(progress: nil)
                await transcriber.prepare()
                modelState = await transcriber.isModelDownloaded() ? .ready : .notDownloaded
            } else {
                modelState = .notDownloaded
            }
        }
    }

    /// Downloads (or finishes loading) the ASR model, reporting progress via
    /// `modelState`. Safe to call repeatedly; concurrent calls share one task.
    @discardableResult
    func downloadModel() -> Task<Void, Never> {
        if let modelDownloadTask { return modelDownloadTask }
        modelState = .downloading(progress: nil)
        let task = Task {
            do {
                try await transcriber.downloadModel { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading = self.modelState else { return }
                        self.modelState = .downloading(progress: fraction)
                    }
                }
                modelState = .ready
            } catch {
                modelState = .failed(Self.friendlyMessage(for: error))
            }
            modelDownloadTask = nil
        }
        modelDownloadTask = task
        return task
    }

    func stopServices() {
        eventTap.stop()
    }

    func openMainWindow() {
        openMainWindowAction?()
        NSApp.activate(ignoringOtherApps: true)
    }

    func cancelRecording() {
        recorder.cancel()
        recordingState = .idle
        pillWindow.hide()
        AppLog.recording.info("recording canceled")
    }

    private func configureHotkey() {
        eventTap.update(spec: hotkeySpec)
        eventTap.onHotkeyDown = { [weak self] in Task { @MainActor in self?.handleKeyDown() } }
        eventTap.onHotkeyUp = { [weak self] in Task { @MainActor in self?.handleKeyUp() } }
        eventTap.onEscape = { [weak self] in Task { @MainActor in self?.handleEscape() } }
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

    private func handleEscape() {
        for output in hotkeyEngine.escPressed(now: Date()) { apply(output) }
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
        do {
            try recorder.start(deviceID: resolveInputDeviceID())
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
                guard let self else { return }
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
        cancelMicTest()
        permissions.refresh()
        guard permissions.microphone == .granted, permissions.accessibility == .granted, permissions.inputMonitoring == .granted else {
            selectedSection = .settings
            openMainWindow()
            return
        }
        do {
            startDate = Date()
            let deviceID = resolveInputDeviceID()
            do {
                try recorder.start(deviceID: deviceID)
            } catch AudioRecorder.RecorderError.deviceSelectionFailed where deviceID != nil {
                // The saved microphone is gone (unplugged?); fall back to the
                // system default instead of failing the dictation.
                try recorder.start(deviceID: MicrophoneDevice.defaultInputDeviceID())
            }
            recordingState = .recording(startedAt: startDate ?? Date())
            pillWindow.showRecording(bandsProvider: { [weak self] in self?.recorder.bandLevels ?? [] })
            if playStartSound {
                SoundPlayer.play(recordingCue)
            }
            AppLog.recording.info("recording started")
        } catch {
            recordingState = .failed(String(describing: error))
            AppLog.recording.error("recording start failed: \(String(describing: error), privacy: .public)")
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
            // Route a missing model through downloadModel() so Settings shows
            // the download progress instead of the app silently stalling.
            if modelState != .ready {
                await downloadModel().value
            }
            do {
                let text = try await transcriber.transcribe(samples: samples).trimmingCharacters(in: .whitespacesAndNewlines)
                AppLog.transcription.notice("transcription length=\(text.count, privacy: .public)")
                await MainActor.run {
                    if !text.isEmpty {
                        pasteService.insert(text)
                        _ = try? historyStore.insert(text: text, durationSec: duration)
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

    private func fail(with error: Error) {
        fail(withMessage: Self.friendlyMessage(for: error))
    }

    private func fail(withMessage message: String) {
        recordingState = .failed(message)
        pillWindow.hide()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, case .failed = self.recordingState else { return }
            self.recordingState = .idle
        }
    }

    /// Resolves the stored microphone UID to a current device ID, falling
    /// back to the system default input when unset or unplugged.
    private func resolveInputDeviceID() -> AudioDeviceID? {
        if !selectedMicrophoneUID.isEmpty, let id = MicrophoneDevice.deviceID(forUID: selectedMicrophoneUID) {
            return id
        }
        return MicrophoneDevice.defaultInputDeviceID()
    }

    private static func friendlyMessage(for error: Error) -> String {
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
