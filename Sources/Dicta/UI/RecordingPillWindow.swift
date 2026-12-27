import AppKit
import SwiftUI

@MainActor
final class RecordingPillWindow {
    private lazy var panel = makePanel()
    private let model = PillModel()
    private var isHiding = false
    private var noticeTask: Task<Void, Never>?
    /// What to do once the current notice has been readable long enough.
    private var afterNotice: (() -> Void)?

    /// Builds and lays out the panel ahead of time so the first dictation
    /// doesn't pay for it.
    func prepare() {
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    /// The response to the hotkey, so nothing may delay it.
    func showRecording(bandsProvider: @escaping @MainActor () -> [Float]) {
        endNotice()
        model.bandsProvider = bandsProvider
        model.showWaves(.recording, animated: false)
        present()
    }

    func showTranscribing() {
        if noticeTask != nil {
            afterNotice = { [weak self] in self?.showTranscribing() }
            return
        }
        model.showWaves(.transcribing, animated: isShown)
        present()
    }

    func showMessage(_ message: String, systemImage: String = "exclamationmark.triangle.fill") {
        endNotice()
        let content = PillMessage(text: message, systemImage: systemImage)
        model.showMessage(content, animated: isShown)
        present()
    }

    /// Shows a message for two seconds. Transcribing or hiding in the meantime
    /// waits until it is over; a new recording or an error replaces it at once.
    func showNotice(_ message: String, systemImage: String) {
        showMessage(message, systemImage: systemImage)
        noticeTask = Task { [weak self] in
            // Two seconds to read, plus the time the text takes to appear.
            try? await Task.sleep(for: .seconds(2.2))
            guard let self, !Task.isCancelled else { return }
            let next = self.afterNotice
            self.endNotice()
            next?()
        }
    }

    private func endNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        afterNotice = nil
    }

    func hide() {
        if noticeTask != nil {
            afterNotice = { [weak self] in self?.hide() }
            return
        }
        guard isShown else { return }
        isHiding = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.finishHiding() }
        }
    }

    private func finishHiding() {
        // Shown again while fading out.
        guard isHiding else { return }
        isHiding = false
        panel.orderOut(nil)
        model.reset()
        // Render the reset state now, so the next appearance animates from it.
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    private var isShown: Bool {
        panel.isVisible && !isHiding
    }

    private func present() {
        let isAppearing = !isShown
        if !panel.isVisible { panel.alphaValue = 0 }
        isHiding = false
        position()
        panel.orderFrontRegardless()
        guard isAppearing else { return }
        model.appear()
        // Also takes over from a fade-out that is still running.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = PillMetrics.appearDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: PillMetrics.panelWidth, height: PillMetrics.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // The system's default panel fade would delay the pill.
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        let hostingView = NSHostingView(rootView: RecordingPillView(model: model))
        // The panel stays wide and transparent; only the capsule in it resizes.
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        model.onShapeChange = { [weak panel] in panel?.invalidateShadow() }
        return panel
    }

    private func position() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.visibleFrame else { return }
        let width = max(PillMetrics.panelWidth, model.width)
        let origin = NSPoint(x: frame.midX - width / 2, y: frame.minY + 48)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: PillMetrics.height)), display: true)
    }
}

private struct PillMessage {
    let text: String
    let systemImage: String

    var width: CGFloat {
        let textWidth = ceil((text as NSString).size(withAttributes: [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        ]).width)
        return max(PillMetrics.visualizerWidth, textWidth + PillMetrics.messageHorizontalPadding)
    }
}

@MainActor
private final class PillModel: ObservableObject {
    enum Waves {
        case recording
        case transcribing
    }

    @Published private(set) var waves: Waves = .recording
    @Published private(set) var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    /// Kept while it fades out.
    @Published private(set) var message: PillMessage?
    @Published private(set) var width = PillMetrics.visualizerWidth
    @Published private(set) var scale = PillMetrics.hiddenScale
    @Published private(set) var wavesVisibility = 1.0
    @Published private(set) var messageVisibility = 0.0
    var bandsProvider: (@MainActor () -> [Float])?
    /// Called on every frame while the capsule may be changing size.
    var onShapeChange: (() -> Void)?

    private var isShowingMessage: Bool { messageVisibility == 1 }
    private var shapeChangesUntil = Date.distantPast
    private var timer: Timer?
    private let attackSpeed: Float = 0.72
    private let releaseSpeed: Float = 0.3
    private let transcribingWaveSpeed = 8.0
    private let transcribingWaveBase = 0.1
    private let transcribingWaveAmplitude = 0.5

    // Analyzer bands come low→high; show them blooming from the center so
    // voice fundamentals drive the middle bars and sibilants the edges.
    private static let displayBand: [Int] = {
        let center = (SpectrumAnalyzer.bandCount - 1) / 2
        return (0..<SpectrumAnalyzer.bandCount).map { position in
            position >= center ? 2 * (position - center) : 2 * (center - position) - 1
        }
    }()

    /// Pops up to full size; the panel fades in alongside.
    func appear() {
        animate(.easeOut(duration: PillMetrics.appearDuration), if: !reduceMotion) { scale = 1 }
        shapeChangesUntil = Date().addingTimeInterval(0.3)
    }

