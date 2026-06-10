import AppKit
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

    @Published var recordingState: RecordingState = .idle
    @Published var selectedSection: MainSection = .overview
    @AppStorage("hotkeySpecData") private var hotkeySpecData: Data = try! JSONEncoder().encode(HotkeySpec.defaultHotkey)
    @AppStorage("selectedMicrophoneID") var selectedMicrophoneID: Int = 0

    let permissions = PermissionsService()
    let recorder = AudioRecorder()
    let pasteService = PasteService()
    let historyStore: HistoryStore
    let transcriber: any Transcriber
    let eventTap = EventTapMonitor()
    let pillWindow = RecordingPillWindow()

    private var hotkeyEngine = HotkeyEngine()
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
    }

    func stopServices() {
        eventTap.stop()
    }

    func openMainWindow() {
        NSApp.sendAction(Selector(("showMainWindow:")), to: nil, from: nil)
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
        recorder.onAutoStop = { [weak self] in Task { @MainActor in self?.stopAndTranscribe() } }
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

    private func startRecording() {
        guard permissions.microphone == .granted, permissions.accessibility == .granted, permissions.inputMonitoring == .granted else {
            selectedSection = .settings
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        do {
            startDate = Date()
            try recorder.start()
            recordingState = .recording(startedAt: startDate ?? Date())
            pillWindow.show(levelProvider: { [weak self] in self?.recorder.rmsLevel ?? 0 })
            NSSound(named: "blip.wav")?.play()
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
        recordingState = .transcribing
        pillWindow.hide()
        AppLog.recording.info("recording stopped samples=\(samples.count, privacy: .public)")

        Task {
            do {
                let text = try await transcriber.transcribe(samples: samples).trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run {
                    if !text.isEmpty {
                        pasteService.insert(text)
                        _ = try? historyStore.insert(text: text, durationSec: duration)
                    }
                    recordingState = .idle
                    AppLog.transcription.info("transcription succeeded")
                }
            } catch {
                await MainActor.run {
                    recordingState = .failed(String(describing: error))
                    AppLog.transcription.error("transcription failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
    }
}
