import AppKit
import SwiftUI

@MainActor
final class RecordingPillWindow {
    enum Phase: Equatable {
        case recording
        case transcribing
        case message(String)
    }

    private var panel: NSPanel?
    private let model = PillModel()

    func showRecording(bandsProvider: @escaping @MainActor () -> [Float]) {
        model.bandsProvider = bandsProvider
        model.phase = .recording
        present()
    }

    func showTranscribing() {
        model.phase = .transcribing
        present()
    }

    func showMessage(_ message: String) {
        model.phase = .message(message)
        present()
    }

    func hide() {
        model.isVisible = false
        panel?.orderOut(nil)
    }

    private func present() {
        let width = width(for: model.phase)
        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: width, height: PillMetrics.height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isFloatingPanel = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.contentView = NSHostingView(rootView: RecordingPillView(model: model))
            self.panel = panel
        }
        resize(width: width)
        position()
        model.isVisible = true
        panel?.orderFrontRegardless()
    }

    private func resize(width: CGFloat) {
        guard let panel else { return }
        var frame = panel.frame
        frame.size = NSSize(width: width, height: PillMetrics.height)
        panel.setFrame(frame, display: true)
    }

    private func width(for phase: Phase) -> CGFloat {
        switch phase {
        case .recording, .transcribing:
            return PillMetrics.visualizerWidth
        case let .message(message):
            let textWidth = ceil((message as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
            ]).width)
            return max(PillMetrics.visualizerWidth, textWidth + PillMetrics.messageHorizontalPadding)
        }
    }

    private func position() {
        guard let panel else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let frame = screen?.visibleFrame else { return }
        let x = frame.midX - panel.frame.width / 2
        let y = frame.minY + 48
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

@MainActor
private final class PillModel: ObservableObject {
    @Published var phase: RecordingPillWindow.Phase = .recording
    var bandsProvider: (@MainActor () -> [Float])?
    /// Gates the animation timer so the hidden panel stops re-rendering.
    var isVisible = false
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
}

private struct RecordingPillView: View {
    @ObservedObject fileprivate var model: PillModel
    @State private var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private let timer = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()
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

    var body: some View {
        Group {
            switch model.phase {
            case .recording, .transcribing:
                HStack(spacing: PillMetrics.spacing) {
                    ForEach(levels.indices, id: \.self) { index in
                        Capsule()
                            .fill(model.phase == .recording ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                            .frame(width: PillMetrics.dotSize, height: height(for: index))
                    }
                }
                .frame(width: PillMetrics.visualizerWidth)
            case let .message(message):
                Label(message, systemImage: "mic.slash.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 14)
            }
        }
        .frame(maxHeight: .infinity)
        .frame(height: PillMetrics.height)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator, lineWidth: 0.5))
        .onReceive(timer) { _ in tick() }
    }

    private func height(for index: Int) -> CGFloat {
        PillMetrics.dotSize + CGFloat(levels[index]) * (PillMetrics.maxBarHeight - PillMetrics.dotSize)
    }

    private func tick() {
        guard model.isVisible else {
            // Settle to baseline once so the ordered-out panel stops animating.
            if levels.contains(where: { $0 != 0 }) {
                levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
            }
            return
        }
        switch model.phase {
        case .recording:
            let targets = model.bandsProvider?() ?? []
            for index in levels.indices {
                let band = Self.displayBand[index]
                let target = band < targets.count ? targets[band] : 0
                // Fast attack, slow release keeps the dots lively but lets
                // them settle back to dots in silence without flicker.
                let factor = target > levels[index] ? attackSpeed : releaseSpeed
                levels[index] += (target - levels[index]) * factor
                if levels[index] < 0.02 { levels[index] = 0 }
            }
        case .transcribing:
            // A soft traveling wave signals "working" without audio input.
            let time = Date().timeIntervalSinceReferenceDate
            for index in levels.indices {
                let wave = (sin(time * transcribingWaveSpeed - Double(index) * 0.9) + 1) / 2
                levels[index] = Float(transcribingWaveBase + wave * transcribingWaveAmplitude)
            }
        case .message:
            if levels.contains(where: { $0 != 0 }) {
                levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
            }
        }
    }
}