    /// Coming from a message: the text blurs away, the pill shrinks, and the
    /// waves return.
    func showWaves(_ waves: Waves, animated: Bool) {
        self.waves = waves
        let animated = animated && isShowingMessage
        animate(.easeIn(duration: 0.1), if: animated) { messageVisibility = 0 }
        resize(to: PillMetrics.visualizerWidth, delay: 0.05, animated: animated)
        animate(.easeOut(duration: 0.14).delay(0.15), if: animated) { wavesVisibility = 1 }
        startTimer()
    }

    /// The pill extends, the waves disappear, and the text comes into focus.
    func showMessage(_ message: PillMessage, animated: Bool) {
        let animated = animated && !isShowingMessage
        self.message = message
        resize(to: message.width, delay: 0, animated: animated)
        animate(.easeOut(duration: 0.08).delay(0.05), if: animated) { wavesVisibility = 0 }
        animate(.easeOut(duration: 0.16).delay(0.12), if: animated) { messageVisibility = 1 }
        startTimer()
    }

    /// Back to the state the next recording starts from.
    func reset() {
        stopTimer()
        levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
        waves = .recording
        message = nil
        width = PillMetrics.visualizerWidth
        scale = PillMetrics.hiddenScale
        wavesVisibility = 1
        messageVisibility = 0
    }

    private func resize(to newWidth: CGFloat, delay: TimeInterval, animated: Bool) {
        animate(.smooth(duration: 0.2).delay(delay), if: animated && !reduceMotion) { width = newWidth }
        shapeChangesUntil = Date().addingTimeInterval(animated ? 0.6 : 0.1)
    }

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func animate(_ animation: Animation, if animated: Bool, _ change: () -> Void) {
        withAnimation(animated ? animation : nil, change)
    }

    /// Runs the 60 fps timer only while something moves, so neither the hidden
    /// panel nor a resting message wakes the app.
    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        let isChangingShape = Date() < shapeChangesUntil
        if isChangingShape { onShapeChange?() }

        // Work on a copy so each frame publishes once, and not at all in silence.
        var levels = levels
        if waves == .transcribing, !isShowingMessage {
            // A soft traveling wave signals "working" without audio input.
            let time = Date().timeIntervalSinceReferenceDate
            for index in levels.indices {
                let wave = (sin(time * transcribingWaveSpeed - Double(index) * 0.9) + 1) / 2
                levels[index] = Float(transcribingWaveBase + wave * transcribingWaveAmplitude)
            }
        } else {
            // Under a message the bars settle back to dots while they fade.
            let targets = isShowingMessage ? [] : bandsProvider?() ?? []
            for index in levels.indices {
                let band = Self.displayBand[index]
                let target = band < targets.count ? targets[band] : 0
                // Fast attack, slow release keeps the dots lively but lets
                // them settle back to dots in silence without flicker.
                let factor = target > levels[index] ? attackSpeed : releaseSpeed
                levels[index] += (target - levels[index]) * factor
                if levels[index] < 0.02 { levels[index] = 0 }
            }
        }
        if levels != self.levels { self.levels = levels }
        if isShowingMessage, !isChangingShape, levels.allSatisfy({ $0 == 0 }) { stopTimer() }
    }
}

private enum PillMetrics {
    static let dotSize: CGFloat = 4
    static let spacing: CGFloat = 4.5
    static let height: CGFloat = 32
    static let maxBarHeight: CGFloat = 25
    // Visualizer width plus a 13 pt inset per side keeps the capsule hugging
    // the bars instead of floating them in empty space.
    static let visualizerWidth: CGFloat = CGFloat(SpectrumAnalyzer.bandCount) * dotSize
        + CGFloat(SpectrumAnalyzer.bandCount - 1) * spacing + 26
    static let messageHorizontalPadding: CGFloat = 48
    static let panelWidth: CGFloat = 520
    static let messageBlur: CGFloat = 6
    static let appearDuration: TimeInterval = 0.14
    static let hiddenScale: CGFloat = 0.8
}

private struct RecordingPillView: View {
    @ObservedObject fileprivate var model: PillModel

    var body: some View {
        ZStack {
            HStack(spacing: PillMetrics.spacing) {
                ForEach(model.levels.indices, id: \.self) { index in
                    Capsule()
                        .fill(model.waves == .recording ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .frame(width: PillMetrics.dotSize, height: height(for: index))
                }
            }
            .opacity(model.wavesVisibility)
            if let message = model.message {
                Label(message.text, systemImage: message.systemImage)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize()
                    .blur(radius: (1 - model.messageVisibility) * PillMetrics.messageBlur)
                    .opacity(model.messageVisibility)
            }
        }
        .frame(width: model.width, height: PillMetrics.height)
        .clipShape(Capsule())
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .scaleEffect(model.scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func height(for index: Int) -> CGFloat {
        PillMetrics.dotSize + CGFloat(model.levels[index]) * (PillMetrics.maxBarHeight - PillMetrics.dotSize)
    }
}
