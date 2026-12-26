import SwiftUI

/// Copies on click and confirms by turning into a checkmark for a moment.
struct CopyButton: View {
    let text: String
    @State private var showingCheckmark = false
    @State private var revertTask: Task<Void, Never>?

    var body: some View {
        Button {
            NSPasteboard.general.setText(text)
            withAnimation(.easeOut(duration: 0.05)) { showingCheckmark = true }
            revertTask?.cancel()
            revertTask = Task {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.05)) { showingCheckmark = false }
            }
        } label: {
            Image(systemName: showingCheckmark ? "checkmark" : "square.on.square")
                .contentTransition(.opacity)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.hover)
        .help("Copy transcript")
        .accessibilityLabel(showingCheckmark ? "Copied" : "Copy transcript")
    }
}
