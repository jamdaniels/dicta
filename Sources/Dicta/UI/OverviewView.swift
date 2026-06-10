import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var state: AppState
    @State private var todayWords = 0
    @State private var totals: [(Date, Int)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Today")
                        .font(.headline)
                    Text("\(todayWords) words")
                        .font(.system(size: 42, weight: .semibold))
                }
                Spacer()
                statusView
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Last 7 Days")
                    .font(.headline)
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(Array(totals.enumerated()), id: \.offset) { _, item in
                        VStack {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(.tint)
                                .frame(width: 28, height: max(4, CGFloat(item.1) / CGFloat(max(totals.map(\.1).max() ?? 1, 1)) * 120))
                            Text(item.0, format: .dateTime.weekday(.narrow))
                                .font(.caption)
                        }
                    }
                }
                .frame(height: 150, alignment: .bottomLeading)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task { refresh() }
    }

    @ViewBuilder private var statusView: some View {
        switch state.recordingState {
        case .idle:
            Label("Ready", systemImage: "checkmark.circle")
        case .recording:
            Label("Recording", systemImage: "waveform")
        case .transcribing:
            Label("Transcribing", systemImage: "text.bubble")
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle")
        }
    }

    private func refresh() {
        todayWords = (try? state.historyStore.todayWordCount()) ?? 0
        totals = (try? state.historyStore.lastSevenDailyTotals()) ?? []
    }
}
