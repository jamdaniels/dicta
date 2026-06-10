import AppKit
import SwiftUI

@MainActor
final class RecordingPillWindow {
    private var panel: NSPanel?
    private var levelProvider: (@MainActor () -> Float)?

    func show(levelProvider: @escaping @MainActor () -> Float) {
        self.levelProvider = levelProvider
        if panel == nil {
            let view = RecordingPillView(levelProvider: levelProvider)
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 220, height: 58),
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
            panel.contentView = NSHostingView(rootView: view)
            self.panel = panel
        }
        position()
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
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

private struct RecordingPillView: View {
    let levelProvider: @MainActor () -> Float
    @State private var level: Float = 0
    private let timer = Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform")
                .foregroundStyle(.red)
            ProgressView(value: min(Double(level * 8), 1))
                .progressViewStyle(.linear)
                .frame(width: 120)
            Text("Recording")
                .font(.callout)
        }
        .padding(.horizontal, 16)
        .frame(width: 220, height: 58)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .onReceive(timer) { _ in level = levelProvider() }
    }
}
