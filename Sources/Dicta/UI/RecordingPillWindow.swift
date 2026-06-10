import AppKit
import SwiftUI

@MainActor
final class RecordingPillWindow {
    enum Phase {
        case recording
        case transcribing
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

    func hide() {
        model.isVisible = false
        panel?.orderOut(nil)
    }

    private func present() {
        if panel == nil {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: PillMetrics.width, height: PillMetrics.height),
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
        position()
        model.isVisible = true
        panel?.orderFrontRegardless()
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
    static let width: CGFloat = 132
    static let height: CGFloat = 36
    static let dotSize: CGFloat = 5
    static let maxBarHeight: CGFloat = 24
}

private struct RecordingPillView: View {
    @ObservedObject fileprivate var model: PillModel
    @State private var levels = [Float](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private let timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 7) {
            ForEach(levels.indices, id: \.self) { index in
                Capsule()
                    .fill(model.phase == .recording ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .frame(width: PillMetrics.dotSize, height: height(for: index))
            }
        }
        .frame(maxHeight: .infinity)
        .frame(width: PillMetrics.width, height: PillMetrics.height)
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
                let target = index < targets.count ? targets[index] : 0
                // Fast attack, slow release keeps the dots lively but lets
                // them settle back to dots in silence without flicker.
                let factor: Float = target > levels[index] ? 0.55 : 0.18
                levels[index] += (target - levels[index]) * factor
                if levels[index] < 0.02 { levels[index] = 0 }
            }
        case .transcribing:
            // A soft traveling wave signals "working" without audio input.
            let time = Date().timeIntervalSinceReferenceDate
            for index in levels.indices {
                let wave = (sin(time * 5 - Double(index) * 0.9) + 1) / 2
                levels[index] = Float(0.12 + wave * 0.3)
            }
        }
    }
}
